#if HEALTHKIT_ENABLED && canImport(HealthKit)
import Foundation
import HealthKit
import CoreLocation

/// Writes one immutable, revalidated ride through the existing durable
/// coordinator. Only HealthKit query results establish a remote receipt.
@MainActor
final class HealthKitExportAdapter: HealthExportRemoteAdapter {
    let store: HKHealthStore
    let payload: HealthExportPayload
    private let finalGate: (_ isRoute: Bool) throws -> Bool
    private let stillEnabled: () -> Bool
    private var observedWorkout: HKWorkout?
    private(set) var lastIssue: String?

    init(store: HKHealthStore, payload: HealthExportPayload,
         stillEnabled: @escaping () -> Bool,
         finalGate: @escaping (_ isRoute: Bool) throws -> Bool) {
        self.store = store
        self.payload = payload
        self.stillEnabled = stillEnabled
        self.finalGate = finalGate
    }

    static var workoutType: HKWorkoutType { HKObjectType.workoutType() }
    static var routeType: HKSeriesType { HKSeriesType.workoutRoute() }
    static func quantityType(_ kind: HealthExportQuantity.Kind) -> HKQuantityType? {
        switch kind {
        case .distanceCycling: return HKObjectType.quantityType(forIdentifier: .distanceCycling)
        case .cyclingSpeed: return HKObjectType.quantityType(forIdentifier: .cyclingSpeed)
        case .heartRate: return HKObjectType.quantityType(forIdentifier: .heartRate)
        case .cyclingCadence: return HKObjectType.quantityType(forIdentifier: .cyclingCadence)
        case .cyclingPower: return HKObjectType.quantityType(forIdentifier: .cyclingPower)
        }
    }
    static var writeTypes: Set<HKSampleType> {
        var result: Set<HKSampleType> = [workoutType, routeType]
        for kind in HealthExportQuantity.Kind.allCases {
            if let type = quantityType(kind) { result.insert(type) }
        }
        return result
    }

    var workoutWriteAuthorized: Bool {
        guard let distance = Self.quantityType(.distanceCycling) else { return false }
        return store.authorizationStatus(for: Self.workoutType) == .sharingAuthorized &&
            store.authorizationStatus(for: distance) == .sharingAuthorized
    }
    var routeWriteAuthorized: Bool {
        store.authorizationStatus(for: Self.routeType) == .sharingAuthorized
    }

    func observeWorkout(_ checkpoint: HealthExportCheckpoint) async -> HealthExportObservation {
        observedWorkout = nil
        guard checkpoint.rideID == payload.rideID, checkpoint.isValid, !Task.isCancelled else { return .unavailable }
        do {
            let samples = try await query(type: Self.workoutType, predicate: syncPredicate(checkpoint.workoutSyncID))
            guard !Task.isCancelled, samples.allSatisfy({ $0 is HKWorkout }) else { return .unavailable }
            let workouts = samples.compactMap { $0 as? HKWorkout }
            let objects = workouts.map { remoteObject($0, parent: nil) }
            // Apple documents that, even without general read authorization,
            // the app can read its own saved samples. A successful authorization
            // dialog is NOT used as proof of read access. Empty queries are
            // trusted only with current share permission and a complete query.
            let completeOwnLookup = !workouts.isEmpty ||
                store.authorizationStatus(for: Self.workoutType) == .sharingAuthorized
            let result = HealthExportReconciliation.observation(objects, completeOwnSourceLookup: completeOwnLookup,
                expectedSource: HKSource.default().bundleIdentifier,
                expectedSyncID: checkpoint.workoutSyncID, parent: nil)
            if case .found(let id) = result {
                guard let workout = workouts.first(where: { $0.uuid == id }),
                      workout.workoutActivityType == .cycling,
                      sameStoredDate(workout.startDate, payload.start),
                      sameStoredDate(workout.endDate, payload.end) else { return .ambiguous }
                observedWorkout = workout
            }
            return result
        } catch {
            lastIssue = error.localizedDescription
            return .unavailable
        }
    }

    func observeRoute(_ checkpoint: HealthExportCheckpoint, workoutID: UUID) async -> HealthExportObservation {
        guard checkpoint.rideID == payload.rideID, checkpoint.workoutID == workoutID,
              let workout = observedWorkout, workout.uuid == workoutID, !Task.isCancelled else { return .unavailable }
        do {
            // First find the exact sync identity without hiding a conflicting
            // version, source or parent behind an overly narrow predicate.
            let samples = try await query(type: Self.routeType, predicate: syncPredicate(checkpoint.routeSyncID))
            guard !Task.isCancelled, samples.allSatisfy({ $0 is HKWorkoutRoute }) else { return .unavailable }
            if samples.isEmpty { return routeWriteAuthorized ? .notFound : .unavailable }
            guard samples.count == 1, let route = samples.first as? HKWorkoutRoute else { return .ambiguous }
            let association = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(from: workout),
                HKQuery.predicateForObject(with: route.uuid)
            ])
            let associated = try await query(type: Self.routeType, predicate: association)
            guard !Task.isCancelled else { return .unavailable }
            guard associated.count == 1, associated.first?.uuid == route.uuid else {
                return routeWriteAuthorized ? .ambiguous : .unavailable
            }
            return HealthExportReconciliation.observation([remoteObject(route, parent: workoutID)],
                completeOwnSourceLookup: true, expectedSource: HKSource.default().bundleIdentifier,
                expectedSyncID: checkpoint.routeSyncID, parent: workoutID)
        } catch {
            lastIssue = error.localizedDescription
            return .unavailable
        }
    }

    func submitWorkout(_ pending: HealthExportCheckpoint) async -> HealthExportSubmissionOutcome {
        guard pending.rideID == payload.rideID, pending.phase == .workoutPending,
              pending.isValid, !Task.isCancelled, stillEnabled(),
              workoutWriteAuthorized, (try? finalGate(false)) == true else { return .definitelyNotSubmitted }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .cycling
        configuration.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        var finishInvoked = false
        do {
            try await builder.beginCollection(at: payload.start)
            try await builder.addMetadata(metadata(syncID: pending.workoutSyncID))
            let events = payload.pauses.flatMap { pause -> [HKWorkoutEvent] in
                var result = [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil)]
                if !pause.endedByFinish {
                    result.append(HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: pause.end, duration: 0), metadata: nil))
                }
                return result
            }
            if !events.isEmpty { try await builder.addWorkoutEvents(events) }
            let samples = payload.quantities.enumerated().compactMap { index, value -> HKQuantitySample? in
                guard let type = Self.quantityType(value.kind),
                      store.authorizationStatus(for: type) == .sharingAuthorized else { return nil }
                return HKQuantitySample(type: type, quantity: HKQuantity(unit: unit(value.kind), doubleValue: value.value),
                    start: value.start, end: value.end,
                    metadata: metadata(syncID: "bikeexercise.export.measurement.v1.\(payload.rideID.uuidString.lowercased()).\(index)"))
            }
            for offset in stride(from: 0, to: samples.count, by: 256) {
                guard !Task.isCancelled, stillEnabled() else {
                    builder.discardWorkout()
                    return .definitelyNotSubmitted
                }
                try await builder.addSamples(Array(samples[offset..<min(offset + 256, samples.count)]))
            }
            try await builder.endCollection(at: payload.end)
            guard !Task.isCancelled, stillEnabled(), workoutWriteAuthorized,
                  try finalGate(false) else {
                builder.discardWorkout()
                return .definitelyNotSubmitted
            }
            // Apple: finishWorkout creates and saves the workout and associated
            // data; discardWorkout before this call saves no workout. Once the
            // call is invoked, even nil/error/lock/cancellation is uncertain.
            finishInvoked = true
            _ = try await builder.finishWorkout()
            return .submittedOrUncertain
        } catch {
            lastIssue = error.localizedDescription
            if !finishInvoked { builder.discardWorkout(); return .definitelyNotSubmitted }
            return .submittedOrUncertain
        }
    }

    func submitRoute(_ pending: HealthExportCheckpoint, workoutID: UUID) async -> HealthExportSubmissionOutcome {
        guard pending.rideID == payload.rideID, pending.phase == .routePending,
              pending.workoutID == workoutID, pending.isValid,
              !Task.isCancelled, stillEnabled(), routeWriteAuthorized,
              (try? finalGate(true)) == true,
              await observeWorkout(pending) == .found(workoutID),
              let workout = observedWorkout, workout.uuid == workoutID else { return .definitelyNotSubmitted }
        // A route may be resumed after a prior process saved its workout; this
        // public builder initializer associates that route with the saved UUID.
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        var finishInvoked = false
        do {
            for offset in stride(from: 0, to: payload.route.count, by: 256) {
                guard !Task.isCancelled, stillEnabled() else { return .definitelyNotSubmitted }
                let points = payload.route[offset..<min(offset + 256, payload.route.count)].map { sample in
                    CLLocation(coordinate: CLLocationCoordinate2D(latitude: sample.latitude, longitude: sample.longitude),
                        altitude: sample.altitude, horizontalAccuracy: sample.horizontalAccuracy,
                        verticalAccuracy: sample.verticalAccuracy, course: sample.courseDegrees,
                        courseAccuracy: sample.courseAccuracyDegrees ?? -1,
                        speed: sample.speedMetersPerSecond, speedAccuracy: sample.speedAccuracyMetersPerSecond ?? -1,
                        timestamp: sample.timestamp)
                }
                try await builder.insertRouteData(points)
            }
            guard !Task.isCancelled, stillEnabled(), routeWriteAuthorized,
                  try finalGate(true) else { return .definitelyNotSubmitted }
            finishInvoked = true
            _ = try await builder.finishRoute(with: workout, metadata: metadata(syncID: pending.routeSyncID))
            return .submittedOrUncertain
        } catch {
            lastIssue = error.localizedDescription
            return finishInvoked ? .submittedOrUncertain : .definitelyNotSubmitted
        }
    }

    private func unit(_ kind: HealthExportQuantity.Kind) -> HKUnit {
        switch kind {
        case .distanceCycling: return .meter()
        case .cyclingSpeed: return HKUnit.meter().unitDivided(by: .second())
        case .heartRate, .cyclingCadence: return HKUnit.count().unitDivided(by: .minute())
        case .cyclingPower: return .watt()
        }
    }

    private func metadata(syncID: String) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: syncID,
         HKMetadataKeySyncVersion: HealthExportCheckpoint.syncVersion,
         HKMetadataKeyIndoorWorkout: false,
         "de.p1337.BikeXercise.activityOrigin": "explicitOutdoorCycling.v1"]
    }

    private func syncPredicate(_ id: String) -> NSPredicate {
        HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id])
    }

    private func remoteObject(_ sample: HKSample, parent: UUID?) -> HealthExportRemoteObject {
        HealthExportRemoteObject(id: sample.uuid, sourceBundleID: sample.sourceRevision.source.bundleIdentifier,
            syncID: sample.metadata?[HKMetadataKeySyncIdentifier] as? String,
            syncVersion: (sample.metadata?[HKMetadataKeySyncVersion] as? NSNumber)?.intValue,
            parentWorkoutID: parent)
    }

    private func sameStoredDate(_ a: Date, _ b: Date) -> Bool {
        a.timeIntervalSince1970.isFinite && b.timeIntervalSince1970.isFinite &&
            (a.timeIntervalSince1970 * 1000).rounded() == (b.timeIntervalSince1970 * 1000).rounded()
    }

    private func query(type: HKSampleType, predicate: NSPredicate) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[HKSample], Error>) in
            let query = HKSampleQuery(sampleType: type, predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else if let samples { continuation.resume(returning: samples) }
                else { continuation.resume(throwing: HealthExportAdapterError.incompleteQuery) }
            }
            store.execute(query)
        }
    }
}

private enum HealthExportAdapterError: Error { case incompleteQuery }
#endif
