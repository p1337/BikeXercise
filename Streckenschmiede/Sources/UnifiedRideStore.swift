import Foundation
import SQLite3

/// Persistent local library. A stable source-prefixed UUID prevents duplicate
/// Health imports. Routes and metadata are committed together as one row.
struct LibraryRideRecord: Codable, Identifiable {
    let id: String
    let source: String
    let title: String
    let date: Date
    var distance: Double?
    var duration: Double?
    var ascent: Double?
    var descent: Double?
    var calories: Double?
    var heartRate: Double?
    var cadence: Double?
    var power: Double?
    var maximumSpeed: Double?
    var hasRoute: Bool = false
    var routeStatus: String? = nil
}

enum UnifiedRideStore {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let accessGate = UnifiedRideDBAccessGate()

    static func directory() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("BikeXercise", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try UnifiedRideDBStoragePathPolicy.requireRealDirectory(root)
        var protected = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protected.setResourceValues(values)
        return root
    }

    private static func withDB<T>(_ work: (OpaquePointer) throws -> T) throws -> T {
        try accessGate.withConnection { try withUnlockedDB(work) }
    }

    private static func withUnlockedDB<T>(_ work: (OpaquePointer) throws -> T) throws -> T {
        let root = try directory()
        let url = root.appendingPathComponent("rides.sqlite3")
        _ = try UnifiedRideDBStoragePathPolicy.verify(root: root, database: url)
        let openPath = try UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(root) + "/rides.sqlite3"
        var handle: OpaquePointer?
        guard sqlite3_open_v2(openPath, &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
            let db = handle else {
            if let handle { sqlite3_close(handle) }
            throw failure("Datenbank konnte nicht geöffnet werden")
        }
        defer { sqlite3_close(db) }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        sqlite3_busy_timeout(db, 5000)
        guard sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS rides (id TEXT PRIMARY KEY NOT NULL, metadata BLOB NOT NULL, gpx BLOB)", nil, nil, nil) == SQLITE_OK else {
            throw failure(String(cString: sqlite3_errmsg(db)))
        }
        guard sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS training_sessions (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL); CREATE TABLE IF NOT EXISTS route_membership (ride_id TEXT PRIMARY KEY NOT NULL, route_id TEXT NOT NULL)", nil, nil, nil) == SQLITE_OK else {
            throw failure(String(cString: sqlite3_errmsg(db)))
        }
        return try work(db)
    }

    // These are durable storage operations, not HealthKit authorization. The
    // exporter must establish finalized local origin and eligibility first.
    // Keep checkpoints even when a ride/route is removed; no automatic replay.
    static func healthExportCheckpoint(rideID: UUID) throws -> StoredHealthExportCheckpoint? {
        try withDB { db in
            try HealthExportCheckpointTable.read(db, rideID: rideID)
        }
    }

    static func prepareHealthExportCheckpoint(rideID: UUID, hasRoute: Bool) throws -> StoredHealthExportCheckpoint {
        try withDB { db in
            try HealthExportCheckpointTable.getOrCreate(db, rideID: rideID, hasRoute: hasRoute)
        }
    }

    static func advanceHealthExportCheckpoint(expected: StoredHealthExportCheckpoint,
                                              to next: HealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        try withDB { db in
            try HealthExportCheckpointTable.advance(db, expected: expected, to: next)
        }
    }

    /// Use only when the caller can prove that the external write never started.
    static func resetHealthExportDefinitelyNotSubmitted(expected: StoredHealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        try withDB { db in
            try HealthExportCheckpointTable.resetDefinitelyNotSubmitted(db, expected: expected)
        }
    }

    // Private local archival access only. No HealthKit authorization or writes.
    // Production callers must first enforce session ownership, retention and
    // durable archive/removal identity; do not activate from this bridge alone.
    static func saveHealthOriginalSamples(_ record: HealthRideOriginalSamples) throws {
        try withDB { db in try HealthOriginalSamplesChunkTable.save(db, record: record) }
    }

    static func healthOriginalSamples(rideID: UUID) throws -> HealthOriginalSamplesState {
        try withDB { db in try HealthOriginalSamplesChunkTable.read(db, rideID: rideID) }
    }

    static func beginHealthOriginalRemoval(_ identity: HealthOriginalRemovalIdentity) throws {
        try withDB { db in try HealthOriginalSamplesChunkTable.beginRemoval(db, identity: identity) }
    }

    static func resolveHealthOriginalRemoval(_ identity: HealthOriginalRemovalIdentity,
                                             evidence: HealthOriginalArchiveDeletionEvidence) throws {
        try withDB { db in try HealthOriginalSamplesChunkTable.resolveRemoval(db, identity: identity, evidence: evidence) }
    }

    static func pendingHealthOriginalRemovals() throws -> [HealthOriginalRemovalIdentity] {
        try withDB { db in try HealthOriginalSamplesChunkTable.pendingRemovalIdentities(db) }
    }

    /// Opportunistic read-only inventory. Do not call directory(): it creates
    /// directories and changes backup attributes, which is not read-only.
    static func pendingHealthOriginalRemovalsReadOnly() throws -> [HealthOriginalRemovalIdentity] {
        try accessGate.tryInventory {
            guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                throw failure("Anwendungsdatenverzeichnis nicht verfügbar")
            }
            let root = support.appendingPathComponent("BikeXercise", isDirectory: true)
            let url = root.appendingPathComponent("rides.sqlite3")
            _ = try UnifiedRideDBStoragePathPolicy.verify(root: root, database: url)
            return try HealthOriginalInventoryDB.pending(at: url)
        }
    }

    private static func statement(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw failure(String(cString: sqlite3_errmsg(db)))
        }
        return stmt
    }

    static func records() throws -> [LibraryRideRecord] {
        try withDB { db in
            let stmt = try statement(db, "SELECT metadata FROM rides")
            defer { sqlite3_finalize(stmt) }
            var records: [LibraryRideRecord] = []
            while true {
                let status = sqlite3_step(stmt)
                if status == SQLITE_DONE { break }
                guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else {
                    throw failure(String(cString: sqlite3_errmsg(db)))
                }
                records.append(try JSONDecoder().decode(LibraryRideRecord.self,
                    from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))))
            }
            return records.sorted { $0.date > $1.date }
        }
    }

    static func record(id: String) throws -> LibraryRideRecord? {
        try withDB { db in
            let stmt = try statement(db, "SELECT metadata FROM rides WHERE id=?")
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_bind_text(stmt, 1, id, -1, transient) == SQLITE_OK else {
                throw failure("Datenbankparameter ungültig")
            }
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { return nil }
            guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else {
                throw failure(String(cString: sqlite3_errmsg(db)))
            }
            return try JSONDecoder().decode(LibraryRideRecord.self,
                from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0))))
        }
    }

    static func save(_ record: LibraryRideRecord, gpx: Data?) throws {
        if record.hasRoute && (gpx == nil || gpx?.isEmpty == true) {
            throw failure("Streckendaten fehlen")
        }
        let metadata = try JSONEncoder().encode(record)
        try withDB { db in
            let stmt = try statement(db, "INSERT INTO rides(id, metadata, gpx) VALUES(?, ?, ?) ON CONFLICT(id) DO UPDATE SET metadata=excluded.metadata,gpx=excluded.gpx")
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_bind_text(stmt, 1, record.id, -1, transient) == SQLITE_OK,
                  metadata.withUnsafeBytes({ sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK else {
                throw failure("Datenbankparameter ungültig")
            }
            if let gpx {
                guard gpx.count <= 50 * 1024 * 1024,
                      gpx.withUnsafeBytes({ sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK else {
                    throw failure("GPX konnte nicht gespeichert werden")
                }
            } else { sqlite3_bind_null(stmt, 3) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(String(cString: sqlite3_errmsg(db))) }
        }
    }

    static func routeData(id: String) throws -> Data? {
        try withDB { db in
            let stmt = try statement(db, "SELECT gpx FROM rides WHERE id=?")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, id, -1, transient)
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { return nil }
            guard status == SQLITE_ROW else { throw failure(String(cString: sqlite3_errmsg(db))) }
            guard let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
        }
    }

    static func playbackURL(id: String) throws -> URL {
        guard id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
              let data = try routeData(id: id) else { throw failure("Keine GPS-Strecke gespeichert") }
        let root = try directory().appendingPathComponent("Routes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(id).appendingPathExtension("gpx")
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }

    static func delete(id: String) throws {
        try withDB { db in
            let stmt = try statement(db, "DELETE FROM rides WHERE id=?")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, id, -1, transient)
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(String(cString: sqlite3_errmsg(db))) }
        }
        if id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) {
            let url = try directory().appendingPathComponent("Routes").appendingPathComponent(id).appendingPathExtension("gpx")
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    static func saveTraining(_ session: LibraryTrainingSession) throws {
        let data = try JSONEncoder().encode(session)
        try withDB { db in
            let stmt = try statement(db, "INSERT INTO training_sessions(id,payload) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload")
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_bind_text(stmt, 1, session.id.uuidString, -1, transient) == SQLITE_OK,
                  data.withUnsafeBytes({ sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE else { throw failure(String(cString: sqlite3_errmsg(db))) }
        }
    }

    static func trainingSessions() throws -> [LibraryTrainingSession] {
        try withDB { db in
            let stmt = try statement(db, "SELECT payload FROM training_sessions")
            defer { sqlite3_finalize(stmt) }
            var result: [LibraryTrainingSession] = []
            while true {
                let status = sqlite3_step(stmt)
                if status == SQLITE_DONE { break }
                guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else {
                    throw failure(String(cString: sqlite3_errmsg(db)))
                }
                result.append(try JSONDecoder().decode(LibraryTrainingSession.self,
                    from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))))
            }
            return result.sorted { $0.startedAt > $1.startedAt }
        }
    }

    static func routeMemberships() throws -> [String: String] {
        try routeMembershipSnapshot().memberships
    }

    static func routeMembershipSnapshot() throws -> LibraryRouteMembershipSnapshot {
        try withDB { try LibraryRouteMembershipTable.read($0) }
    }

    /// Membership is a candidate filter, not evidence that two rides have
    /// comparable geometry, direction, time coverage or a valid Ghost profile.
    static func routeMemberIDs(containing rideID: String) throws -> [String] {
        guard LibraryRouteMembershipPolicy.validID(rideID) else { throw LibraryRouteMembershipError.invalidChange }
        return try routeMembershipSnapshot().members(containing: rideID)
    }

    static func applyAutomaticRouteAssignments(_ assignments: [String: String],
        expected: LibraryRouteMembershipSnapshot) throws -> LibraryRouteMembershipSnapshot {
        let next = try LibraryRouteMembershipPolicy.automaticallyAssigning(assignments, snapshot: expected)
        return try withDB { try LibraryRouteMembershipTable.apply(next, expected: expected, db: $0) }
    }

    static func mergeRouteGroups(source: String, target: String, knownRideIDs: Set<String>,
        expected: LibraryRouteMembershipSnapshot) throws -> LibraryRouteMembershipSnapshot {
        let next = try LibraryRouteMembershipPolicy.merging(sourceGroup: source, targetGroup: target,
            knownRideIDs: knownRideIDs, snapshot: expected)
        return try withDB { try LibraryRouteMembershipTable.apply(next, expected: expected, db: $0) }
    }

    static func separateRouteRide(_ rideID: String, knownRideIDs: Set<String>,
        expected: LibraryRouteMembershipSnapshot) throws -> LibraryRouteMembershipSnapshot {
        let next = try LibraryRouteMembershipPolicy.separating(rideID: rideID,
            newGroupID: "route-" + UUID().uuidString, knownRideIDs: knownRideIDs, snapshot: expected)
        return try withDB { try LibraryRouteMembershipTable.apply(next, expected: expected, db: $0) }
    }

    /// Legacy index entry point: only fill an unassigned ride. A later automatic
    /// pass must never overwrite a manual edit completed while it was loading.
    static func assignRoute(rideID: String, routeID: String) throws {
        try withDB { db in
            let current = try LibraryRouteMembershipTable.read(db)
            guard current.memberships[rideID] == nil else { return }
            let next = try LibraryRouteMembershipPolicy.automaticallyAssigning([rideID: routeID], snapshot: current)
            _ = try LibraryRouteMembershipTable.apply(next, expected: current, db: db)
        }
    }

    private static func failure(_ text: String) -> NSError {
        NSError(domain: "BikeXercise.RideLibrary", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
