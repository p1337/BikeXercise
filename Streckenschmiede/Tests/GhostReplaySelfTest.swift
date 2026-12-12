import Foundation

@main
struct GhostReplaySelfTest {
    static var assertions = 0
    static let metersPerDegree = 6_371_008.8 * Double.pi / 180

    static func expect(_ value: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        precondition(value(), message)
    }
    static func near(_ a: Double, _ b: Double, _ message: String, tolerance: Double = 0.02) {
        expect(abs(a - b) <= tolerance, message + " (\(a), \(b))")
    }
    static func rejected(_ message: String, _ work: () throws -> Void) {
        do { try work(); preconditionFailure(message) }
        catch { assertions += 1 }
    }
    static func coordinate(_ meters: Double, north: Double = 0) -> GhostCoordinate {
        .init(latitude: north / metersPerDegree, longitude: meters / metersPerDegree)
    }
    static func samples(seconds: Double, length: Double = 1200, reverse: Bool = false) -> [GhostTimedPoint] {
        (0...12).map { i in
            .init(coordinate: coordinate(length * (reverse ? 1 - Double(i) / 12 : Double(i) / 12)),
                  timestamp: 1000 + seconds * Double(i) / 12)
        }
    }
    static func reference(_ id: String, seconds: Double, basis: GhostTimeBasis = .active,
                          route: GhostRouteGeometry) throws -> GhostReference {
        try GhostReference.make(id: id, revision: id + "-revision", title: id,
            points: samples(seconds: seconds), basis: basis,
            exactPauses: basis == .active ? [] : nil, route: route)
    }
    static func observation(_ meters: Double, total: Double, active: Double? = nil,
                            paused: Bool = false, finish: Bool = false,
                            accuracy: Double = 3, north: Double = 0,
                            fix: Double? = nil) -> GhostLiveObservation {
        .init(coordinate: coordinate(meters, north: north), horizontalAccuracy: accuracy,
              fixTimestamp: fix ?? 10000 + total, now: 10000 + total,
              totalSeconds: total, activeSeconds: active ?? total,
              paused: paused, course: nil, finishRequested: finish)
    }

    static func testSelectionAndSigns() throws {
        let route = try GhostRouteGeometry(points: samples(seconds: 72).map(\.coordinate))
        near(route.length, 1200, "metric geometry uses the full route")
        let original = try reference("original", seconds: 72, route: route)
        let best = try reference("best", seconds: 60, route: route)
        let wrongBasis = try reference("elapsed-55", seconds: 55, basis: .elapsed, route: route)
        rejected("44-second shorter route must not win") {
            _ = try GhostReference.make(id: "short", revision: "s", title: "s",
                points: samples(seconds: 44, length: 800), basis: .active, exactPauses: [], route: route)
        }
        rejected("reverse direction must not win") {
            _ = try GhostReference.make(id: "reverse", revision: "r", title: "r",
                points: samples(seconds: 44, reverse: true), basis: .active, exactPauses: [], route: route)
        }
        let set = GhostReferenceSet(route: route, basis: .active, original: original,
            candidates: [original, wrongBasis, best])
        expect(set.entries.count == 2, "original and valid best are both present")
        expect(set.entries[0].reference.id == "original", "selected original is preserved")
        expect(set.entries[1].reference.id == "best", "only comparable time basis can win")
        var session = GhostLiveComparisonSession(references: set)
        _ = session.update(observation(0, total: 0))
        var frame = session.update(observation(120, total: 6))
        for time in stride(from: 12.0, through: 30.0, by: 6) {
            frame = session.update(observation(time * 20, total: time))
        }
        expect(frame.comparisons.count == 2, "both comparisons are visible")
        near(frame.comparisons[0].timeDifference, -6, "six seconds ahead of selected original")
        near(frame.comparisons[0].distanceDifference, 100, "same-time distance advantage is measured along the route")
        near(frame.comparisons[1].timeDifference, 0, "same pace as best")
        near(frame.comparisons[1].distanceDifference, 0, "same-time position as best")
        near(original.seconds(at: 600), 36, "same-progress time")
        near(original.meters(at: 36), 600, "same-time progress")
        let terminalPause = try GhostReference.makeMeasured(id: "end", revision: "end", title: "end", basis: .active,
            knots: [.init(seconds: 0, meters: 0), .init(seconds: 20, meters: 400),
                    .init(seconds: 40, meters: 800), .init(seconds: 60, meters: 1200), .init(seconds: 80, meters: 1200)],
            requiredDistance: 1200)
        near(terminalPause.duration, 60, "stationary samples after first goal arrival do not change best time")

        let ownBest = GhostReferenceSet(route: route, basis: .active, original: best, candidates: [original, best])
        expect(ownBest.entries.count == 1 && ownBest.entries[0].role == .combined,
               "identical original/best is one arrow")
        let tied = try reference("equal-other", seconds: 60, route: route)
        let tie = GhostReferenceSet(route: route, basis: .active, original: best, candidates: [best, tied])
        expect(tie.entries.count == 2 && tie.entries[1].reference.id == "equal-other",
               "equal-time different ride is selected deterministically")
        let noBest = GhostReferenceSet(route: route, basis: .active, original: original, candidates: [])
        expect(noBest.entries.count == 1 && noBest.entries[0].role == .original, "missing best keeps original alone")
        let noOriginal = GhostReferenceSet(route: route, basis: .active, original: nil, candidates: [best])
        expect(noOriginal.entries.count == 1 && noOriginal.entries[0].role == .best, "missing original is not substituted or relabeled")
        let none = GhostReferenceSet(route: route, basis: .active, original: nil, candidates: [])
        expect(none.entries.isEmpty, "no invented reference")
    }

    static func testPausesGapsAndClock() throws {
        let route = try GhostRouteGeometry(points: samples(seconds: 72).map(\.coordinate))
        var pausedPoints = samples(seconds: 72)
        for i in 7..<pausedPoints.count {
            pausedPoints[i] = .init(coordinate: pausedPoints[i].coordinate, timestamp: pausedPoints[i].timestamp + 60)
        }
        let pause = GhostPause(start: 1036, end: 1096)
        let active = try GhostReference.make(id: "paused", revision: "p", title: "p", points: pausedPoints,
            basis: .active, exactPauses: [pause], route: route)
        near(active.duration, 72, "only the exact stored pause is removed")
        rejected("a total duration does not prove a pause") {
            _ = try GhostReference.make(id: "p", revision: "p", title: "p", points: pausedPoints,
                basis: .active, exactPauses: nil, route: route)
        }
        rejected("unknown elapsed GPS gap does not become a slow straight segment") {
            _ = try GhostReference.make(id: "p", revision: "p", title: "p", points: pausedPoints,
                basis: .elapsed, exactPauses: nil, route: route)
        }
        rejected("overlapping pauses are not accepted") {
            _ = try GhostReference.make(id: "p", revision: "p", title: "p", points: pausedPoints,
                basis: .active, exactPauses: [pause, .init(start: 1090, end: 1100)], route: route)
        }
        let set = GhostReferenceSet(route: route, basis: .active, original: active, candidates: [active])
        var session = GhostLiveComparisonSession(references: set)
        _ = session.update(observation(0, total: 0))
        for t in stride(from: 6.0, through: 30.0, by: 6) { _ = session.update(observation(t * 20, total: t)) }
        let before = session.update(observation(600, total: 30))
        let pauseFrame = session.update(observation(600, total: 40, active: 30, paused: true))
        expect(pauseFrame.state == .paused, "explicit pause state")
        near(pauseFrame.comparisonSeconds!, before.comparisonSeconds!, "active comparison freezes during pause")
        near(pauseFrame.comparisons[0].distanceDifference, before.comparisons[0].distanceDifference, "active ghost position freezes")
        let resumed = session.update(observation(700, total: 45, active: 35))
        near(resumed.comparisonSeconds!, 35, "resume continues from the same clock")

        let elapsed = try reference("elapsed", seconds: 72, basis: .elapsed, route: route)
        var totalSession = GhostLiveComparisonSession(references: .init(route: route, basis: .elapsed,
            original: elapsed, candidates: [elapsed]))
        _ = totalSession.update(observation(0, total: 0))
        for t in stride(from: 6.0, through: 30.0, by: 6) { _ = totalSession.update(observation(t * 20, total: t)) }
        let totalPaused = totalSession.update(observation(600, total: 40, active: 30, paused: true))
        near(totalPaused.comparisonSeconds!, 40, "explicit elapsed basis includes the pause")
        near(totalPaused.comparisons[0].timeDifference, 4, "elapsed pause changes the comparison without inventing motion")

        var clock = GhostReplayClock()
        clock.start(at: 100)
        clock.update(at: 110, running: false)
        clock.update(at: 170, running: true)
        clock.update(at: 180, running: false)
        near(clock.total, 80, "monotonic total clock")
        near(clock.active, 20, "explicit pause/resume clock")
        clock.update(at: 179, running: true)
        expect(!clock.valid, "clock regression invalidates instead of rewinding")
        clock.start(at: 200)
        expect(clock.valid && clock.total == 0 && clock.active == 0, "actual restart resets both clocks")
    }

    static func testLiveQualityAndFinish() throws {
        let route = try GhostRouteGeometry(points: samples(seconds: 72).map(\.coordinate))
        let original = try reference("original", seconds: 72, route: route)
        let set = GhostReferenceSet(route: route, basis: .active, original: original, candidates: [original])
        var session = GhostLiveComparisonSession(references: set)
        expect(session.update(observation(400, total: 0)).state == .waitingStart, "joining halfway does not fabricate a start")
        _ = session.update(observation(0, total: 0))
        expect(session.update(observation(0, total: 1, accuracy: 80)).comparisons.isEmpty, "inaccurate GPS suspends display")
        expect(session.update(observation(0, total: 10, fix: 10000)).comparisons.isEmpty, "stale GPS suspends display")
        expect(session.update(observation(100, total: 10, north: 100)).comparisons.isEmpty, "off-route GPS does not become route progress")
        _ = session.update(observation(100, total: 10))
        expect(session.update(observation(110, total: 10, fix: 10010)).comparisons.isEmpty,
               "same timestamp with another position is rejected")

        for step in [1.0, 2.0, 5.0] {
            var replay = GhostLiveComparisonSession(references: set)
            _ = replay.update(observation(0, total: 0))
            var frame: GhostLiveFrame?
            for t in stride(from: step, through: 60.0, by: step) {
                frame = replay.update(observation(t * 20, total: t, paused: t == 60, finish: t == 60))
            }
            expect(frame?.state == .finished, "last motion frame commits even when the ride just stopped")
            near(frame!.comparisonSeconds!, 60, "finish time independent of tick interval")
            near(frame!.comparisons[0].timeDifference, -12, "correct final time advantage")
            let later = replay.update(observation(1200, total: 160))
            near(later.comparisonSeconds!, 60, "first observed finish is frozen")
            var restarted = GhostLiveComparisonSession(references: set)
            let fresh = restarted.update(observation(0, total: 0))
            near(fresh.comparisonSeconds!, 0, "fresh ride cannot inherit final progress")
        }
        let crossing = try GhostRouteGeometry(points: [coordinate(-100), coordinate(100),
            coordinate(0, north: -100), coordinate(0, north: 100)])
        expect(crossing.project(coordinate(0), from: 0, through: crossing.length,
            maximumCrossTrack: 10) == nil, "crossing with two plausible route legs is ambiguous")
        let dateline = try GhostRouteGeometry(points: [.init(latitude: 0, longitude: 179.999),
                                                     .init(latitude: 0, longitude: -179.999)])
        expect(dateline.length < 230 && abs(dateline.coordinate(at: dateline.length / 2).longitude) > 179.9,
               "dateline geometry does not take a path around the world")
        let parallel = try GhostRouteGeometry(points: samples(seconds: 72).map {
            .init(latitude: $0.coordinate.latitude + 20 / metersPerDegree, longitude: $0.coordinate.longitude)
        })
        expect(!route.isEquivalent(to: parallel), "parallel street cannot enter best-time ranking")
        expect(route.coversPlayback(start: coordinate(0), end: coordinate(1200), distance: 1200),
               "video covering the actual complete route may compare")
        expect(!route.coversPlayback(start: coordinate(400), end: coordinate(1200), distance: 800),
               "a video excerpt is not a full-route comparison")
        expect(!route.coversPlayback(start: coordinate(1200), end: coordinate(0), distance: 1200),
               "reverse video coverage is rejected")
        expect(!route.coversPlayback(start: coordinate(0), end: coordinate(1200), distance: .nan),
               "unknown video distance cannot prove full coverage")
    }

    static func testRealGPXAndTrainingEvidence() throws {
        let xml = """
        <gpx version="1.1" creator="test"><trk><trkseg>
        <trkpt lat="0" lon="0"><time>2026-01-01T10:00:00Z</time></trkpt>
        <trkpt lat="0" lon="0.001"><time>2026-01-01T10:00:10Z</time></trkpt>
        <trkpt lat="0" lon="0.002"><time>2026-01-01T10:00:20Z</time></trkpt>
        </trkseg></trk></gpx>
        """
        let document = try GPXCodec.parse(data: Data(xml.utf8))
        let route = try GhostGPXAdapter.geometry(document)
        let reference = try GhostGPXAdapter.reference(document: document, id: "actual-gpx", revision: "fixed-bytes",
            basis: .elapsed, exactPauses: nil, route: route)
        near(reference.duration, 20, "actual GPX timestamp parser feeds production adapter")
        near(reference.meters(at: 10), route.length / 2, "actual GPX timestamp determines progress")
        var missing = document
        missing.tracks[0].segments[0].points[1].timestamp = nil
        rejected("missing intermediate time is not silently discarded") {
            _ = try GhostGPXAdapter.reference(document: missing, id: "m", revision: "m", basis: .elapsed, exactPauses: nil, route: route)
        }
        var segmented = document
        segmented.tracks[0].segments = [.init(points: Array(document.primaryRoutePoints.prefix(2))),
                                       .init(points: [document.primaryRoutePoints.last!])]
        rejected("GPX segment gap is not connected for a ghost") { _ = try GhostGPXAdapter.geometry(segmented) }
        var reversedTime = document
        reversedTime.tracks[0].segments[0].points[1].timestamp = document.primaryRoutePoints[0].timestamp
        rejected("duplicate timestamps cannot create invented speed") {
            _ = try GhostGPXAdapter.reference(document: reversedTime, id: "r", revision: "r", basis: .elapsed, exactPauses: nil, route: route)
        }

        let provenance = GhostTrainingRoute(recordID: "selected-route", revision: "exact-bytes", length: 1200)
        var capture = GhostTrainingCapture(route: provenance)
        for i in 0...12 {
            capture.record(.init(route: provenance, activeSeconds: Double(i) * 5,
                meters: Double(i) * 100, valid: true, finished: i == 12))
        }
        let measured = try capture.reference(id: "training-1", title: "training", expectedRoute: provenance)
        near(measured.duration, 60, "actual measured indoor knots retain their pace")
        let persisted = try JSONDecoder().decode(GhostTrainingCapture.self, from: JSONEncoder().encode(capture))
        near(try persisted.reference(id: "training-1", title: "training", expectedRoute: provenance).duration,
             60, "stored provenance remains usable")
        rejected("replaced route bytes do not inherit an older training reference") {
            _ = try capture.reference(id: "training-1", title: "training",
                expectedRoute: .init(recordID: "selected-route", revision: "new-bytes", length: 1200))
        }
        var interrupted = GhostTrainingCapture(route: provenance)
        interrupted.record(.init(route: provenance, activeSeconds: 0, meters: 0, valid: true, finished: false))
        interrupted.record(nil)
        rejected("unproven live progress is not a valid complete indoor ghost") {
            _ = try interrupted.reference(id: "broken", title: "broken", expectedRoute: provenance)
        }
    }

    static func main() throws {
        try testSelectionAndSigns()
        try testPausesGapsAndClock()
        try testLiveQualityAndFinish()
        try testRealGPXAndTrainingEvidence()
        print("GhostReplaySelfTest: \(assertions) assertions passed")
    }
}
