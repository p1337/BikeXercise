import Foundation
import Dispatch
import SQLite3

@main enum HealthOriginalNativeCoreSelfTest {
    static func main() throws {
        var n = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); n += 1 }
        func fails(_ why: String, _ body: () throws -> Void) {
            do { try body() } catch { n += 1; return }; fatalError(why)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("synthetic.sqlite3")
        let gate = UnifiedRideDBAccessGate()
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), completed = DispatchSemaphore(value: 0)
        let origin = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID(), identity = HealthOriginalRemovalIdentity(rideID: id, gpxFileName: "Fahrt-synthetic.gpx")
        let samples = (0..<600).map { i in
            RideSample(latitude: 1, longitude: 2, altitude: 3, horizontalAccuracy: 4, verticalAccuracy: -1,
                speedMetersPerSecond: 5, courseDegrees: -1, timestamp: origin.addingTimeInterval(Double(i)),
                heartRateBpm: 120, cadenceRpm: nil, powerWatts: 150, temperatureCelsius: nil,
                speedAccuracyMetersPerSecond: 0.3, courseAccuracyDegrees: nil, isSimulatedBySoftware: false)
        }
        let record = HealthRideOriginalSamples(rideID: id, startedAt: origin, finalizedAt: origin.addingTimeInterval(600), samples: samples)
        func withDB<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
            try gate.withConnection {
                var raw: OpaquePointer?
                guard sqlite3_open_v2(url.path, &raw, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db = raw else {
                    if let raw { sqlite3_close(raw) }
                    throw NSError(domain: "fixture", code: 1)
                }
                defer { sqlite3_close(db) }
                return try body(db)
            }
        }
        try withDB { db in
            check(try HealthOriginalSamplesChunkTable.read(db, rideID: id) == .missing, "initially absent")
            try HealthOriginalSamplesChunkTable.save(db, record: record)
            check(try HealthOriginalSamplesChunkTable.read(db, rideID: id) == .available(record), "all 600 samples including optional fields")
            try HealthOriginalSamplesChunkTable.save(db, record: record)
            check(try HealthOriginalSamplesChunkTable.read(db, rideID: id) == .available(record), "idempotent")
            let conflict = HealthRideOriginalSamples(rideID: id, startedAt: origin, finalizedAt: origin.addingTimeInterval(600), samples: Array(samples.dropLast()))
            fails("reject conflicting original") { try HealthOriginalSamplesChunkTable.save(db, record: conflict) }
            check(try HealthOriginalSamplesChunkTable.read(db, rideID: id) == .available(record), "original survives conflict")
            try HealthOriginalSamplesChunkTable.beginRemoval(db, identity: identity)
        }
        // A live writer must prevent opportunistic inventory from opening a second handle.
        DispatchQueue.global().async {
            gate.withConnection {
                var raw: OpaquePointer?
                precondition(sqlite3_open_v2(url.path, &raw, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK)
                guard let db = raw else { fatalError("writer") }
                defer { sqlite3_close(db) }
                precondition(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
                entered.signal()
                precondition(release.wait(timeout: .now()+10) == .success)
                precondition(sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK)
            }
            completed.signal()
        }
        check(entered.wait(timeout: .now()+10) == .success, "writer entered")
        do { _ = try gate.tryInventory { try HealthOriginalInventoryDB.pending(at: url) }; fatalError("inventory opened during writer") }
        catch UnifiedRideDBAccessGate.Failure.busy { n += 1 }
        release.signal()
        check(completed.wait(timeout: .now()+10) == .success, "writer completed")
        let before = try Data(contentsOf: url)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        check(try gate.tryInventory { try HealthOriginalInventoryDB.pending(at: url) } == [identity], "verified pending intent")
        check(try Data(contentsOf: url) == before && FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == names, "inventory changed nothing")
        try withDB { db in
            check(try HealthOriginalSamplesChunkTable.read(db, rideID: id) == .removalPending, "pending hidden from export")
            try HealthOriginalSamplesChunkTable.resolveRemoval(db, identity: identity, evidence: .archiveAndGPXPresent)
            check(try HealthOriginalSamplesChunkTable.read(db, rideID: id) == .available(record), "rollback restores original")
            try HealthOriginalSamplesChunkTable.beginRemoval(db, identity: identity)
            try HealthOriginalSamplesChunkTable.resolveRemoval(db, identity: identity, evidence: .confirmedAbsentFromValidArchive)
            check(try HealthOriginalSamplesChunkTable.read(db, rideID: id) == .removed, "tombstone")
            fails("no resurrection") { try HealthOriginalSamplesChunkTable.save(db, record: record) }
        }
        check(try gate.tryInventory { try HealthOriginalInventoryDB.pending(at: url) }.isEmpty, "resolved intent gone")
        fails("release after failing writer") { try gate.withConnection { throw NSError(domain: "fixture", code: 2) } }
        fails("release after failing inventory") { try gate.tryInventory { throw NSError(domain: "fixture", code: 3) } }
        check(gate.withConnection { 7 } == 7, "lock released")
        print("\(n)/\(n) original storage and shared gate assertions passed (synthetic SQLite)")
    }
}
