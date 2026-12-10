import Foundation

@main struct HealthSpeedPersistenceSelfTest {
    static func main() throws {
        var n = 0
        func check(_ actual: Bool, _ label: String) { precondition(actual, label); n += 1 }
        let base = Date(timeIntervalSince1970: 2_000_000_000)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("health-speed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionURL = root.appendingPathComponent("session.json")
        let archiveURL = root.appendingPathComponent("archive.json")
        func date(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
        func raw(_ engine: RideSessionEngine, _ seconds: Double, _ kmh: Double) {
            engine.captureRawHealthSpeed(speedMetersPerSecond: kmh/3.6, speedAccuracyMetersPerSecond: 0.01,
                                         horizontalAccuracyMeters: 5, softwareSimulated: false,
                                         timestamp: date(seconds), receivedAt: date(seconds))
        }
        func sample(_ seconds: Double, _ kmh: Double) -> RideSample {
            RideSample(latitude: 48, longitude: 9, altitude: 250, horizontalAccuracy: 5,
                       verticalAccuracy: 5, speedMetersPerSecond: kmh/3.6,
                       courseDegrees: 90, timestamp: date(seconds))
        }
        let engine = RideSessionEngine(storeURL: sessionURL, now: base)
        engine.start(now: base)
        raw(engine, 1, 25)
        check(engine.append(sample(1, 25), now: date(1)), "normal GPX sample")
        raw(engine, 2, 130)
        check(!engine.append(sample(2, 130), now: date(2)), "raw speed spike rejected by GPX filter")
        check(engine.samples.count == 1, "GPX unchanged")
        check(abs((engine.snapshot?.maximumSpeedKmh ?? 0) - 25) < 1e-8, "display max unchanged")
        check(engine.snapshot?.healthSpeedEvidence?.assessment == .atOrAboveLimit, "raw spike retained")
        let done = engine.finish(now: date(3))!
        let reopened = RideSessionEngine(storeURL: sessionURL, now: date(300))
        check(reopened.hasPendingArchive, "finished session persists")
        check(reopened.snapshot?.healthSpeedEvidence == done.healthSpeedEvidence, "evidence survives finalized restart")
        let entry = RideArchiveEntry(dayIdentifier: "2033-05-18", rideID: done.rideID,
                                     startedAt: done.startedAt, updatedAt: date(3), distanceMeters: 0,
                                     totalSeconds: 3, ridingSeconds: 3, pausedSeconds: 0,
                                     maximumSpeedKmh: done.maximumSpeedKmh, ascentMeters: 0, descentMeters: 0,
                                     pointCount: 1, gpxFileName: "Fahrt-health-test.gpx", finalizedAt: done.endedAt,
                                     healthSpeedEvidence: done.healthSpeedEvidence)
        _ = try RideArchiveStore.upsert(entry, storeURL: archiveURL)
        let entries = try RideArchiveStore.load(storeURL: archiveURL)
        check(entries == [entry], "evidence archive roundtrip")
        var legacyEntry = entry
        legacyEntry.healthSpeedEvidence = nil
        let oldData = try JSONEncoder().encode(legacyEntry)
        let oldEntry = try JSONDecoder().decode(RideArchiveEntry.self, from: oldData)
        check(oldEntry.healthSpeedEvidence == nil, "older archive remains unknown")
        reopened.clearPersistedSession()
        let ongoing = RideSessionEngine(storeURL: sessionURL, now: base)
        ongoing.start(now: base)
        raw(ongoing, 1, 25)
        _ = ongoing.append(sample(1, 25), now: date(1))
        ongoing.persistNow(now: date(1))
        let recovered = RideSessionEngine(storeURL: sessionURL, now: date(5))
        check(recovered.phase == .recoveryRequired, "interrupted ride recovery")
        check(recovered.snapshot?.healthSpeedEvidence?.hasCoverageGap == true, "coverage not assumed after recovery")
        recovered.resume(now: date(6))
        raw(recovered, 7, 25)
        check(recovered.snapshot?.healthSpeedEvidence?.assessment == .incompleteOrUncertain, "recovery gap cannot be erased")
        recovered.clearPersistedSession()
        let paused = RideSessionEngine(storeURL: sessionURL, now: base)
        paused.start(now: base)
        raw(paused, 1, 25)
        paused.pause(now: date(2))
        raw(paused, 3, 130)
        check(paused.snapshot?.healthSpeedEvidence?.rawObservationCount == 1, "paused raw fix ignored")
        paused.resume(now: date(100))
        raw(paused, 101, 25)
        let finished = paused.finish(now: date(102))!
        check(finished.healthSpeedEvidence?.assessment == .belowLimitWithMeasuredEvidence, "pause duration not recording gap")
        paused.clearPersistedSession()
        let oldEngine = RideSessionEngine(storeURL: sessionURL, now: base)
        var oldSnapshot = oldEngine.start(now: base)!
        oldSnapshot.healthSpeedEvidence = nil
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .millisecondsSince1970
        try enc.encode(oldSnapshot).write(to: sessionURL, options: .atomic)
        let oldRecovery = RideSessionEngine(storeURL: sessionURL, now: date(3))
        check(oldRecovery.snapshot?.healthSpeedEvidence == nil, "older session not retroactively verified")
        oldRecovery.resume(now: date(4)); raw(oldRecovery, 5, 25)
        check(oldRecovery.snapshot?.healthSpeedEvidence == nil, "missing old evidence stays unknown")
        print("\(n)/\(n) Health speed persistence assertions passed")
    }
}
