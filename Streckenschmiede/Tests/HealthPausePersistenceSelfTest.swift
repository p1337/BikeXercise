import Foundation
@main struct Test {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let active = dir.appendingPathComponent("active.json")
        let archive = dir.appendingPathComponent("archive.json")
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        func d(_ s: Double) -> Date { t.addingTimeInterval(s) }
        let engine = RideSessionEngine(storeURL: active, now: t)
        _ = engine.start(now: t)
        let sample = RideSample(latitude: 48, longitude: 9, altitude: 300, horizontalAccuracy: 5, verticalAccuracy: 5, speedMetersPerSecond: 4, courseDegrees: 0, timestamp: d(1))
        precondition(engine.append(sample, now: d(1)))
        engine.pause(now: d(5)); engine.resume(now: d(10)); engine.pause(now: d(20))
        let finished = engine.finish(now: d(30))!
        let exact = finished.healthPauseTimeline?.exactPauses(start: t, end: d(30))
        precondition(exact?.count == 2 && exact?.last?.endedByFinish == true)
        let recovered = RideSessionEngine(storeURL: active, now: d(60))
        precondition(recovered.snapshot?.healthPauseTimeline == finished.healthPauseTimeline)
        let entry = RideArchiveEntry(dayIdentifier:"2023-11-14", rideID:finished.rideID, startedAt:t, updatedAt:d(30), distanceMeters:0, totalSeconds:30, ridingSeconds:15, pausedSeconds:15, maximumSpeedKmh:14.4, ascentMeters:0, descentMeters:0, pointCount:1, gpxFileName:"Fahrt-test.gpx", finalizedAt:d(30), healthSpeedEvidence:finished.healthSpeedEvidence, healthPauseTimeline:finished.healthPauseTimeline)
        try RideArchiveStore.upsert(entry, storeURL: archive)
        let loaded = try RideArchiveStore.load(storeURL: archive)
        precondition(loaded.first?.healthPauseTimeline?.exactPauses(start:t,end:d(30)) == exact)
        let unfinished = dir.appendingPathComponent("interrupted.json")
        let before = RideSessionEngine(storeURL: unfinished, now: t)
        _ = before.start(now:t); before.pause(now:d(5))
        let after = RideSessionEngine(storeURL: unfinished, now:d(20))
        after.resume(now:d(21)); let incomplete = after.finish(now:d(30))!
        precondition(incomplete.healthPauseTimeline?.exactPauses(start:t,end:d(30)) == nil)
        var legacy = entry; legacy.healthPauseTimeline = nil
        let decoded = try JSONDecoder().decode(RideArchiveEntry.self, from:JSONEncoder().encode(legacy))
        precondition(decoded.healthPauseTimeline == nil)
        print("Health pause timeline session/archive integration checks passed")
    }
}
