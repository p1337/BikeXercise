import Foundation

struct HealthExportQuantity: Equatable {
    enum Kind: String, CaseIterable {
        case distanceCycling, cyclingSpeed, heartRate, cyclingCadence, cyclingPower
    }
    let kind: Kind
    let value: Double
    let start: Date
    let end: Date
}

struct HealthExportPayload: Equatable {
    let entry: RideArchiveEntry
    let original: HealthRideOriginalSamples
    let pauses: [HealthRidePauseTimeline.Pause]
    let activeSeconds: TimeInterval
    let quantities: [HealthExportQuantity]

    var rideID: UUID { entry.rideID }
    var start: Date { entry.startedAt }
    var end: Date { original.finalizedAt }
    var route: [RideSample] { original.samples }
    var hasRoute: Bool { true }
}

enum HealthExportEligibilityFailure: String, Error, LocalizedError {
    case unknownOrigin, unfinished, unverifiedSpeed, missingOriginal, invalidRoute, unknownPauseTimeline, inconsistentTotals

    var errorDescription: String? {
        switch self {
        case .unknownOrigin: return "Keine ausdrücklich gestartete Outdoor-Radfahrt mit eindeutigem Herkunftsnachweis."
        case .unfinished: return "Die Fahrt ist noch nicht endgültig gespeichert."
        case .unverifiedSpeed: return "Vollständiger Geschwindigkeitsnachweis unter 70 km/h fehlt."
        case .missingOriginal: return "Die unveränderten Originalmessungen fehlen oder gehören nicht zu diesem Abschluss."
        case .invalidRoute: return "Die Originalroute enthält unklare Zeit-, GPS- oder Simulationsdaten."
        case .unknownPauseTimeline: return "Fahrtzeit und Pausen sind nach einer Unterbrechung nicht eindeutig belegt."
        case .inconsistentTotals: return "Archivwerte und tatsächlicher Fahrtzeitraum stimmen nicht überein."
        }
    }
}

/// Local evidence only. A successful result grants no HealthKit permission.
/// The adapter must reload the same immutable payload before final submission.
enum HealthExportPayloadPolicy {
    static func make(entry: RideArchiveEntry, original: HealthRideOriginalSamples) throws -> HealthExportPayload {
        guard entry.isValid, let end = entry.finalizedAt,
              entry.startedAt.timeIntervalSince1970.isFinite,
              end.timeIntervalSince1970.isFinite, end > entry.startedAt else {
            throw HealthExportEligibilityFailure.unfinished
        }
        guard entry.healthActivityOrigin?.permits(rideID: entry.rideID, startedAt: entry.startedAt) == true else {
            throw HealthExportEligibilityFailure.unknownOrigin
        }
        guard entry.healthSpeedEvidence?.assessment == .belowLimitWithMeasuredEvidence,
              entry.maximumSpeedKmh < HealthRideSpeedCapture.limitKmh - 1e-9 else {
            throw HealthExportEligibilityFailure.unverifiedSpeed
        }
        guard original.isPreservable, original.samples.count == entry.pointCount,
              original.matchesArchiveIdentity(rideID: entry.rideID, start: entry.startedAt, end: end) else {
            throw HealthExportEligibilityFailure.missingOriginal
        }
        guard let route = original.routeCandidate(rideID: entry.rideID, start: entry.startedAt, end: end),
              route.allSatisfy({ sample in
                  guard sample.speedMetersPerSecond >= 0,
                        let accuracy = sample.speedAccuracyMetersPerSecond,
                        accuracy.isFinite, accuracy >= 0 else { return false }
                  return (sample.speedMetersPerSecond + accuracy) * 3.6 < HealthRideSpeedCapture.limitKmh - 1e-9
              }) else { throw HealthExportEligibilityFailure.invalidRoute }
        guard let pauses = entry.healthPauseTimeline?.exactPauses(start: entry.startedAt, end: end) else {
            throw HealthExportEligibilityFailure.unknownPauseTimeline
        }
        let total = end.timeIntervalSince(entry.startedAt)
        let paused = pauses.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        let active = total - paused
        // Archive displays integer seconds; preserve their documented rounding.
        guard active > 0, paused >= 0, active.isFinite,
              abs(Double(entry.totalSeconds) - total) < 1.001,
              abs(Double(entry.ridingSeconds) - active) < 1.001,
              abs(Double(entry.pausedSeconds) - paused) < 1.001,
              entry.distanceMeters > 0 else { throw HealthExportEligibilityFailure.inconsistentTotals }

        var quantities = [HealthExportQuantity(kind: .distanceCycling, value: entry.distanceMeters,
                                                start: entry.startedAt, end: end)]
        var seen = Set<String>()
        func add(_ kind: HealthExportQuantity.Kind, value: Double, start: Date?, end measuredEnd: Date?, range: ClosedRange<Double>) {
            guard value.isFinite, range.contains(value), let start, let measuredEnd,
                  start.timeIntervalSince1970.isFinite, measuredEnd.timeIntervalSince1970.isFinite,
                  start >= entry.startedAt, measuredEnd >= start, measuredEnd <= end else { return }
            let key = "\(kind.rawValue)|\(start.timeIntervalSinceReferenceDate)|\(measuredEnd.timeIntervalSinceReferenceDate)|\(value)"
            guard seen.insert(key).inserted else { return }
            quantities.append(.init(kind: kind, value: value, start: start, end: measuredEnd))
        }
        func fresh(_ measured: Date?, for sample: RideSample) -> Bool {
            guard let measured else { return false }
            let age = sample.timestamp.timeIntervalSince(measured)
            return age.isFinite && age >= -RideSensorSnapshotPolicy.futureTolerance &&
                age <= RideSensorSnapshotPolicy.fastMetricMaximumAge
        }
        for sample in route {
            add(.cyclingSpeed, value: sample.speedMetersPerSecond, start: sample.timestamp, end: sample.timestamp,
                range: 0...(HealthRideSpeedCapture.limitKmh / 3.6))
            // Health-derived pulse values are display/history inputs, never a
            // new measurement to write back into the same Health database.
            if sample.heartRateIsDirectBluetooth == true, let bpm = sample.heartRateBpm,
               fresh(sample.heartRateMeasuredEnd, for: sample) {
                add(.heartRate, value: Double(bpm), start: sample.heartRateMeasuredStart,
                    end: sample.heartRateMeasuredEnd, range: 20...250)
            }
            if let cadence = sample.cadenceRpm, fresh(sample.cadenceMeasuredAt, for: sample) {
                add(.cyclingCadence, value: Double(cadence), start: sample.cadenceMeasuredAt,
                    end: sample.cadenceMeasuredAt, range: 0...255)
            }
            if let watts = sample.powerWatts, fresh(sample.powerMeasuredAt, for: sample) {
                add(.cyclingPower, value: Double(watts), start: sample.powerMeasuredAt,
                    end: sample.powerMeasuredAt, range: 0...5_000)
            }
        }
        return HealthExportPayload(entry: entry, original: original, pauses: pauses,
                                   activeSeconds: active, quantities: quantities)
    }
}
