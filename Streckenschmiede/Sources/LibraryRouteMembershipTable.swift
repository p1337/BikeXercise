import Foundation
import SQLite3

/// Adds provenance and a revision beside the existing membership table. No
/// ride, GPX, training, video or Health table is rewritten by a group change.
enum LibraryRouteMembershipTable {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static func read(_ db: OpaquePointer) throws -> LibraryRouteMembershipSnapshot {
        try prepare(db)
        return try transaction(db, write: false) { try snapshot(db) }
    }

    static func apply(_ proposed: LibraryRouteMembershipSnapshot,
                      expected: LibraryRouteMembershipSnapshot, db: OpaquePointer) throws -> LibraryRouteMembershipSnapshot {
        try prepare(db)
        return try transaction(db, write: true) {
            let current = try snapshot(db)
            guard current == expected else { throw LibraryRouteMembershipError.changed }
            guard proposed.revision == current.revision,
                  Set(proposed.memberships.keys).isSuperset(of: current.memberships.keys),
                  proposed.manualRideIDs.isSuperset(of: current.manualRideIDs),
                  proposed.manualRideIDs.isSubset(of: Set(proposed.memberships.keys)),
                  proposed.memberships.allSatisfy({ LibraryRouteMembershipPolicy.validID($0.key) && LibraryRouteMembershipPolicy.validID($0.value) }) else {
                throw LibraryRouteMembershipError.invalidChange
            }
            if current.memberships == proposed.memberships && current.manualRideIDs == proposed.manualRideIDs { return current }
            guard current.revision < Int64.max else { throw LibraryRouteMembershipError.invalidChange }
            let membership = try statement(db, "INSERT INTO route_membership(ride_id,route_id) VALUES(?,?) ON CONFLICT(ride_id) DO UPDATE SET route_id=excluded.route_id")
            defer { sqlite3_finalize(membership) }
            for (id, group) in proposed.memberships where current.memberships[id] != group {
                sqlite3_reset(membership); sqlite3_clear_bindings(membership)
                guard sqlite3_bind_text(membership, 1, id, -1, transient) == SQLITE_OK,
                      sqlite3_bind_text(membership, 2, group, -1, transient) == SQLITE_OK,
                      sqlite3_step(membership) == SQLITE_DONE else { throw failure(db) }
            }
            let manual = try statement(db, "INSERT INTO route_membership_manual(ride_id) VALUES(?)")
            defer { sqlite3_finalize(manual) }
            for id in proposed.manualRideIDs.subtracting(current.manualRideIDs) {
                sqlite3_reset(manual); sqlite3_clear_bindings(manual)
                guard sqlite3_bind_text(manual, 1, id, -1, transient) == SQLITE_OK,
                      sqlite3_step(manual) == SQLITE_DONE else { throw failure(db) }
            }
            let revision = try statement(db, "UPDATE route_membership_revision SET revision=? WHERE singleton=1 AND revision=?")
            defer { sqlite3_finalize(revision) }
            guard sqlite3_bind_int64(revision, 1, current.revision + 1) == SQLITE_OK,
                  sqlite3_bind_int64(revision, 2, current.revision) == SQLITE_OK,
                  sqlite3_step(revision) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure(db) }
            return LibraryRouteMembershipSnapshot(revision: current.revision + 1,
                memberships: proposed.memberships, manualRideIDs: proposed.manualRideIDs)
        }
    }

    private static func prepare(_ db: OpaquePointer) throws {
        try execute(db, "CREATE TABLE IF NOT EXISTS route_membership (ride_id TEXT PRIMARY KEY NOT NULL, route_id TEXT NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS route_membership_manual (ride_id TEXT PRIMARY KEY NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS route_membership_revision (singleton INTEGER PRIMARY KEY CHECK(singleton=1), revision INTEGER NOT NULL CHECK(revision>=0))")
        try execute(db, "INSERT OR IGNORE INTO route_membership_revision(singleton,revision) VALUES(1,0)")
    }

    private static func snapshot(_ db: OpaquePointer) throws -> LibraryRouteMembershipSnapshot {
        let revisionStatement = try statement(db, "SELECT revision FROM route_membership_revision WHERE singleton=1")
        defer { sqlite3_finalize(revisionStatement) }
        guard sqlite3_step(revisionStatement) == SQLITE_ROW,
              sqlite3_column_type(revisionStatement, 0) == SQLITE_INTEGER else { throw failure(db) }
        let revision = sqlite3_column_int64(revisionStatement, 0)
        guard revision >= 0, sqlite3_step(revisionStatement) == SQLITE_DONE else { throw failure(db) }
        let rows = try statement(db, "SELECT ride_id,route_id FROM route_membership")
        defer { sqlite3_finalize(rows) }
        var memberships: [String: String] = [:]
        while true {
            let state = sqlite3_step(rows)
            if state == SQLITE_DONE { break }
            guard state == SQLITE_ROW else { throw failure(db) }
            let ride = try identifier(rows, column: 0), route = try identifier(rows, column: 1)
            memberships[ride] = route
        }
        let manualRows = try statement(db, "SELECT ride_id FROM route_membership_manual")
        defer { sqlite3_finalize(manualRows) }
        var manual: Set<String> = []
        while true {
            let state = sqlite3_step(manualRows)
            if state == SQLITE_DONE { break }
            guard state == SQLITE_ROW else { throw failure(db) }
            let ride = try identifier(manualRows, column: 0)
            guard memberships[ride] != nil else { throw LibraryRouteMembershipError.invalidChange }
            manual.insert(ride)
        }
        return LibraryRouteMembershipSnapshot(revision: revision, memberships: memberships, manualRideIDs: manual)
    }

    private static func transaction<T>(_ db: OpaquePointer, write: Bool, _ work: () throws -> T) throws -> T {
        try execute(db, write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let value = try work()
            try execute(db, "COMMIT")
            return value
        } catch {
            _ = sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    private static func statement(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure(db) }
        return statement
    }

    private static func identifier(_ statement: OpaquePointer, column: Int32) throws -> String {
        let count = Int(sqlite3_column_bytes(statement, column))
        guard sqlite3_column_type(statement, column) == SQLITE_TEXT, (1...256).contains(count),
              let bytes = sqlite3_column_text(statement, column),
              let text = String(bytes: UnsafeBufferPointer(start: bytes, count: count), encoding: .utf8),
              LibraryRouteMembershipPolicy.validID(text) else { throw LibraryRouteMembershipError.invalidChange }
        return text
    }

    private static func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure(db) }
    }

    private static func failure(_ db: OpaquePointer) -> LibraryRouteMembershipError {
        .storage(String(cString: sqlite3_errmsg(db)))
    }
}
