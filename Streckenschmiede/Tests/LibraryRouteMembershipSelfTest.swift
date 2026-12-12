import Foundation
import SQLite3

@main
enum LibraryRouteMembershipSelfTest {
    static var assertions = 0

    static func expect(_ value: Bool, _ message: String) {
        assertions += 1
        guard value else { fatalError("LibraryRouteMembershipSelfTest: " + message) }
    }

    static func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw LibraryRouteMembershipError.storage(String(cString: sqlite3_errmsg(db)))
        }
    }

    static func scalar(_ db: OpaquePointer, _ sql: String) throws -> String {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw LibraryRouteMembershipError.invalidChange
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
            throw LibraryRouteMembershipError.invalidChange
        }
        return String(cString: text)
    }

    static func rejected(_ message: String, _ operation: () throws -> Void) {
        do { try operation(); expect(false, message) }
        catch { expect(true, message) }
    }

    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("library-membership-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("rides.sqlite3").path
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let db = handle else { fatalError("open fixture") }
        defer { sqlite3_close(db) }
        try execute(db, "CREATE TABLE route_membership(ride_id TEXT PRIMARY KEY NOT NULL, route_id TEXT NOT NULL)")
        try execute(db, "INSERT INTO route_membership VALUES('local-a','local-a'),('local-b','local-a'),('health-c','health-c')")
        try execute(db, "CREATE TABLE rides(id TEXT PRIMARY KEY, metadata BLOB, gpx BLOB)")
        try execute(db, "INSERT INTO rides VALUES('health-c',X'0001FF',X'3C6770783E6F726967696E616C3C2F6770783E')")
        try execute(db, "CREATE TABLE training_sessions(id TEXT PRIMARY KEY,payload BLOB)")
        try execute(db, "INSERT INTO training_sessions VALUES('training-a',X'01020304')")
        let originalMetadata = try scalar(db, "SELECT hex(metadata)||':'||hex(gpx) FROM rides WHERE id='health-c'")
        let originalTraining = try scalar(db, "SELECT hex(payload) FROM training_sessions WHERE id='training-a'")
        let initial = try LibraryRouteMembershipTable.read(db)
        expect(initial.revision == 0 && initial.manualRideIDs.isEmpty, "legacy memberships migrate as automatic without rewriting their IDs")
        expect(initial.members(containing: "local-a") == ["local-a", "local-b"], "existing group remains intact")
        let known: Set<String> = ["local-a", "local-b", "health-c", "gpx-d", "gpx-e"]

        let merge = try LibraryRouteMembershipPolicy.merging(sourceGroup: "local-a", targetGroup: "health-c",
            knownRideIDs: known, snapshot: initial)
        let merged = try LibraryRouteMembershipTable.apply(merge, expected: initial, db: db)
        expect(merged.revision == 1 && merged.members(containing: "local-a") == ["health-c", "local-a", "local-b"],
               "entire source group moves to the existing stable target ID")
        expect(merged.manualRideIDs == ["health-c", "local-a", "local-b"], "both sides acquire explicit provenance")

        var otherHandle: OpaquePointer?
        guard sqlite3_open(path, &otherHandle) == SQLITE_OK, let other = otherHandle else { fatalError("reopen fixture") }
        defer { sqlite3_close(other) }
        expect(try LibraryRouteMembershipTable.read(other) == merged, "membership and provenance survive reopening the database")
        let separatedPlan = try LibraryRouteMembershipPolicy.separating(rideID: "health-c", newGroupID: "route-split",
            knownRideIDs: known, snapshot: merged)
        let separated = try LibraryRouteMembershipTable.apply(separatedPlan, expected: merged, db: db)
        expect(separated.groupID(for: "health-c") == "route-split", "representative ride can be split into a new opaque group")
        expect(separated.groupID(for: "local-a") == "health-c" && separated.members(containing: "local-b") == ["local-a", "local-b"],
               "other rides retain their stable group even when the representative is separated")
        rejected("an old connection cannot overwrite a completed split") {
            _ = try LibraryRouteMembershipTable.apply(merge, expected: initial, db: other)
        }
        expect(try LibraryRouteMembershipTable.read(other) == separated, "failed stale write has no partial effect")
        rejected("automatic consolidation cannot undo explicit separation") {
            _ = try LibraryRouteMembershipPolicy.automaticallyAssigning(["health-c": "health-c"], snapshot: separated)
        }
        rejected("the other side of a separation is also protected") {
            _ = try LibraryRouteMembershipPolicy.automaticallyAssigning(["local-a": "route-split"], snapshot: separated)
        }

        let arrivalPlan = try LibraryRouteMembershipPolicy.automaticallyAssigning(["gpx-d": "health-c", "gpx-e": "gpx-e"], snapshot: separated)
        let arrival = try LibraryRouteMembershipTable.apply(arrivalPlan, expected: separated, db: db)
        expect(arrival.manualRideIDs == separated.manualRideIDs && arrival.groupID(for: "gpx-d") == "health-c",
               "a new unambiguous automatic member can join without removing manual provenance")
        rejected("an automatic member of a manually managed group cannot later drag that group elsewhere") {
            _ = try LibraryRouteMembershipPolicy.automaticallyAssigning(["gpx-d": "gpx-e"], snapshot: arrival)
        }

        // Force failure after membership updates have begun, at provenance
        // insertion. The production transaction must roll all of them back.
        try execute(db, "CREATE TRIGGER reject_manual_e BEFORE INSERT ON route_membership_manual WHEN NEW.ride_id='gpx-e' BEGIN SELECT RAISE(ABORT,'fixture interrupted provenance write'); END")
        let failedPlan = try LibraryRouteMembershipPolicy.merging(sourceGroup: "gpx-e", targetGroup: "health-c",
            knownRideIDs: known, snapshot: arrival)
        rejected("failed provenance write rolls back the whole group change") {
            _ = try LibraryRouteMembershipTable.apply(failedPlan, expected: arrival, db: db)
        }
        expect(try LibraryRouteMembershipTable.read(other) == arrival, "rollback restores IDs, provenance and revision on another connection")
        try execute(db, "DROP TRIGGER reject_manual_e")
        let retried = try LibraryRouteMembershipTable.apply(failedPlan, expected: arrival, db: db)
        expect(retried.groupID(for: "gpx-e") == "health-c" && retried.manualRideIDs.contains("gpx-e"),
               "the same deliberate operation can be retried after a definite rollback")
        let unchanged = try LibraryRouteMembershipTable.apply(retried, expected: retried, db: db)
        expect(unchanged == retried, "no-op indexing does not manufacture a new revision")
        expect(try scalar(db, "SELECT hex(metadata)||':'||hex(gpx) FROM rides WHERE id='health-c'") == originalMetadata,
               "all original ride metadata and GPX bytes stay unchanged")
        expect(try scalar(db, "SELECT hex(payload) FROM training_sessions WHERE id='training-a'") == originalTraining,
               "training references and payload are never rewritten")
        expect(try scalar(db, "SELECT count(*) FROM route_membership") == "5", "all original and new individual ride IDs remain present")
        rejected("invalid identifiers cannot be saved") {
            _ = try LibraryRouteMembershipPolicy.automaticallyAssigning(["bad\u{0}id": "route-x"], snapshot: retried)
        }
        print("LibraryRouteMembershipSelfTest: \(assertions) assertions passed against production policy and SQLite transactions")
    }
}
