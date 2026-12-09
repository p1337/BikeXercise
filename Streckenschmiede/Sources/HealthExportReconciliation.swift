import Foundation

/// Local checkpoint for one eligible, finalized ride. The storage adapter must
/// durably persist `.workoutPending` / `.routePending` before invoking HealthKit.
/// No HealthKit call, user data or authorization is manufactured by this core.
struct HealthExportCheckpoint: Codable, Equatable {
    enum Phase: String, Codable {
        case ready, workoutPending, workoutSaved, routePending, complete, removed
    }
    let rideID: UUID
    let hasRoute: Bool
    var phase: Phase = .ready
    var workoutID: UUID? = nil
    var routeID: UUID? = nil

    var workoutSyncID: String { "bikeexercise.export.workout.v1." + rideID.uuidString.lowercased() }
    var routeSyncID: String { "bikeexercise.export.route.v1." + rideID.uuidString.lowercased() }
    static let syncVersion = 1

    var isValid: Bool {
        switch phase {
        case .ready, .workoutPending: return workoutID == nil && routeID == nil
        case .workoutSaved: return workoutID != nil && routeID == nil
        case .routePending: return hasRoute && workoutID != nil && routeID == nil
        case .complete: return workoutID != nil && (hasRoute == (routeID != nil))
        case .removed: return workoutID != nil && routeID == nil
        }
    }
}

/// Constructed only from HealthKit's sourceRevision/source and queried sample
/// metadata, never a self-asserted origin in GPX, or a displayed app name.
struct HealthExportRemoteObject: Equatable {
    let id: UUID
    let sourceBundleID: String
    let syncID: String?
    let syncVersion: Int?
    let parentWorkoutID: UUID? // nil for a workout; exact parent for a route
}

enum HealthExportObservation: Equatable {
    case unavailable // error, lock, incomplete query, or uncertain visibility
    case notFound    // successful complete own-source lookup only
    case found(UUID)
    case ambiguous
}

enum HealthExportDecision: Equatable {
    case wait(String)
    case persist(HealthExportCheckpoint)
    case saveWorkout(syncID: String, version: Int, pending: HealthExportCheckpoint)
    case saveRoute(workoutID: UUID, syncID: String, version: Int, pending: HealthExportCheckpoint)
    case noAction
}

enum HealthExportReconciliation {
    static func observation(_ objects: [HealthExportRemoteObject]?, completeOwnSourceLookup: Bool,
                            expectedSource: String, expectedSyncID: String, parent: UUID?) -> HealthExportObservation {
        guard completeOwnSourceLookup, let objects, !expectedSource.isEmpty else { return .unavailable }
        // A matching own-source object with the wrong version or parent is a
        // conflict, never evidence of absence. Unrelated other-source samples
        // cannot prove that our export already happened; a foreign collision blocks writing.
        let sameID = objects.filter { $0.syncID == expectedSyncID }
        if sameID.isEmpty { return .notFound }
        guard sameID.count == 1, let item = sameID.first,
              item.sourceBundleID == expectedSource,
              item.syncVersion == HealthExportCheckpoint.syncVersion,
              item.parentWorkoutID == parent else { return .ambiguous }
        return .found(item.id)
    }

    /// Return a local identity only for the canonical, own-source workout metadata.
    static func ownImportRideID(_ object: HealthExportRemoteObject, expectedSource: String) -> UUID? {
        let prefix = "bikeexercise.export.workout.v1."
        guard !expectedSource.isEmpty, object.sourceBundleID == expectedSource,
              object.parentWorkoutID == nil, object.syncVersion == HealthExportCheckpoint.syncVersion,
              let syncID = object.syncID, syncID.hasPrefix(prefix),
              let id = UUID(uuidString: String(syncID.dropFirst(prefix.count))),
              syncID == HealthExportCheckpoint(rideID: id, hasRoute: false).workoutSyncID else { return nil }
        return id
    }

    static func isOwnImportEcho(_ object: HealthExportRemoteObject, expectedSource: String,
                                localRideIDs: Set<UUID>) -> Bool {
        guard let id = ownImportRideID(object, expectedSource: expectedSource) else { return false }
        return localRideIDs.contains(id)
    }

    static func next(_ state: HealthExportCheckpoint, eligible: Bool, exportEnabled: Bool,
                     healthAvailable: Bool, workoutWriteAuthorized: Bool, routeWriteAuthorized: Bool,
                     workout: HealthExportObservation, route: HealthExportObservation) -> HealthExportDecision {
        guard state.isValid else { return .wait("invalidCheckpoint") }
        if state.phase == .complete || state.phase == .removed { return .noAction }
        guard eligible else { return .wait("rideNotVerified") }
        guard exportEnabled else { return .wait("exportNotEnabled") }
        guard healthAvailable else { return .wait("healthUnavailable") }
        var updated = state
        if state.phase == .ready || state.phase == .workoutPending {
            switch workout {
            case .unavailable, .ambiguous: return .wait("workoutLookupUncertain")
            case .found(let id):
                updated.workoutID = id; updated.phase = .workoutSaved
                return .persist(updated)
            case .notFound:
                // A crash between save and local confirmation plus an empty
                // query cannot exclude a user deletion. Do not blindly create.
                guard state.phase == .ready else { return .wait("workoutWriteUncertain") }
                guard workoutWriteAuthorized else { return .wait("workoutAuthorization") }
                updated.phase = .workoutPending
                return .saveWorkout(syncID: state.workoutSyncID, version: HealthExportCheckpoint.syncVersion, pending: updated)
            }
        }
        guard let workoutID = state.workoutID else { return .wait("invalidCheckpoint") }
        switch workout {
        case .unavailable, .ambiguous: return .wait("workoutLookupUncertain")
        case .notFound:
            updated.phase = .removed; updated.routeID = nil
            return .persist(updated) // no deletion propagation or resurrection
        case .found(let observedID):
            guard observedID == workoutID else { return .wait("workoutIdentityConflict") }
        }
        if !state.hasRoute {
            updated.phase = .complete
            return .persist(updated)
        }
        switch route {
        case .unavailable, .ambiguous: return .wait("routeLookupUncertain")
        case .found(let routeID):
            updated.routeID = routeID; updated.phase = .complete
            return .persist(updated)
        case .notFound:
            guard state.phase == .workoutSaved else { return .wait("routeWriteUncertain") }
            guard routeWriteAuthorized else { return .wait("routeAuthorization") }
            updated.phase = .routePending
            return .saveRoute(workoutID: workoutID, syncID: state.routeSyncID, version: HealthExportCheckpoint.syncVersion, pending: updated)
        }
    }

    /// Only call after a proven failure before submission, not a timeout or
    /// crash. A confirmed remote success is adopted through `next`.
    static func definitelyNotSubmitted(_ pending: HealthExportCheckpoint) -> HealthExportCheckpoint? {
        guard pending.isValid else { return nil }
        var next = pending
        switch pending.phase {
        case .workoutPending: next.phase = .ready
        case .routePending: next.phase = .workoutSaved
        default: return nil
        }
        return next
    }
}
