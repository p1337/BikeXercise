import Foundation
import SQLite3

@main struct HealthExportCheckpointTableSelfTest {
    static func main() throws {
        var n = 0
        func check(_ actual: Bool, _ label: String) { precondition(actual, label); n += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("health-checkpoint-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("rides.sqlite3").path
        func connect() -> OpaquePointer {
            var handle: OpaquePointer?
            precondition(sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK)
            sqlite3_busy_timeout(handle, 5000)
            return handle!
        }
        let db = connect(); defer { sqlite3_close(db) }
        // Existing ride table must not be changed or discarded.
        check(sqlite3_exec(db, "CREATE TABLE rides (id TEXT PRIMARY KEY, metadata BLOB NOT NULL); INSERT INTO rides VALUES ('fixture', X'01')", nil, nil, nil) == SQLITE_OK, "fixture table")
        let id = UUID(), workoutID = UUID(), routeID = UUID()
        let missing = try HealthExportCheckpointTable.read(db, rideID: id)
        check(missing == nil, "missing checkpoint")
        let original = try HealthExportCheckpointTable.getOrCreate(db, rideID: id, hasRoute: true)
        let same = try HealthExportCheckpointTable.getOrCreate(db, rideID: id, hasRoute: true)
        check(original == same && original.revision == 0, "getOrCreate is idempotent")
        do { _ = try HealthExportCheckpointTable.getOrCreate(db, rideID: id, hasRoute: false); check(false, "route changed") } catch { check(true, "immutable route intent") }
        var pending = original.checkpoint; pending.phase = .workoutPending
        let lock = NSLock(); var wins = 0; var failures = 0
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            let worker = connect(); defer { sqlite3_close(worker) }
            do {
                let result = try HealthExportCheckpointTable.advance(worker, expected: original, to: pending)
                lock.lock(); if result != nil { wins += 1 }; lock.unlock()
            } catch { lock.lock(); failures += 1; lock.unlock() }
        }
        check(wins == 1 && failures == 0,"one durable claim across independent connections")
        let fresh = connect(); defer { sqlite3_close(fresh) }
        let claimed = try HealthExportCheckpointTable.read(fresh, rideID: id)!
        check(claimed.revision == 1 && claimed.checkpoint == pending,"pending committed across connections")
        let stale = try HealthExportCheckpointTable.advance(db, expected: original, to: pending)
        check(stale == nil,"stale claim rejected")
        // No real save submitted in this test, so resetting is explicitly safe.
        let reset = try HealthExportCheckpointTable.resetDefinitelyNotSubmitted(db, expected: claimed)!
        check(reset.revision == 2 && reset.checkpoint == original.checkpoint,"reset retains monotonic revision")
        let aba = try HealthExportCheckpointTable.advance(db, expected: original, to: pending)
        check(aba == nil,"ABA stale ready cannot claim after reset")
        let secondClaim = try HealthExportCheckpointTable.advance(db, expected: reset, to: pending)!
        var saved = pending; saved.phase = .workoutSaved; saved.workoutID = workoutID
        let confirmed = try HealthExportCheckpointTable.advance(db, expected: secondClaim, to: saved)!
        check(confirmed.revision == 4 && confirmed.checkpoint.workoutID == workoutID,"workout receipt")
        var wrong = saved; wrong.phase = .routePending; wrong.workoutID = UUID()
        do { _ = try HealthExportCheckpointTable.advance(db, expected: confirmed, to: wrong); check(false,"changed workout") } catch { check(true,"workout identity immutable") }
        var routePending = saved; routePending.phase = .routePending
        let routeClaim = try HealthExportCheckpointTable.advance(db, expected: confirmed, to: routePending)!
        check(routeClaim.revision == 5,"route claim separate")
        var complete = routePending; complete.phase = .complete; complete.routeID = routeID
        let completeState = try HealthExportCheckpointTable.advance(db, expected: routeClaim, to: complete)!
        check(completeState.revision == 6,"route receipt")
        let durable = try HealthExportCheckpointTable.read(fresh, rideID: id)
        check(durable == completeState,"receipts durable")
        do { _ = try HealthExportCheckpointTable.advance(db, expected: completeState, to: pending); check(false,"terminal reset") } catch { check(true,"terminal state not reset") }
        let removedID = UUID()
        let beforeRemoval = try HealthExportCheckpointTable.getOrCreate(db, rideID: removedID, hasRoute: false)
        var imported = beforeRemoval.checkpoint; imported.phase = .workoutSaved; imported.workoutID = UUID()
        let adopted = try HealthExportCheckpointTable.advance(db, expected: beforeRemoval, to: imported)!
        var removed = imported; removed.phase = .removed
        let terminal = try HealthExportCheckpointTable.advance(db, expected: adopted, to: removed)!
        let reopenRemoved = try HealthExportCheckpointTable.getOrCreate(fresh, rideID: removedID, hasRoute: false)
        check(terminal == reopenRemoved,"removed checkpoint not resurrected")
        // An uncommitted external transaction must not grant a claim.
        check(sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil) == SQLITE_OK,"outer transaction")
        do { _ = try HealthExportCheckpointTable.getOrCreate(db, rideID: UUID(), hasRoute: false); check(false,"nested transaction") } catch { check(true,"nested transaction fails closed") }
        check(sqlite3_exec(db,"ROLLBACK",nil,nil,nil) == SQLITE_OK,"rollback outer")
        // A real shared read lock permits a reserved writer but blocks COMMIT
        // in rollback-journal mode. Failed COMMIT must not grant a claim.
        let blockedID = UUID()
        let blocked = try HealthExportCheckpointTable.getOrCreate(db, rideID: blockedID, hasRoute: false)
        var blockedPending = blocked.checkpoint; blockedPending.phase = .workoutPending
        let reader = connect(); defer { sqlite3_close(reader) }
        check(sqlite3_exec(db,"PRAGMA journal_mode=DELETE",nil,nil,nil) == SQLITE_OK,"rollback journal fixture")
        check(sqlite3_exec(reader,"BEGIN; SELECT count(*) FROM health_export_checkpoints",nil,nil,nil) == SQLITE_OK,"read lock acquired")
        sqlite3_busy_timeout(db, 0)
        do { _ = try HealthExportCheckpointTable.advance(db, expected: blocked, to: blockedPending); check(false,"blocked commit granted a claim") } catch { check(true,"busy commit fails closed") }
        check(sqlite3_get_autocommit(db) != 0,"failed commit rolled back")
        check(sqlite3_exec(reader,"ROLLBACK",nil,nil,nil) == SQLITE_OK,"read lock released")
        sqlite3_busy_timeout(db, 5000)
        let notClaimed = try HealthExportCheckpointTable.read(db, rideID: blockedID)
        check(notClaimed == blocked,"failed commit left original ready")
        let afterLock = try HealthExportCheckpointTable.advance(db, expected: blocked, to: blockedPending)
        check(afterLock?.revision == 1,"claim after lock released")
        let unsafe = connect(); defer { sqlite3_close(unsafe) }
        check(sqlite3_exec(unsafe,"PRAGMA journal_mode=MEMORY",nil,nil,nil) == SQLITE_OK,"unsafe journal fixture")
        do { _ = try HealthExportCheckpointTable.getOrCreate(unsafe, rideID: UUID(), hasRoute: false); check(false,"memory journal claim") } catch { check(true,"non-durable journal rejected") }
        check(sqlite3_exec(unsafe,"PRAGMA journal_mode=DELETE",nil,nil,nil) == SQLITE_OK,"restore durable journal")
        let pendingAfterRestart = try HealthExportCheckpointTable.read(fresh, rideID: blockedID)!
        let unknownOutcome = HealthExportReconciliation.next(pendingAfterRestart.checkpoint, eligible: true, exportEnabled: true, healthAvailable: true, workoutWriteAuthorized: true, routeWriteAuthorized: true, workout: .notFound, route: .notFound)
        check(unknownOutcome == .wait("workoutWriteUncertain"),"restart after committed pending cannot blindly resubmit")
        let corrupt = UUID()
        _ = try HealthExportCheckpointTable.getOrCreate(db, rideID: corrupt, hasRoute: false)
        check(sqlite3_exec(db,"UPDATE health_export_checkpoints SET payload=X'00' WHERE ride_id='\(corrupt.uuidString.lowercased())'",nil,nil,nil) == SQLITE_OK,"corrupt fixture")
        do { _ = try HealthExportCheckpointTable.getOrCreate(db, rideID: corrupt, hasRoute: false); check(false,"corrupt treated as absent") } catch { check(true,"corrupt fails closed") }
        var stmt: OpaquePointer?
        check(sqlite3_prepare_v2(db,"SELECT count(*) FROM rides WHERE id='fixture'",-1,&stmt,nil) == SQLITE_OK,"existing rides table")
        check(sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt,0) == 1,"existing ride preserved")
        sqlite3_finalize(stmt)
        print("\(n)/\(n) SQLite Health export checkpoint assertions passed")
    }
}
