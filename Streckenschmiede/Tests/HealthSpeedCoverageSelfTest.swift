import Foundation

@main struct HealthSpeedCoverageSelfTest {
    static func main() throws {
        var n = 0
        func check(_ actual: Bool, _ label: String) { precondition(actual, label); n += 1 }
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        func observe(_ value: inout HealthRideSpeedCapture, at seconds: Double,
                     received: Double? = nil, startAt: Double = 0, speed: Double = 69.9,
                     accuracy: Double? = 0.05, boundary: Bool = false, simulated: Bool? = false) {
            value.observe(speedMetersPerSecond: speed/3.6, speedAccuracyMetersPerSecond: accuracy.map { $0/3.6 },
                          horizontalAccuracyMeters: 5, softwareSimulated: simulated,
                          timestamp: start.addingTimeInterval(seconds), intervalStart: start.addingTimeInterval(startAt),
                          receivedAt: start.addingTimeInterval(received ?? seconds), includeBoundaryFix: boundary)
        }
        var continuous = HealthRideSpeedCapture()
        observe(&continuous, at: 1)
        observe(&continuous, at: 11)
        continuous.closeRecordingInterval(at: start.addingTimeInterval(12))
        check(continuous.assessment == .belowLimitWithMeasuredEvidence,"short bounded gap")
        check(continuous.lastObservationAt == start.addingTimeInterval(11),"timestamp stored")
        var old = continuous
        observe(&old, at: -1, received: 12, speed: 130)
        check(old == continuous,"previous ride fix ignored")
        observe(&old, at: 11, speed: 130)
        check(old.assessment == .atOrAboveLimit,"duplicate timestamp high fix retained")
        var uncertain = HealthRideSpeedCapture()
        observe(&uncertain, at: 21)
        check(uncertain.hasCoverageGap,"late first fix")
        var mid = HealthRideSpeedCapture()
        observe(&mid, at: 1); observe(&mid, at: 22)
        check(mid.hasCoverageGap,"mid-interval gap")
        var tail = continuous
        tail.closeRecordingInterval(at: start.addingTimeInterval(32))
        check(tail.hasCoverageGap,"unobserved final segment")
        var empty = HealthRideSpeedCapture()
        empty.closeRecordingInterval(at: start)
        check(empty.hasCoverageGap,"no observations")
        var restarted = continuous
        restarted.beginRecordingInterval()
        observe(&restarted, at: 101, startAt: 100)
        restarted.closeRecordingInterval(at: start.addingTimeInterval(102))
        check(restarted.assessment == .belowLimitWithMeasuredEvidence,"intentional paused interval excluded")
        check(restarted.rawObservationCount == 3,"preserve previous observations")
        var boundary = continuous
        boundary.beginRecordingInterval()
        observe(&boundary, at: 99, received: 100, startAt: 100, speed: 130, boundary: true)
        check(boundary.hasAtOrAboveLimit && !boundary.hasCoverageGap,"fresh resume boundary spike retained")
        var fresh = continuous
        fresh.beginRecordingInterval()
        observe(&fresh, at: 99.95, received: 100, startAt: 100.01, boundary: true)
        check(!fresh.hasCoverageGap && fresh.rawObservationCount == 3,"fresh triggering fix retained")
        check(fresh.lastObservationAt == nil,"boundary does not claim recording-time coverage")
        var boundaryOnly = fresh
        boundaryOnly.closeRecordingInterval(at: start.addingTimeInterval(101))
        check(boundaryOnly.hasCoverageGap,"boundary alone is not recording coverage")
        observe(&fresh, at: 101, startAt: 100.01)
        fresh.closeRecordingInterval(at: start.addingTimeInterval(102))
        check(fresh.assessment == .belowLimitWithMeasuredEvidence,"normal resume completes coverage")
        var stale = continuous
        stale.beginRecordingInterval()
        observe(&stale, at: 96, received: 100, startAt: 100.01, boundary: true)
        check(stale.hasCoverageGap,"stale trigger still uncertain")
        var futureBoundary = continuous
        futureBoundary.beginRecordingInterval()
        observe(&futureBoundary, at: 99.99, received: 99.98, startAt: 100, boundary: true)
        check(futureBoundary.hasCoverageGap,"future boundary rejected as coverage")
        var delayedBoundary = continuous
        delayedBoundary.beginRecordingInterval()
        observe(&delayedBoundary, at: 99, received: 101, startAt: 100, boundary: true)
        check(delayedBoundary.hasCoverageGap,"late delivery cannot be resume trigger")
        var subsequentBoundary = continuous
        observe(&subsequentBoundary, at: -1, received: 0, boundary: true)
        check(subsequentBoundary.hasCoverageGap,"boundary cannot bypass existing interval evidence")
        var outOfOrder = continuous
        observe(&outOfOrder, at: 10, received: 12)
        check(outOfOrder.hasCoverageGap,"reordered fix uncertainty")
        check(outOfOrder.lastObservationAt == continuous.lastObservationAt,"no rewind")
        var future = continuous
        observe(&future, at: 13, received: 12)
        check(future.hasCoverageGap,"future timestamp")
        check(future.lastObservationAt == continuous.lastObservationAt,"future cannot advance")
        var delayed = HealthRideSpeedCapture()
        observe(&delayed, at: 1, received: 30, speed: 130)
        check(delayed.hasCoverageGap && delayed.hasAtOrAboveLimit,"stale high fix remains evidence")
        var simulated = continuous
        observe(&simulated, at: 12, simulated: true)
        check(simulated.assessment == .simulated,"simulated fix")
        var limit = HealthRideSpeedCapture()
        observe(&limit, at: 1, accuracy: 0.2)
        check(limit.assessment == .incompleteOrUncertain,"same display speed uncertain with wider interval")
        let data = try JSONEncoder().encode(continuous)
        let restored = try JSONDecoder().decode(HealthRideSpeedCapture.self, from: data)
        check(restored == continuous,"timed evidence persists")
        let legacy = try JSONEncoder().encode(HealthRideSpeedCapture())
        let oldRecord = try JSONDecoder().decode(HealthRideSpeedCapture.self, from: legacy)
        check(oldRecord.lastObservationAt == nil,"nil timestamp compatibility")
        print("\(n)/\(n) Health speed coverage assertions passed")
    }
}
