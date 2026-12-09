import Foundation

/// Fresh, locally derived eligibility and actual capability/authorization status.
/// The provider must revalidate the finalized archive and origin, not trust GPX labels.
struct HealthExportGates: Equatable {
    var eligible: Bool
    var enabled: Bool
    var healthAvailable: Bool
    var workoutWriteAuthorized: Bool
    var routeWriteAuthorized: Bool

    var blockedReason: String? {
        if !eligible { return "rideNotVerified" }
        if !enabled { return "exportNotEnabled" }
        if !healthAvailable { return "healthUnavailable" }
        return nil
    }
}

/// The HealthKit adapter is responsible for making the same final payload and
/// authorization checks immediately before its first external write invocation.
/// A timeout, error callback or cancellation AFTER invoking an external write
/// is never proof of non-submission.
enum HealthExportSubmissionOutcome: Equatable {
    case definitelyNotSubmitted
    case submittedOrUncertain
}

@MainActor protocol HealthExportRemoteAdapter {
    func observeWorkout(_ checkpoint: HealthExportCheckpoint) async -> HealthExportObservation
    func observeRoute(_ checkpoint: HealthExportCheckpoint, workoutID: UUID) async -> HealthExportObservation
    func submitWorkout(_ pending: HealthExportCheckpoint) async -> HealthExportSubmissionOutcome
    func submitRoute(_ pending: HealthExportCheckpoint, workoutID: UUID) async -> HealthExportSubmissionOutcome
}

/// Storage operations must use committed, versioned compare-and-swap semantics.
@MainActor protocol HealthExportDurableStore {
    func prepare(rideID: UUID, hasRoute: Bool) throws -> StoredHealthExportCheckpoint
    func advance(expected: StoredHealthExportCheckpoint, to next: HealthExportCheckpoint) throws -> StoredHealthExportCheckpoint?
    func resetDefinitelyNotSubmitted(expected: StoredHealthExportCheckpoint) throws -> StoredHealthExportCheckpoint?
}

enum HealthExportCoordinatorResult: Equatable {
    case waiting(String)
    case advanced
    case submittedAwaitingLookup
    case retryableNotSubmitted
    case raceLost
    case terminal
}

enum HealthExportCoordinatorError: Error { case invalidStoreReceipt }

/// At most one external write invocation per step; durable preparation, claim and justified reset can each occur.
/// A scheduler may call again after a confirmed state transition, but must
/// back off on uncertain submissions, missing permissions or unavailable reads.
@MainActor enum HealthExportCoordinator {
    static func step(rideID: UUID, hasRoute: Bool,
                     gates: () throws -> HealthExportGates,
                     storage: HealthExportDurableStore,
                     remote: HealthExportRemoteAdapter) async throws -> HealthExportCoordinatorResult {
        guard !Task.isCancelled else { return .waiting("cancelled") }
        let initial = try gates()
        if let reason = initial.blockedReason { return .waiting(reason) }
        let stored = try storage.prepare(rideID: rideID, hasRoute: hasRoute)
        let state = stored.checkpoint
        guard stored.revision >= 0, state.isValid,
              state.rideID == rideID, state.hasRoute == hasRoute else {
            throw HealthExportCoordinatorError.invalidStoreReceipt
        }
        if state.phase == .complete || state.phase == .removed { return .terminal }
        let workout = await remote.observeWorkout(state)
        guard !Task.isCancelled else { return .waiting("cancelled") }
        if let reason = try gates().blockedReason { return .waiting(reason) }
        var route = HealthExportObservation.unavailable
        // Do not query or submit a route until its exact saved workout has
        // been identified again. A foreign or missing parent fails closed.
        if state.hasRoute, state.phase == .workoutSaved || state.phase == .routePending,
           let parent = state.workoutID, workout == .found(parent) {
            route = await remote.observeRoute(state, workoutID: parent)
        }
        guard !Task.isCancelled else { return .waiting("cancelled") }
        let current = try gates()
        let decision = HealthExportReconciliation.next(state, eligible: current.eligible,
            exportEnabled: current.enabled, healthAvailable: current.healthAvailable,
            workoutWriteAuthorized: current.workoutWriteAuthorized, routeWriteAuthorized: current.routeWriteAuthorized,
            workout: workout, route: route)
        switch decision {
        case .wait(let why): return .waiting(why)
        case .noAction: return .terminal
        case .persist(let next):
            guard let receipt = try storage.advance(expected: stored, to: next) else { return .raceLost }
            try verify(receipt, previous: stored, next: next)
            return .advanced
        case .saveWorkout(let syncID, let version, let pending):
            guard syncID == pending.workoutSyncID, version == HealthExportCheckpoint.syncVersion else {
                throw HealthExportCoordinatorError.invalidStoreReceipt
            }
            return try await claimAndSubmit(stored: stored, pending: pending, gates: gates, storage: storage, isRoute: false) {
                await remote.submitWorkout(pending)
            }
        case .saveRoute(let parent, let syncID, let version, let pending):
            guard parent == pending.workoutID, syncID == pending.routeSyncID, version == HealthExportCheckpoint.syncVersion else {
                throw HealthExportCoordinatorError.invalidStoreReceipt
            }
            return try await claimAndSubmit(stored: stored, pending: pending, gates: gates, storage: storage, isRoute: true) {
                await remote.submitRoute(pending, workoutID: parent)
            }
        }
    }

    private static func verify(_ receipt: StoredHealthExportCheckpoint,
                               previous: StoredHealthExportCheckpoint, next: HealthExportCheckpoint) throws {
        guard previous.revision < Int64.max, receipt.revision == previous.revision + 1,
              receipt.checkpoint == next, next.isValid else { throw HealthExportCoordinatorError.invalidStoreReceipt }
    }

    private static func claimAndSubmit(stored: StoredHealthExportCheckpoint, pending: HealthExportCheckpoint,
                                       gates: () throws -> HealthExportGates, storage: HealthExportDurableStore,
                                       isRoute: Bool, submit: () async -> HealthExportSubmissionOutcome) async throws -> HealthExportCoordinatorResult {
        // CAS returns only after durable commit. No write can be attempted
        // after failure, a stale reader, or an invalid storage receipt.
        guard let claim = try storage.advance(expected: stored, to: pending) else { return .raceLost }
        try verify(claim, previous: stored, next: pending)
        let final: HealthExportGates
        do { final = try gates() }
        catch {
            // No remote call yet, so a reset is justified. Never mask a reset
            // error by treating the operation as successful.
            _ = try reset(claim, storage: storage)
            throw error
        }
        if Task.isCancelled || final.blockedReason != nil || !(isRoute ? final.routeWriteAuthorized : final.workoutWriteAuthorized) {
            guard try reset(claim, storage: storage) else { return .raceLost }
            return .waiting(Task.isCancelled ? "cancelled" : final.blockedReason ?? (isRoute ? "routeAuthorization" : "workoutAuthorization"))
        }
        let outcome = await submit()
        switch outcome {
        case .submittedOrUncertain:
            // Even a positive callback is reconciled via the exact remote
            // identity. Never reset from timeout/cancellation/empty query.
            return .submittedAwaitingLookup
        case .definitelyNotSubmitted:
            guard try reset(claim, storage: storage) else { return .raceLost }
            return .retryableNotSubmitted
        }
    }

    private static func reset(_ claim: StoredHealthExportCheckpoint,
                              storage: HealthExportDurableStore) throws -> Bool {
        guard let next = HealthExportReconciliation.definitelyNotSubmitted(claim.checkpoint) else {
            throw HealthExportCoordinatorError.invalidStoreReceipt
        }
        guard let receipt = try storage.resetDefinitelyNotSubmitted(expected: claim) else { return false }
        try verify(receipt, previous: claim, next: next)
        return true
    }
}
