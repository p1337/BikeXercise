import Foundation
import SQLite3

/// Durable versioned checkpoint. A caller may submit a HealthKit write only
/// after it alone successfully committed the transition to a pending state.
struct StoredHealthExportCheckpoint: Equatable {
    let revision: Int64
    let checkpoint: HealthExportCheckpoint
}

enum HealthExportCheckpointTable {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let maximumPayloadBytes = 4096

    private static func failure(_ text: String) -> NSError {
        NSError(domain: "BikeXercise.HealthExportCheckpoint", code: 1,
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

    private static func configure(_ db: OpaquePointer) throws {
        // Never nest the claim transaction in an uncommitted outer transaction.
        guard sqlite3_get_autocommit(db) != 0 else { throw failure("Outer transaction active") }
        try execute(db, "PRAGMA synchronous=FULL")
        let mode = try prepare(db, "PRAGMA journal_mode")
        defer { sqlite3_finalize(mode) }
        guard sqlite3_step(mode) == SQLITE_ROW, let rawMode = sqlite3_column_text(mode, 0),
              ["delete", "truncate", "persist", "wal"].contains(String(cString: rawMode).lowercased()) else {
            throw failure("Non-durable SQLite journal mode")
        }
        let sync = try prepare(db, "PRAGMA synchronous")
        defer { sqlite3_finalize(sync) }
        guard sqlite3_step(sync) == SQLITE_ROW, sqlite3_column_int(sync, 0) >= 2 else {
            throw failure("Durable SQLite synchronous mode unavailable")
        }
        try execute(db, "CREATE TABLE IF NOT EXISTS health_export_checkpoints (ride_id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL CHECK(revision >= 0), payload BLOB NOT NULL)")
    }

    private static func transaction<T>(_ db: OpaquePointer, _ body: () throws -> T) throws -> T {
        try configure(db)
        try execute(db, "BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute(db, "COMMIT")
            return result // Never hand the caller permission before COMMIT.
        } catch {
            try? execute(db, "ROLLBACK")
            throw error
        }
    }

    private static func key(_ id: UUID) -> String { id.uuidString.lowercased() }

    private static func load(_ db: OpaquePointer, rideID: UUID) throws -> StoredHealthExportCheckpoint? {
        let stmt = try prepare(db, "SELECT revision,payload FROM health_export_checkpoints WHERE ride_id=?")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_bind_text(stmt, 1, key(rideID), -1, transient) == SQLITE_OK else { throw failure("Invalid key") }
        let status = sqlite3_step(stmt)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW,
              sqlite3_column_type(stmt, 0) == SQLITE_INTEGER,
              sqlite3_column_type(stmt, 1) == SQLITE_BLOB,
              let bytes = sqlite3_column_blob(stmt, 1) else { throw failure("Invalid checkpoint row") }
        let revision = sqlite3_column_int64(stmt, 0)
        let count = Int(sqlite3_column_bytes(stmt, 1))
        guard revision >= 0, count > 0, count <= maximumPayloadBytes else { throw failure("Invalid checkpoint metadata") }
        let checkpoint = try JSONDecoder().decode(HealthExportCheckpoint.self, from: Data(bytes: bytes, count: count))
        guard checkpoint.rideID == rideID, checkpoint.isValid else { throw failure("Invalid checkpoint payload") }
        return StoredHealthExportCheckpoint(revision: revision, checkpoint: checkpoint)
    }

    static func read(_ db: OpaquePointer, rideID: UUID) throws -> StoredHealthExportCheckpoint? {
        try configure(db)
        return try load(db, rideID: rideID)
    }

    static func getOrCreate(_ db: OpaquePointer, rideID: UUID, hasRoute: Bool) throws -> StoredHealthExportCheckpoint {
        try transaction(db) {
            if let existing = try load(db, rideID: rideID) {
                guard existing.checkpoint.hasRoute == hasRoute else { throw failure("Route identity changed") }
                return existing
            }
            let state = HealthExportCheckpoint(rideID: rideID, hasRoute: hasRoute)
            let payload = try JSONEncoder().encode(state)
            let stmt = try prepare(db, "INSERT INTO health_export_checkpoints(ride_id, revision, payload) VALUES(?,0,?)")
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_bind_text(stmt, 1, key(rideID), -1, transient) == SQLITE_OK,
                  payload.count <= maximumPayloadBytes,
                  payload.withUnsafeBytes({ sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure("Checkpoint insert failed") }
            let inserted = StoredHealthExportCheckpoint(revision: 0, checkpoint: state)
            guard try load(db, rideID: rideID) == inserted else { throw failure("Checkpoint insert readback mismatch") }
            return inserted
        }
    }

    /// Forward transitions only. A successful CAS of ready -> workoutPending
    /// or workoutSaved -> routePending is the exclusive durable write claim.
    /// A stale reader gets nil and must re-read; it must not submit anything.
    static func advance(_ db: OpaquePointer, expected: StoredHealthExportCheckpoint,
                        to next: HealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        guard forwardTransition(expected.checkpoint, next) else { throw failure("Invalid forward transition") }
        return try replace(db, expected: expected, next: next)
    }

    /// Caller MUST have independently established that the external operation
    /// was never submitted. A timeout, crash or empty HealthKit query is not proof.
    static func resetDefinitelyNotSubmitted(_ db: OpaquePointer,
                                             expected: StoredHealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        guard let next = HealthExportReconciliation.definitelyNotSubmitted(expected.checkpoint) else {
            throw failure("Not a pending checkpoint")
        }
        return try replace(db, expected: expected, next: next)
    }

    private static func forwardTransition(_ old: HealthExportCheckpoint, _ new: HealthExportCheckpoint) -> Bool {
        guard old.isValid, new.isValid, old.rideID == new.rideID, old.hasRoute == new.hasRoute else { return false }
        if let oldID = old.workoutID, new.workoutID != oldID { return false }
        switch (old.phase, new.phase) {
        case (.ready, .workoutPending), (.ready, .workoutSaved), (.workoutPending, .workoutSaved),
             (.workoutSaved, .routePending), (.workoutSaved, .complete), (.workoutSaved, .removed),
             (.routePending, .complete), (.routePending, .removed): return true
        default: return false
        }
    }

    private static func replace(_ db: OpaquePointer, expected: StoredHealthExportCheckpoint,
                                next: HealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        guard expected.revision >= 0, expected.revision < Int64.max,
              expected.checkpoint.isValid, next.isValid,
              expected.checkpoint.rideID == next.rideID,
              expected.checkpoint.hasRoute == next.hasRoute else { throw failure("Invalid checkpoint update") }
        return try transaction(db) {
            guard let actual = try load(db, rideID: next.rideID), actual == expected else { return nil }
            let newRevision = expected.revision + 1
            let payload = try JSONEncoder().encode(next)
            let stmt = try prepare(db, "UPDATE health_export_checkpoints SET revision=?,payload=? WHERE ride_id=? AND revision=?")
            defer { sqlite3_finalize(stmt) }
            guard payload.count <= maximumPayloadBytes,
                  sqlite3_bind_int64(stmt, 1, newRevision) == SQLITE_OK,
                  payload.withUnsafeBytes({ sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 3, key(next.rideID), -1, transient) == SQLITE_OK,
                  sqlite3_bind_int64(stmt, 4, expected.revision) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure("Checkpoint CAS failed") }
            let updated = StoredHealthExportCheckpoint(revision: newRevision, checkpoint: next)
            guard try load(db, rideID: next.rideID) == updated else { throw failure("Checkpoint update readback mismatch") }
            return updated
        }
    }
}
