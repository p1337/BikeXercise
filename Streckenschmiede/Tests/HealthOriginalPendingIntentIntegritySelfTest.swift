import Foundation
import SQLite3

@main enum HealthOriginalPendingIntentIntegritySelfTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        var handle: OpaquePointer?
        guard sqlite3_open(root.appendingPathComponent("synthetic.sqlite3").path, &handle) == SQLITE_OK, let db = handle else { fatalError("fixture db") }
        defer { sqlite3_close(db) }
        var n = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); n += 1 }
        func fails(_ why: String, _ body: () throws -> Void) {
            do { try body() } catch { n += 1; return }; fatalError(why)
        }
        func execute(_ sql: String) { precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(db))) }
        let a = HealthOriginalRemovalIdentity(rideID: UUID(), gpxFileName: "Fahrt-a.gpx")
        let b = HealthOriginalRemovalIdentity(rideID: UUID(), gpxFileName: "Fahrt-b.gpx")
        let keyA = a.rideID.uuidString.lowercased(), keyB = b.rideID.uuidString.lowercased()
        func pending() throws -> [HealthOriginalRemovalIdentity] { try HealthOriginalSamplesChunkTable.pendingRemovalIdentities(db) }
        check(try pending().isEmpty, "fresh table")
        try HealthOriginalSamplesChunkTable.beginRemoval(db, identity: a)
        check(try pending() == [a], "valid intent")
        try HealthOriginalSamplesChunkTable.beginRemoval(db, identity: b)
        check(Set(try pending().map(\.rideID)) == Set([a.rideID,b.rideID]), "all valid intents")
        execute("DELETE FROM health_original_rides WHERE ride_id='\(keyB)'")
        fails("orphan intent must block entire inventory") { _ = try pending() }
        execute("INSERT INTO health_original_rides(ride_id,state,header) VALUES('\(keyB)',1,NULL)")
        fails("intent attached to removed row must block") { _ = try pending() }
        execute("UPDATE health_original_rides SET state=2 WHERE ride_id='\(keyB)'")
        check(try pending().count == 2, "valid restored")
        execute("DELETE FROM health_original_removal_intents WHERE ride_id='\(keyA)'")
        fails("missing intent for pending row must block") { _ = try pending() }
        execute("DELETE FROM health_original_rides WHERE ride_id='\(keyA)'")
        check(try pending() == [b], "remaining valid intent")
        execute("UPDATE health_original_rides SET ride_id=upper(ride_id) WHERE ride_id='\(keyB)'")
        execute("UPDATE health_original_removal_intents SET ride_id=upper(ride_id) WHERE ride_id='\(keyB)'")
        fails("noncanonical matching keys must block") { _ = try pending() }
        execute("UPDATE health_original_rides SET ride_id=lower(ride_id)")
        execute("UPDATE health_original_removal_intents SET ride_id=lower(ride_id)")
        check(try pending() == [b], "valid canonical keys")
        try HealthOriginalSamplesChunkTable.resolveRemoval(db, identity: b, evidence: .confirmedAbsentFromValidArchive)
        check(try pending().isEmpty, "resolved set empty")
        check(try HealthOriginalSamplesChunkTable.read(db, rideID: b.rideID) == .removed, "tombstone retained")
        print("\(n)/\(n) durable intent completeness assertions passed")
    }
}
