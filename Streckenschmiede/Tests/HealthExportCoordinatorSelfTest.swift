import Foundation
import SQLite3

@MainActor final class CoordinatorTestStore: HealthExportDurableStore {
    let db: OpaquePointer
    var afterAdvance: (() -> Void)?
    var rejectAdvance = false
    var falseReceipt = false
    var failedAdvance = false
    var preparations = 0
    init(_ url: URL) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let handle else {
            throw TestFailure.storage
        }
        db = handle
    }
    deinit { sqlite3_close(db) }
    func prepare(rideID: UUID, hasRoute: Bool) throws -> StoredHealthExportCheckpoint {
        preparations += 1
        return try HealthExportCheckpointTable.getOrCreate(db, rideID: rideID, hasRoute: hasRoute)
    }
    func advance(expected: StoredHealthExportCheckpoint, to next: HealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        if failedAdvance { throw TestFailure.storage }
        if rejectAdvance { return nil }
        if falseReceipt { return expected }
        let receipt = try HealthExportCheckpointTable.advance(db, expected: expected, to: next)
        afterAdvance?()
        return receipt
    }
    func resetDefinitelyNotSubmitted(expected: StoredHealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        try HealthExportCheckpointTable.resetDefinitelyNotSubmitted(db, expected: expected)
    }
    func read(_ id: UUID) throws -> StoredHealthExportCheckpoint? { try HealthExportCheckpointTable.read(db, rideID: id) }
}

enum TestFailure: Error { case storage, gate }
@MainActor final class CoordinatorTestRemote: HealthExportRemoteAdapter {
    var workout: HealthExportObservation = .notFound
    var route: HealthExportObservation = .notFound
    var outcome: HealthExportSubmissionOutcome = .submittedOrUncertain
    var workoutReads = 0, routeReads = 0, workoutWrites = 0, routeWrites = 0
    var onObserveWorkout: (() throws -> Void)?
    var onObserveRoute: (() -> Void)?
    var onSubmit: ((HealthExportCheckpoint) -> Void)?
    func observeWorkout(_ checkpoint: HealthExportCheckpoint) async -> HealthExportObservation {
        workoutReads += 1
        do { try onObserveWorkout?() } catch { return .unavailable }
        return workout
    }
    func observeRoute(_ checkpoint: HealthExportCheckpoint, workoutID: UUID) async -> HealthExportObservation {
        precondition(checkpoint.workoutID == workoutID)
        routeReads += 1; onObserveRoute?(); return route
    }
    func submitWorkout(_ pending: HealthExportCheckpoint) async -> HealthExportSubmissionOutcome {
        precondition(pending.phase == .workoutPending)
        workoutWrites += 1; onSubmit?(pending); return outcome
    }
    func submitRoute(_ pending: HealthExportCheckpoint, workoutID: UUID) async -> HealthExportSubmissionOutcome {
        precondition(pending.phase == .routePending && pending.workoutID == workoutID)
        routeWrites += 1; onSubmit?(pending); return outcome
    }
}

@main struct HealthExportCoordinatorSelfTest {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bx-export-coordinator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("rides.sqlite3")
        let store = try CoordinatorTestStore(url)
        // A second independent connection witnesses durable commit before writes.
        let witness = try CoordinatorTestStore(url)
        let base = HealthExportGates(eligible:true,enabled:true,healthAvailable:true,workoutWriteAuthorized:true,routeWriteAuthorized:true)
        var gates = base
        var gateFailure = false
        var n = 0
        func check(_ v: Bool, _ why: String) { precondition(v, why); n += 1 }
        func step(_ id: UUID, _ hasRoute: Bool, _ remote: CoordinatorTestRemote) async throws -> HealthExportCoordinatorResult {
            try await HealthExportCoordinator.step(rideID:id,hasRoute:hasRoute,gates:{ if gateFailure { throw TestFailure.gate }; return gates },storage:store,remote:remote)
        }
        let r = CoordinatorTestRemote()
        r.onSubmit = { pending in
            check((try! witness.read(pending.rideID))?.checkpoint == pending,"commit visible on independent connection before submit")
        }
        let blockedID = UUID()
        for mask in 0..<8 {
            gates = base; gates.eligible = mask & 1 != 0; gates.enabled = mask & 2 != 0; gates.healthAvailable = mask & 4 != 0
            if mask == 7 { continue }
            check(try await step(blockedID,false,r) == .waiting(gates.blockedReason!),"all gate combinations fail closed")
            check(try witness.read(blockedID) == nil,"ineligible ride creates no checkpoint")
        }
        check(r.workoutReads == 0 && r.workoutWrites == 0 && store.preparations == 0,"no external lookup or checkpoint for blocked ride")
        gates = base
        let id = UUID(); let workoutID = UUID(); let routeID = UUID()
        check(try await step(id,true,r) == .submittedAwaitingLookup,"first workout submission")
        check(r.workoutWrites == 1 && r.routeWrites == 0 && r.routeReads == 0,"no premature route")
        check(try await step(id,true,r) == .waiting("workoutWriteUncertain"),"empty query after submit never duplicates")
        check(r.workoutWrites == 1,"one submission")
        r.workout = .found(workoutID)
        check(try await step(id,true,r) == .advanced,"adopt exact workout")
        check(try witness.read(id)?.checkpoint.phase == .workoutSaved,"durable workout receipt")
        gates.routeWriteAuthorized = false
        check(try await step(id,true,r) == .waiting("routeAuthorization"),"separate route permission")
        gates = base
        check(try await step(id,true,r) == .submittedAwaitingLookup,"submit exact route after durable claim")
        check(try await step(id,true,r) == .waiting("routeWriteUncertain"),"empty route query never duplicates")
        check(r.routeWrites == 1 && r.workoutWrites == 1,"separate claims")
        r.route = .found(routeID)
        check(try await step(id,true,r) == .advanced,"adopt route receipt")
        check(try witness.read(id)?.checkpoint.phase == .complete,"complete exact identities")
        let reads = r.workoutReads
        check(try await step(id,true,r) == .terminal && r.workoutReads == reads,"terminal does not query or replay")
        let before = r.workoutWrites
        let noRoute = UUID()
        r.workout = .notFound; r.route = .notFound
        gates.workoutWriteAuthorized = false
        check(try await step(noRoute,false,r) == .waiting("workoutAuthorization"),"write permission not inferred from lookup")
        gates = base
        r.outcome = .definitelyNotSubmitted
        check(try await step(noRoute,false,r) == .retryableNotSubmitted,"known non-submission reset")
        check(try witness.read(noRoute)?.checkpoint.phase == .ready,"reset only known non-submission")
        r.outcome = .submittedOrUncertain
        check(try await step(noRoute,false,r) == .submittedAwaitingLookup,"retry only proven non-submission")
        check(r.workoutWrites == before + 2,"two invocations, first proven not submitted")
        r.workout = .found(workoutID)
        check(try await step(noRoute,false,r) == .advanced,"workout receipt")
        let priorRouteReads = r.routeReads
        check(try await step(noRoute,false,r) == .advanced && r.routeReads == priorRouteReads,"no route query for route-free ride")
        let removed = UUID()
        check(try await step(removed,true,r) == .advanced,"adopt existing workout before route")
        r.workout = .notFound
        check(try await step(removed,true,r) == .advanced && (try witness.read(removed))?.checkpoint.phase == .removed,"deleted workout not resurrected")
        let writesBefore = r.workoutWrites
        check(try await step(removed,true,r) == .terminal && r.workoutWrites == writesBefore,"terminal deleted ride")
        // Revocation during await and immediately after durable claim.
        let revoked = UUID()
        r.onObserveWorkout = { gates.enabled = false }
        check(try await step(revoked,false,r) == .waiting("exportNotEnabled"),"recheck gates after async lookup")
        r.onObserveWorkout = nil; gates = base
        store.afterAdvance = { gates.workoutWriteAuthorized = false }
        check(try await step(revoked,false,r) == .waiting("workoutAuthorization"),"recheck after durable claim")
        check(try witness.read(revoked)?.checkpoint.phase == .ready && r.workoutWrites == writesBefore,"no write, safely reset")
        gates = base; store.afterAdvance = { gateFailure = true }
        do { _ = try await step(revoked,false,r); preconditionFailure("gate error ignored") } catch TestFailure.gate { n += 1 }
        check(try witness.read(revoked)?.checkpoint.phase == .ready,"gate failure before submission safely reset")
        gateFailure = false; store.afterAdvance = nil
        store.failedAdvance = true
        do { _ = try await step(revoked,false,r); preconditionFailure("storage error ignored") } catch TestFailure.storage { n += 1 }
        store.failedAdvance = false; store.falseReceipt = true
        do { _ = try await step(revoked,false,r); preconditionFailure("false receipt accepted") } catch HealthExportCoordinatorError.invalidStoreReceipt { n += 1 }
        store.falseReceipt = false; store.rejectAdvance = true
        check(try await step(revoked,false,r) == .raceLost && r.workoutWrites == writesBefore,"stale claim never submits")
        store.rejectAdvance = false
        // A competing actor wins during a lookup. Real CAS denies the old snapshot.
        let raced = UUID()
        r.onObserveWorkout = {
            let first = try witness.prepare(rideID:raced,hasRoute:false)
            var pending = first.checkpoint; pending.phase = .workoutPending
            check(try witness.advance(expected:first,to:pending) != nil,"competitor commits claim")
        }
        check(try await step(raced,false,r) == .raceLost,"real independent-connection CAS rejects stale reader")
        let racedState = try witness.read(raced)
        check(r.workoutWrites == writesBefore && racedState?.checkpoint.phase == .workoutPending,"no duplicate after race")
        r.onObserveWorkout = nil
        // Ambiguous and unavailable remote lookups never initiate any write.
        let uncertain = UUID()
        for o in [HealthExportObservation.unavailable,.ambiguous] {
            r.workout = o
            check(try await step(uncertain,true,r) == .waiting("workoutLookupUncertain"),"unsafe lookup")
        }
        check(r.workoutWrites == writesBefore,"uncertain lookups never submit")
        r.workout = .notFound
        let cancelled = Task { @MainActor in try await step(UUID(),false,r) }
        cancelled.cancel()
        check(try await cancelled.value == .waiting("cancelled") && r.workoutWrites == writesBefore,"cancel before preparation")
        print("\(n)/\(n) Health export coordinator assertions passed (synthetic remote, real SQLite)")
    }
}
