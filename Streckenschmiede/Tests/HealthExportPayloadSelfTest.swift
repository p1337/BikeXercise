import Foundation
import SQLite3

/// Synthetic data only. Exercises production session/archive/SQLite/payload
/// code, not HealthKit and not a claim of real-device authorization.
@main enum HealthExportPayloadSelfTest {
    static func main() throws {
        var assertions = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); assertions += 1 }
        func fails(_ why: String, _ body: () throws -> Void) {
            do { try body() } catch { assertions += 1; return }
            fatalError(why)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("health-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let start = Date(timeIntervalSince1970: 1_800_000_000.123456)
        func date(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        let sessionURL = root.appendingPathComponent("session.json")
        let archiveURL = root.appendingPathComponent("archive.json")
        let dbURL = root.appendingPathComponent("originals.sqlite3")
        func withDB<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
            var raw: OpaquePointer?
            guard sqlite3_open_v2(dbURL.path, &raw, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
                  let db = raw else {
                if let raw { sqlite3_close(raw) }
                throw NSError(domain: "fixture", code: 1)
            }
            defer { sqlite3_close(db) }
            return try body(db)
        }
        let engine = RideSessionEngine(storeURL: sessionURL, now: start)
        let began = engine.start(now: start, outdoorCycling: true)!
        check(began.healthActivityOrigin?.permits(rideID: began.rideID, startedAt: start) == true,
              "explicit cycling origin belongs to the exact new UUID/start")
        let snapshotDecoder = JSONDecoder(); snapshotDecoder.dateDecodingStrategy = .millisecondsSince1970
        let persistedStart = try snapshotDecoder.decode(RideSessionSnapshot.self, from: Data(contentsOf: sessionURL))
        check(persistedStart.healthActivityOrigin?.permits(rideID: began.rideID, startedAt: persistedStart.startedAt) == true,
              "positive origin is already durable before recording is announced")

        func append(_ seconds: Double, index: Int, importedHeart: Bool = false) {
            engine.captureRawHealthSpeed(speedMetersPerSecond: 4, speedAccuracyMetersPerSecond: 0.1,
                horizontalAccuracyMeters: 5, softwareSimulated: false,
                timestamp: date(seconds), receivedAt: date(seconds))
            let sample = RideSample(latitude: 48 + Double(index) * 0.00006, longitude: 9,
                altitude: 300, horizontalAccuracy: 5, verticalAccuracy: 3,
                speedMetersPerSecond: 4, courseDegrees: 0, timestamp: date(seconds),
                heartRateBpm: importedHeart ? 131 : 123, cadenceRpm: 85, powerWatts: 150,
                speedAccuracyMetersPerSecond: 0.1, courseAccuracyDegrees: -1, isSimulatedBySoftware: false,
                heartRateIsDirectBluetooth: !importedHeart,
                heartRateMeasuredStart: importedHeart ? date(5.5) : date(0.5),
                heartRateMeasuredEnd: importedHeart ? date(5.5) : date(0.5),
                cadenceMeasuredAt: date(0.6), powerMeasuredAt: date(0.7))
            check(engine.append(sample, now: date(seconds)), "accepted original recording sample")
        }
        append(1, index: 0); append(2, index: 1)
        engine.pause(now: date(3)); engine.resume(now: date(5))
        append(6, index: 2, importedHeart: true); append(7, index: 3, importedHeart: true)
        let finished = engine.finish(now: date(8))!
        try engine.requireDurableFinishedSnapshot(now: date(8))
        check(finished.healthSpeedEvidence?.assessment == .belowLimitWithMeasuredEvidence, "complete raw evidence remains below limit")
        let durations = engine.durations(at: date(8))
        let original = HealthExportArchiveBridge.original(for: finished)!
        let bytes = try RideSampleGPXMapper.encode(samples: finished.samples)
        let destination = try RideArchiveGPXIdentity.resolve(rideID: finished.rideID, startedAt: finished.startedAt,
            finalizedAt: finished.endedAt, archive: [], documents: root, gpxData: bytes)
        let entry = RideArchiveEntry(dayIdentifier: "synthetic", rideID: finished.rideID,
            startedAt: finished.startedAt, updatedAt: date(8), distanceMeters: finished.distanceMeters,
            totalSeconds: Int(durations.totalSeconds), ridingSeconds: Int(durations.ridingSeconds),
            pausedSeconds: Int(durations.pausedSeconds), maximumSpeedKmh: finished.maximumSpeedKmh,
            ascentMeters: finished.ascentMeters, descentMeters: finished.descentMeters,
            pointCount: finished.samples.count, gpxFileName: destination.fileName, finalizedAt: finished.endedAt,
            healthSpeedEvidence: finished.healthSpeedEvidence, healthPauseTimeline: finished.healthPauseTimeline,
            healthActivityOrigin: finished.healthActivityOrigin)
        try HealthExportArchiveBridge.requireArchiveWritable(snapshot: finished, state: .missing)
        try bytes.write(to: destination.url, options: .atomic)
        _ = try RideArchiveStore.upsert(entry, storeURL: archiveURL)
        var archive = try RideArchiveStore.loadVerifiedForInventory(storeURL: archiveURL)
        check(archive[0].healthActivityOrigin?.permits(rideID: finished.rideID, startedAt: archive[0].startedAt) == true,
              "millisecond archive roundtrip retains exact origin identity")
        fails("sidecar storage failure must stop completion") {
            try HealthExportArchiveBridge.preserveBeforeSessionClear(snapshot: finished, state: .missing) { _ in
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
            }
        }
        check(engine.hasPendingArchive && FileManager.default.fileExists(atPath: sessionURL.path),
              "failed preservation retains the exact finished session")
        try withDB { db in
            try HealthExportArchiveBridge.preserveBeforeSessionClear(snapshot: finished, state: .missing) {
                try HealthOriginalSamplesChunkTable.save(db, record: $0)
            }
        }
        let stored = try withDB { try HealthOriginalSamplesChunkTable.read($0, rideID: finished.rideID) }
        check(stored == .available(original), "SQLite preserves original GPS and sensor times without redating")
        fails("finished-but-not-cleared session must not export") {
            _ = try HealthExportArchiveBridge.payload(rideID: finished.rideID, ownership: engine.ownershipEvidence(),
                archive: archive, originalState: stored, documents: root)
        }
        check(engine.clearFinalizedSession(matching: finished), "only preserved finalization clears session")
        let payload = try HealthExportArchiveBridge.payload(rideID: finished.rideID, ownership: engine.ownershipEvidence(),
            archive: archive, originalState: stored, documents: root)
        check(payload.route == finished.samples, "export keeps every accepted GPS point and timestamp")
        check(payload.activeSeconds == 6 && payload.pauses.count == 1,
              "actual pause interval produces exact active duration")
        let pulse = payload.quantities.filter { $0.kind == .heartRate }
        check(pulse.count == 1 && pulse.first?.value == 123 && pulse.first?.start == date(0.5),
              "same BLE measurement is exported once at its actual time; imported Health pulse is omitted")
        check(payload.quantities.filter { $0.kind == .cyclingCadence }.count == 1 &&
              payload.quantities.filter { $0.kind == .cyclingPower }.count == 1,
              "cadence/power snapshots deduplicate and stale captures are omitted")
        check(payload.quantities.filter { $0.kind == .distanceCycling }.count == 1 &&
              payload.quantities.first?.value == entry.distanceMeters, "only the recorded distance is exported")
        check(try Data(contentsOf: destination.url) == bytes, "eligibility never rewrites GPX")

        var legacy = archive[0]; legacy.healthActivityOrigin = nil
        fails("no retroactive cycling from old or automatic record") { _ = try HealthExportPayloadPolicy.make(entry: legacy, original: original) }
        let decodedLegacy = try JSONDecoder().decode(RideArchiveEntry.self, from: JSONEncoder().encode(legacy))
        check(decodedLegacy.healthActivityOrigin == nil, "missing old origin remains absent")
        var automotive = archive[0]; automotive.healthActivityOrigin?.exclude(.automotive)
        fails("known automotive interval stays excluded") { _ = try HealthExportPayloadPolicy.make(entry: automotive, original: original) }
        var simulated = archive[0]; simulated.healthActivityOrigin?.exclude(.softwareSimulation)
        fails("software simulation stays excluded") { _ = try HealthExportPayloadPolicy.make(entry: simulated, original: original) }
        var wrongID = archive[0]
        wrongID.healthActivityOrigin = .explicitCycling(rideID: UUID(), startedAt: wrongID.startedAt)
        fails("another ride cannot lend positive origin") { _ = try HealthExportPayloadPolicy.make(entry: wrongID, original: original) }
        var rawAtLimit = archive[0]
        rawAtLimit.healthSpeedEvidence?.record(speedMetersPerSecond: 70 / 3.6, speedAccuracyMetersPerSecond: 0,
            horizontalAccuracyMeters: 5, softwareSimulated: false)
        fails("raw 70 km/h reading excluded even if absent from filtered route") {
            _ = try HealthExportPayloadPolicy.make(entry: rawAtLimit, original: original)
        }
        var uncertainUpper = archive[0]
        uncertainUpper.healthSpeedEvidence?.record(speedMetersPerSecond: 69.9 / 3.6, speedAccuracyMetersPerSecond: 0.1,
            horizontalAccuracyMeters: 5, softwareSimulated: false)
        fails("speed error interval touching 70 is not under 70") { _ = try HealthExportPayloadPolicy.make(entry: uncertainUpper, original: original) }
        var gap = archive[0]; gap.healthSpeedEvidence?.markCoverageGap()
        fails("incomplete raw coverage blocks otherwise plausible route") { _ = try HealthExportPayloadPolicy.make(entry: gap, original: original) }
        fails("unknown session ownership never permits export") {
            _ = try HealthExportArchiveBridge.payload(rideID: finished.rideID, ownership: .unknown,
                archive: archive, originalState: stored, documents: root)
        }
        fails("missing original never reconstructs from GPX") {
            _ = try HealthExportArchiveBridge.payload(rideID: finished.rideID, ownership: .verified([]),
                archive: archive, originalState: .missing, documents: root)
        }
        try (bytes + Data("<!--changed-->".utf8)).write(to: destination.url, options: .atomic)
        fails("changed GPX invalidates the immutable export join") {
            _ = try HealthExportArchiveBridge.payload(rideID: finished.rideID, ownership: .verified([]),
                archive: archive, originalState: stored, documents: root)
        }
        try bytes.write(to: destination.url, options: .atomic)
        let identity = HealthOriginalRemovalIdentity(rideID: finished.rideID, gpxFileName: entry.gpxFileName,
            fingerprint: try HealthOriginalGPXFingerprint.capture(destination.url))
        try withDB { db in
            try HealthOriginalSamplesChunkTable.beginRemoval(db, identity: identity)
            let pending = try HealthOriginalSamplesChunkTable.read(db, rideID: finished.rideID)
            fails("pending removal blocks actual payload") {
                _ = try HealthExportArchiveBridge.payload(rideID: finished.rideID, ownership: .verified([]),
                    archive: archive, originalState: pending, documents: root)
            }
            fails("intermediate or finalized writer cannot resurrect pending deletion") {
                try HealthExportArchiveBridge.requireArchiveWritable(snapshot: finished, state: pending)
            }
        }
        archive = try RideArchiveStore.delete(archive[0], storeURL: archiveURL, documentsURL: root)
        check(archive.isEmpty, "explicit archive deletion removes the known row and GPX")
        let evidence = identity.removalEvidence(verifiedArchiveFileNames: [:], documents: root,
            protectedSessionIDs: [], sessionStateVerified: true)
        try withDB { db in
            try HealthOriginalSamplesChunkTable.resolveRemoval(db, identity: identity, evidence: evidence)
            let removed = try HealthOriginalSamplesChunkTable.read(db, rideID: finished.rideID)
            check(removed == .removed, "confirmed deletion removes private originals and retains tombstone")
            fails("old final snapshot cannot restore a removed original") {
                try HealthExportArchiveBridge.preserveBeforeSessionClear(snapshot: finished, state: removed) {
                    try HealthOriginalSamplesChunkTable.save(db, record: $0)
                }
            }
        }
        check(engine.start(now: date(20))?.healthActivityOrigin == nil,
              "ordinary automatic start never gains cycling origin")
        engine.finish(now: date(21)); check(engine.clearPersistedSession(), "clear empty synthetic automatic session")
        let testStart = engine.start(now: date(30), outdoorCycling: true, physicalDevice: false)!
        check(testStart.healthActivityOrigin?.permits(rideID: testStart.rideID, startedAt: testStart.startedAt) == false,
              "simulator/test recording excluded at first durable write")
        engine.finish(now: date(31)); check(engine.clearPersistedSession(), "clear empty synthetic test session")
        let beforeRecovery = engine.start(now: date(40), outdoorCycling: true)!
        let recovered = RideSessionEngine(storeURL: sessionURL, now: date(45))
        recovered.resume(now: date(46))
        check(recovered.snapshot?.healthActivityOrigin?.exclusions.contains(.unknownInterruption) == true,
              "recovery cannot renew positive full-session evidence")
        check(recovered.snapshot?.rideID == beforeRecovery.rideID, "recovery retains original identity")
        recovered.excludeHealthActivity(.automotive, now: date(47))
        recovered.excludeHealthActivity(.automotive, now: date(48))
        let persistedExcluded = try snapshotDecoder.decode(RideSessionSnapshot.self, from: Data(contentsOf: sessionURL))
        check(persistedExcluded.healthActivityOrigin?.exclusions == [.unknownInterruption, .automotive],
              "known exclusions persist and cannot be cleared by a repeated callback")
        var retry = HealthExportRetryPolicy()
        check((0..<9).map { _ in retry.nextDelay() } == [2, 5, 15, 60, 300, 300, 300, 300, 300],
              "foreground retries back off and remain bounded")
        retry.reset(); check(retry.nextDelay() == 2, "new explicit trigger resets bounded retry")
        print("\(assertions)/\(assertions) Health export origin, payload and real local persistence assertions passed")
    }
}
