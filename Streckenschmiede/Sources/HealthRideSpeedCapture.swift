import Foundation

/// Export-only evidence. Never rewrite a RideSample, GPX, or the user's visible
/// maximum. The capture adapter must feed current-session raw locations BEFORE
/// the existing geometric route filter; unknown coverage is handled separately.
struct HealthRideSpeedCapture: Codable, Equatable {
    enum Assessment: String, Codable {
        case belowLimitWithMeasuredEvidence, incompleteOrUncertain, atOrAboveLimit, simulated
    }
    static let limitKmh = 70.0
    private(set) var rawObservationCount = 0
    private(set) var usableObservationCount = 0
    private(set) var uncertainObservationCount = 0
    private(set) var maximumReportedKmh: Double?
    private(set) var maximumEstimatedUpperKmh: Double?
    private(set) var hasAtOrAboveLimit = false
    private(set) var hasSoftwareSimulation = false
    private(set) var hasCoverageGap = false
    private(set) var lastObservationAt: Date? = nil
    // Sampling coverage policy, not a guarantee of true speed between fixes.
    static let maximumUnobservedSeconds: TimeInterval = 20

    mutating func beginRecordingInterval() { lastObservationAt = nil }

    mutating func observe(speedMetersPerSecond: Double, speedAccuracyMetersPerSecond: Double?,
                          horizontalAccuracyMeters: Double, softwareSimulated: Bool?,
                          timestamp: Date, intervalStart: Date, receivedAt: Date,
                          includeBoundaryFix: Bool = false) {
        guard timestamp.timeIntervalSinceReferenceDate.isFinite,
              intervalStart.timeIntervalSinceReferenceDate.isFinite,
              receivedAt.timeIntervalSinceReferenceDate.isFinite else {
            markCoverageGap(); return
        }
        // Batched fixes from before this recording interval normally belong
        // to an earlier pause or ride. A known resume boundary fix is retained
        // conservatively, without claiming coverage of the paused period.
        guard timestamp >= intervalStart || includeBoundaryFix else { return }
        // A fresh fix that actually triggered AutoPause resume precedes the
        // new recording interval by acquisition/dispatch latency. Preserve its
        // speed evidence, but do not claim a sample inside the interval or
        // advance the coverage cursor. GPSEvidenceAutoPause uses a 3 s age limit.
        if includeBoundaryFix, lastObservationAt == nil, timestamp < intervalStart,
           timestamp <= receivedAt, receivedAt <= intervalStart,
           intervalStart.timeIntervalSince(timestamp) <= 3 {
            record(speedMetersPerSecond: speedMetersPerSecond,
                   speedAccuracyMetersPerSecond: speedAccuracyMetersPerSecond,
                   horizontalAccuracyMeters: horizontalAccuracyMeters,
                   softwareSimulated: softwareSimulated)
            return
        }
        if timestamp < intervalStart || abs(timestamp.timeIntervalSince(receivedAt)) >= Self.maximumUnobservedSeconds {
            markCoverageGap()
        }
        let reference = lastObservationAt ?? intervalStart
        let elapsed = timestamp.timeIntervalSince(reference)
        if elapsed < 0 || elapsed > Self.maximumUnobservedSeconds || timestamp > receivedAt {
            markCoverageGap()
        }
        // Do not discard a high reading just because of reordering or a
        // duplicate timestamp. Preserve evidence and never rewind the clock.
        record(speedMetersPerSecond: speedMetersPerSecond,
               speedAccuracyMetersPerSecond: speedAccuracyMetersPerSecond,
               horizontalAccuracyMeters: horizontalAccuracyMeters,
               softwareSimulated: softwareSimulated)
        if timestamp >= intervalStart && timestamp <= receivedAt {
            lastObservationAt = max(lastObservationAt ?? intervalStart, timestamp)
        }
    }

    mutating func closeRecordingInterval(at end: Date) {
        guard let lastObservationAt,
              end.timeIntervalSince(lastObservationAt).isFinite,
              end >= lastObservationAt,
              end.timeIntervalSince(lastObservationAt) <= Self.maximumUnobservedSeconds else {
            markCoverageGap(); return
        }
    }

    // Values and error estimates are preserved as evidence, not treated as
    // guarantees about the unobserved true speed between GPS samples.
    mutating func record(speedMetersPerSecond: Double, speedAccuracyMetersPerSecond: Double?,
                         horizontalAccuracyMeters: Double, softwareSimulated: Bool?) {
        if rawObservationCount < Int.max { rawObservationCount += 1 }
        if softwareSimulated == true { hasSoftwareSimulation = true }
        if speedMetersPerSecond.isFinite, speedMetersPerSecond >= 0 {
            let kmh = speedMetersPerSecond * 3.6
            if kmh.isFinite { maximumReportedKmh = max(maximumReportedKmh ?? kmh, kmh) }
        }
        guard horizontalAccuracyMeters.isFinite, horizontalAccuracyMeters >= 0, horizontalAccuracyMeters < 40,
              speedMetersPerSecond.isFinite, speedMetersPerSecond >= 0,
              let accuracy = speedAccuracyMetersPerSecond, accuracy.isFinite, accuracy >= 0 else {
            markUncertain(); return
        }
        let upper = (speedMetersPerSecond + accuracy) * 3.6
        let lower = max(0, speedMetersPerSecond - accuracy) * 3.6
        guard upper.isFinite, lower.isFinite else { markUncertain(); return }
        if usableObservationCount < Int.max { usableObservationCount += 1 }
        maximumEstimatedUpperKmh = max(maximumEstimatedUpperKmh ?? upper, upper)
        // Treat numerical proximity to the cutoff conservatively. This avoids
        // a binary floating-point representation of 70.0 slipping underneath.
        let margin = 1e-9
        if lower >= Self.limitKmh - margin && speedMetersPerSecond * 3.6 >= Self.limitKmh - margin {
            hasAtOrAboveLimit = true
        } else if upper >= Self.limitKmh - margin {
            markUncertain()
        }
    }

    mutating func markCoverageGap() { hasCoverageGap = true }

    private mutating func markUncertain() {
        if uncertainObservationCount < Int.max { uncertainObservationCount += 1 }
    }

    /// This describes only the captured speed evidence. It is never sufficient
    /// by itself to authorize exporting a ride or to infer that it was cycling.
    var assessment: Assessment {
        if hasSoftwareSimulation { return .simulated }
        if hasAtOrAboveLimit { return .atOrAboveLimit }
        guard rawObservationCount > 0, usableObservationCount == rawObservationCount,
              uncertainObservationCount == 0, !hasCoverageGap,
              let upper = maximumEstimatedUpperKmh, upper.isFinite,
              upper < Self.limitKmh - 1e-9 else { return .incompleteOrUncertain }
        return .belowLimitWithMeasuredEvidence
    }
}
