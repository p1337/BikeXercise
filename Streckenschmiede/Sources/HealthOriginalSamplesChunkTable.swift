import Foundation
import SQLite3

/// Pending deletion is deliberately not readable for export. Archive deletion
/// is a separate transaction; recovery may only resolve a pending deletion
/// after verifying the authoritative archive and its GPX.
enum HealthOriginalSamplesState: Equatable {
    case missing
    case available(HealthRideOriginalSamples)
    case removalPending
    case removed
}

enum HealthOriginalArchiveDeletionEvidence {
    case unknown
    case archiveAndGPXPresent
    case confirmedAbsentFromValidArchive
}

/// Additive tables for the app's existing protected SQLite database.
/// Bounded chunks avoid encoding one potentially huge ride BLOB. No arbitrary
/// limit on ordinary ride length and no truncation. No HealthKit calls.
enum HealthOriginalSamplesChunkTable {
    static let chunkSize = 256
    private static let maximumChunkBytes = 2 * 1024 * 1024
    private static let maximumHeaderBytes = 4096
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private struct Header: Codable, Equatable {
        let schemaVersion: Int
        let rideID: UUID
        let startedAt: Date
        let finalizedAt: Date
        let sampleCount: Int
        var chunkCount: Int { sampleCount == 0 ? 0 : (sampleCount - 1) / chunkSize + 1 }
        var valid: Bool {
            schemaVersion == 1 && sampleCount > 0 && startedAt <= finalizedAt
                && startedAt.timeIntervalSinceReferenceDate.isFinite
                && finalizedAt.timeIntervalSinceReferenceDate.isFinite
        }
        init(_ record: HealthRideOriginalSamples) {
            schemaVersion = 1; rideID = record.rideID
            startedAt = record.startedAt; finalizedAt = record.finalizedAt
            sampleCount = record.samples.count
        }
    }
    private enum Row { case missing, available(Header), pending(Header?), removed }
    private static func failure(_ text: String) -> NSError {
        NSError(domain: "BikeXercise.HealthOriginalSamples", code: 1,
                userInfo: [NSLocalizedDescriptionKey: text])
    }
    private static func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw failure(String(cString: sqlite3_errmsg(db)))
        }
    }
    private static func prepare(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw failure(String(cString: sqlite3_errmsg(db)))
        }
        return stmt
    }
    private static func bindID(_ stmt: OpaquePointer, _ index: Int32, _ id: UUID) throws {
        guard sqlite3_bind_text(stmt, index, id.uuidString.lowercased(), -1, transient) == SQLITE_OK else {
            throw failure("Invalid ride key")
        }
    }
    private static func bindBlob(_ stmt: OpaquePointer, _ index: Int32, _ data: Data, limit: Int) throws {
        guard !data.isEmpty, data.count <= limit,
              data.withUnsafeBytes({ sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK else {
            throw failure("Invalid evidence size or bind failure")
        }
    }
    private static func blob(_ stmt: OpaquePointer, _ column: Int32, limit: Int) throws -> Data {
        let count = Int(sqlite3_column_bytes(stmt, column))
        guard sqlite3_column_type(stmt, column) == SQLITE_BLOB, count > 0, count <= limit,
              let bytes = sqlite3_column_blob(stmt, column) else { throw failure("Invalid evidence BLOB") }
        return Data(bytes: bytes, count: count)
    }
    private static func configure(_ db: OpaquePointer) throws {
        guard sqlite3_get_autocommit(db) != 0 else { throw failure("Outer transaction active") }
        try execute(db, "PRAGMA synchronous=FULL")
        let journal = try prepare(db, "PRAGMA journal_mode")
        defer { sqlite3_finalize(journal) }
        guard sqlite3_step(journal) == SQLITE_ROW, let raw = sqlite3_column_text(journal, 0),
              ["delete", "truncate", "persist", "wal"].contains(String(cString: raw).lowercased()) else {
            throw failure("Non-durable SQLite journal mode")
        }
        let sync = try prepare(db, "PRAGMA synchronous")
        defer { sqlite3_finalize(sync) }
        guard sqlite3_step(sync) == SQLITE_ROW, sqlite3_column_int(sync, 0) >= 2 else {
            throw failure("Durable SQLite synchronous mode unavailable")
        }
        try execute(db, "CREATE TABLE IF NOT EXISTS health_original_rides (ride_id TEXT PRIMARY KEY NOT NULL, state INTEGER NOT NULL CHECK(state IN (0,1,2)), header BLOB, CHECK((state=0 AND typeof(header)='blob') OR (state=1 AND header IS NULL) OR (state=2 AND (header IS NULL OR typeof(header)='blob')))); CREATE TABLE IF NOT EXISTS health_original_chunks (ride_id TEXT NOT NULL, chunk_index INTEGER NOT NULL CHECK(chunk_index>=0), payload BLOB NOT NULL CHECK(typeof(payload)='blob'), PRIMARY KEY(ride_id,chunk_index)); CREATE TABLE IF NOT EXISTS health_original_removal_intents (ride_id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL CHECK(typeof(payload)='blob'))")
    }
    private static func transaction<T>(_ db: OpaquePointer, write: Bool = true, _ body: () throws -> T) throws -> T {
        try configure(db)
        try execute(db, write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body()
            try execute(db, "COMMIT")
            return result
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
    private static func row(_ db: OpaquePointer, _ id: UUID) throws -> Row {
        let stmt = try prepare(db, "SELECT state,header FROM health_original_rides WHERE ride_id=?")
        defer { sqlite3_finalize(stmt) }
        try bindID(stmt, 1, id)
        let step = sqlite3_step(stmt)
        if step == SQLITE_DONE { return .missing }
        guard step == SQLITE_ROW, sqlite3_column_type(stmt, 0) == SQLITE_INTEGER else { throw failure("Invalid evidence row") }
        let state = sqlite3_column_int(stmt, 0)
        let h: Header?
        if sqlite3_column_type(stmt, 1) == SQLITE_NULL { h = nil }
        else {
            let v = try JSONDecoder().decode(Header.self, from: blob(stmt, 1, limit: maximumHeaderBytes))
            guard v.valid, v.rideID == id else { throw failure("Invalid evidence header") }
            h = v
        }
        switch (state,h) {
        case (0,.some(let header)): return .available(header)
        case (1,.none): return .removed
        case (2,_): return .pending(h)
        default: throw failure("Invalid evidence state")
        }
    }
    private static func setRow(_ db: OpaquePointer, _ id: UUID, state: Int32, header: Header?) throws {
        let stmt = try prepare(db, "INSERT INTO health_original_rides(ride_id,state,header) VALUES(?,?,?) ON CONFLICT(ride_id) DO UPDATE SET state=excluded.state,header=excluded.header")
        defer { sqlite3_finalize(stmt) }
        try bindID(stmt, 1, id)
        guard sqlite3_bind_int(stmt, 2, state) == SQLITE_OK else { throw failure("Invalid state bind") }
        if let header { try bindBlob(stmt, 3, JSONEncoder().encode(header), limit: maximumHeaderBytes) }
        else { guard sqlite3_bind_null(stmt, 3) == SQLITE_OK else { throw failure("Invalid null bind") } }
        guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure("Evidence row write failed") }
    }
    private static func forEachChunk(_ db: OpaquePointer, header: Header, _ visit: (Int, [RideSample]) throws -> Void) throws {
        let stmt = try prepare(db, "SELECT chunk_index,payload FROM health_original_chunks WHERE ride_id=? ORDER BY chunk_index")
        defer { sqlite3_finalize(stmt) }
        try bindID(stmt, 1, header.rideID)
        var index = 0, seen = 0
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, index < header.chunkCount,
                  sqlite3_column_type(stmt, 0) == SQLITE_INTEGER,
                  sqlite3_column_int64(stmt, 0) == Int64(index) else { throw failure("Missing, extra or unordered evidence chunk") }
            let samples = try JSONDecoder().decode([RideSample].self, from: blob(stmt, 1, limit: maximumChunkBytes))
            guard samples.count == min(chunkSize, header.sampleCount - seen) else { throw failure("Invalid evidence chunk count") }
            // Validate finite data, not export eligibility, without normalizing.
            let partial = HealthRideOriginalSamples(rideID: header.rideID, startedAt: header.startedAt,
                                                   finalizedAt: header.finalizedAt, samples: samples)
            guard partial.isPreservable else { throw failure("Invalid original samples") }
            try visit(index,samples)
            seen += samples.count; index += 1
        }
        guard seen == header.sampleCount, index == header.chunkCount else { throw failure("Incomplete evidence") }
    }
    private static func ensureNoChunks(_ db: OpaquePointer, _ id: UUID) throws {
        let stmt = try prepare(db, "SELECT 1 FROM health_original_chunks WHERE ride_id=? LIMIT 1")
        defer { sqlite3_finalize(stmt) }
        try bindID(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure("Unexpected orphan evidence chunks") }
    }
    private static func verify(_ db: OpaquePointer, header: Header, record: HealthRideOriginalSamples) throws {
        guard header.sampleCount == record.samples.count else { throw failure("Conflicting immutable sample count") }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970; encoder.outputFormatting = .sortedKeys
        guard try encoder.encode(header) == encoder.encode(Header(record)) else { throw failure("Conflicting immutable header") }
        try forEachChunk(db, header: header) { i, samples in
            let start = i * chunkSize
            let expected = Array(record.samples[start..<start + samples.count])
            guard try encoder.encode(samples) == encoder.encode(expected) else { throw failure("Conflicting immutable samples") }
        }
    }
    static func save(_ db: OpaquePointer, record: HealthRideOriginalSamples) throws {
        guard record.isPreservable else { throw failure("Invalid original evidence") }
        try transaction(db) {
            guard try removalIdentity(db,rideID:record.rideID) == nil else { throw failure("Removal intent prevents original-evidence save") }
            switch try row(db, record.rideID) {
            case .available(let h): try verify(db, header: h, record: record)
            case .pending, .removed: throw failure("Removal prevents stale original-evidence save")
            case .missing:
                try ensureNoChunks(db, record.rideID)
                let h = Header(record)
                try setRow(db, record.rideID, state: 0, header: h)
                let stmt = try prepare(db, "INSERT INTO health_original_chunks(ride_id,chunk_index,payload) VALUES(?,?,?)")
                defer { sqlite3_finalize(stmt) }
                for i in 0..<h.chunkCount {
                    let start = i * chunkSize
                    let samples = Array(record.samples[start..<start + min(chunkSize,h.sampleCount-start)])
                    let data = try JSONEncoder().encode(samples)
                    guard try JSONDecoder().decode([RideSample].self, from: data) == samples else { throw failure("Sample roundtrip failed") }
                    sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
                    try bindID(stmt, 1, record.rideID)
                    guard sqlite3_bind_int64(stmt, 2, Int64(i)) == SQLITE_OK else { throw failure("Invalid chunk index") }
                    try bindBlob(stmt, 3, data, limit: maximumChunkBytes)
                    guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure("Chunk insert failed") }
                }
                guard case .available(let saved) = try row(db, record.rideID), saved == h else { throw failure("Header readback failed") }
                try verify(db, header: saved, record: record)
            }
        }
    }
    /// A consistent SQLite read transaction; no export access during pending removal.
    static func read(_ db: OpaquePointer, rideID: UUID) throws -> HealthOriginalSamplesState {
        try transaction(db, write: false) {
            switch try row(db, rideID) {
            case .missing:
                guard try removalIdentity(db,rideID:rideID) == nil else { throw failure("Orphan removal intent") }
                try ensureNoChunks(db, rideID); return .missing
            case .removed:
                guard try removalIdentity(db,rideID:rideID) == nil else { throw failure("Orphan removal intent") }
                try ensureNoChunks(db, rideID); return .removed
            case .pending: return .removalPending
            case .available(let h):
                guard try removalIdentity(db,rideID:rideID) == nil else { throw failure("Removal intent blocks original read") }
                // No reserveCapacity from untrusted header; validate real chunks first.
                var samples: [RideSample] = []
                try forEachChunk(db, header: h) { _, chunk in samples.append(contentsOf: chunk) }
                return .available(.init(rideID: rideID, startedAt: h.startedAt, finalizedAt: h.finalizedAt, samples: samples))
            }
        }
    }
    private static func removalIdentity(_ db: OpaquePointer, rideID: UUID) throws -> HealthOriginalRemovalIdentity? {
        let stmt = try prepare(db, "SELECT payload FROM health_original_removal_intents WHERE ride_id=?")
        defer { sqlite3_finalize(stmt) }
        try bindID(stmt,1,rideID)
        let step = sqlite3_step(stmt)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW else { throw failure("Invalid removal intent") }
        let value = try JSONDecoder().decode(HealthOriginalRemovalIdentity.self, from: blob(stmt,0,limit:maximumHeaderBytes))
        guard value.rideID == rideID, value.isValid else { throw failure("Invalid removal identity") }
        return value
    }
    private static func insertRemovalIdentity(_ db: OpaquePointer, _ identity: HealthOriginalRemovalIdentity) throws {
        let stmt = try prepare(db, "INSERT INTO health_original_removal_intents(ride_id,payload) VALUES(?,?)")
        defer { sqlite3_finalize(stmt) }
        try bindID(stmt,1,identity.rideID)
        try bindBlob(stmt,2,JSONEncoder().encode(identity),limit:maximumHeaderBytes)
        guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure("Removal intent insert failed") }
    }
    private static func clearRemovalIdentity(_ db: OpaquePointer, rideID: UUID) throws {
        let stmt = try prepare(db, "DELETE FROM health_original_removal_intents WHERE ride_id=?")
        defer { sqlite3_finalize(stmt) }
        try bindID(stmt,1,rideID)
        guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure("Removal intent cleanup failed") }
    }
    /// Persist the exact local file identity in the same transaction that
    /// blocks export. An interrupted or conflicting retry cannot change it.
    static func beginRemoval(_ db: OpaquePointer, identity: HealthOriginalRemovalIdentity) throws {
        guard identity.isValid else { throw failure("Invalid removal file name") }
        let rideID = identity.rideID
        try transaction(db) {
            let existing = try removalIdentity(db,rideID:rideID)
            switch try row(db, rideID) {
            case .missing:
                guard existing == nil else { throw failure("Orphan removal intent") }
                try ensureNoChunks(db, rideID)
                try setRow(db,rideID,state:2,header:nil)
                try insertRemovalIdentity(db,identity)
            case .available(let h):
                guard existing == nil else { throw failure("Orphan removal intent") }
                try setRow(db,rideID,state:2,header:h)
                try insertRemovalIdentity(db,identity)
            case .pending:
                guard existing == identity else { throw failure("Conflicting removal identity") }
            case .removed:
                guard existing == nil else { throw failure("Orphan removal intent") }
            }
        }
    }
    /// Do not resolve from a missing/unreadable archive or an unverified GPX.
    /// The caller must serialize this with the authoritative archive operation.
    static func resolveRemoval(_ db: OpaquePointer, identity: HealthOriginalRemovalIdentity, evidence: HealthOriginalArchiveDeletionEvidence) throws {
        guard identity.isValid else { throw failure("Invalid removal identity") }
        let rideID = identity.rideID
        if case .unknown = evidence { return }
        guard sqlite3_get_autocommit(db) != 0 else { throw failure("Outer transaction active") }
        // Request cleanup of freed SQLite pages; not a promise of physical erase.
        if case .confirmedAbsentFromValidArchive = evidence { try execute(db, "PRAGMA secure_delete=ON") }
        try transaction(db) {
            switch try row(db, rideID) {
            case .removed: return
            case .pending(let h):
                guard try removalIdentity(db,rideID:rideID) == identity else { throw failure("Unverified removal identity") }
                switch evidence {
                case .unknown: return
                case .archiveAndGPXPresent:
                    if let h {
                        try forEachChunk(db, header: h) { _,_ in }
                        try setRow(db, rideID, state: 0, header: h)
                    } else {
                        try ensureNoChunks(db, rideID)
                        let stmt = try prepare(db, "DELETE FROM health_original_rides WHERE ride_id=? AND state=2")
                        defer { sqlite3_finalize(stmt) }; try bindID(stmt,1,rideID)
                        guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure("Pending row rollback failed") }
                    }
                case .confirmedAbsentFromValidArchive:
                    let stmt = try prepare(db, "DELETE FROM health_original_chunks WHERE ride_id=?")
                    defer { sqlite3_finalize(stmt) }; try bindID(stmt,1,rideID)
                    guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure("Chunk removal failed") }
                    try setRow(db, rideID, state: 1, header: nil)
                    try ensureNoChunks(db, rideID)
                }
                try clearRemovalIdentity(db,rideID:rideID)
            case .available, .missing: throw failure("No pending removal to resolve")
            }
        }
    }
    static func pendingRemovalIdentities(_ db: OpaquePointer) throws -> [HealthOriginalRemovalIdentity] {
        try transaction(db, write: false) { try readPendingIdentities(db) }
    }

    /// Inventory must not create or migrate SQLite tables. Require an actual
    /// read-only connection to the existing protected database, and treat
    /// missing schema as unknown rather than asserting no outstanding intent.
    static func readOnlyPendingRemovalIdentities(_ db: OpaquePointer) throws -> [HealthOriginalRemovalIdentity] {
        guard sqlite3_db_readonly(db, "main") == 1, sqlite3_get_autocommit(db) != 0 else {
            throw failure("Read-only inventory requires its own database connection")
        }
        try execute(db, "BEGIN")
        do {
            let identities = try readPendingIdentities(db)
            try execute(db, "COMMIT")
            return identities
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    private static func readPendingIdentities(_ db: OpaquePointer) throws -> [HealthOriginalRemovalIdentity] {
        // Inventory/recovery require the complete intent set. A corrupt
        // orphan or an intent attached to a non-pending row is not an
        // empty list and must never permit a recovery candidate.
        let inconsistent = try prepare(db, "SELECT 1 FROM health_original_removal_intents i LEFT JOIN health_original_rides r ON r.ride_id=i.ride_id WHERE r.ride_id IS NULL OR r.state<>2 LIMIT 1")
        defer { sqlite3_finalize(inconsistent) }
        guard sqlite3_step(inconsistent) == SQLITE_DONE else {
            throw failure("Unmatched original removal intent")
        }
        let stmt = try prepare(db, "SELECT ride_id FROM health_original_rides WHERE state=2 ORDER BY ride_id")
        defer { sqlite3_finalize(stmt) }
        var identities: [HealthOriginalRemovalIdentity] = []
        while true {
            let step = sqlite3_step(stmt); if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, sqlite3_column_type(stmt,0) == SQLITE_TEXT,
                  sqlite3_column_bytes(stmt,0) == 36, let raw = sqlite3_column_text(stmt,0),
                  let id = UUID(uuidString: String(cString: raw)),
                  String(cString: raw) == id.uuidString.lowercased() else { throw failure("Invalid pending removal identity") }
            guard let identity = try removalIdentity(db,rideID:id) else { throw failure("Missing pending file identity") }
            identities.append(identity)
        }
        return identities
    }
}
