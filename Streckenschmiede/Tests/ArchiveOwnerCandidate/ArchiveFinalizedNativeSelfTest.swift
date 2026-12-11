import Foundation

// Integration fixture: real session engine, real production GPX mapper and
// codec, real archive, no HealthKit, no real ride, no production storage.
@main enum ArchiveFinalizedNativeSelfTest {
    static func main() throws {
        var count = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) rethrows {
            guard try condition() else { fatalError(label) }
            count += 1
        }
        func reject(_ label: String, _ operation: () throws -> Void) {
            do { try operation(); fatalError(label) } catch { count += 1 }
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let docs = root.appendingPathComponent("Documents", isDirectory: true)
        try fm.createDirectory(at: docs, withIntermediateDirectories: false)
        let session = root.appendingPathComponent("active.json")
        let index = root.appendingPathComponent("history.json")
        let start = Date(timeIntervalSince1970: 1_767_000_000)
        let engine = RideSessionEngine(storeURL: session, now: start)
        guard let first = engine.start(now: start) else { fatalError("start") }
        let p1 = RideSample(latitude: 48.8, longitude: 9.2, altitude: 205,
            horizontalAccuracy: 5, verticalAccuracy: -1, speedMetersPerSecond: 4,
            courseDegrees: -1, timestamp: start.addingTimeInterval(1), heartRateBpm: 120,
            cadenceRpm: 80, powerWatts: 150, temperatureCelsius: 9)
        let p2 = RideSample(latitude: 48.8001, longitude: 9.2, altitude: 207,
            horizontalAccuracy: 5, verticalAccuracy: 4, speedMetersPerSecond: 0,
            courseDegrees: -1, timestamp: start.addingTimeInterval(11), cadenceRpm: 0, powerWatts: 0)
        check(engine.append(p1, now: p1.timestamp), "first accepted sample")
        check(engine.append(p2, now: p2.timestamp), "second accepted sample")
        engine.pause(now: start.addingTimeInterval(15))
        engine.resume(now: start.addingTimeInterval(20))
        let end = start.addingTimeInterval(30)
        guard let finished = engine.finish(now: end) else { fatalError("finish") }
        check(finished.rideID == first.rideID && finished.phase == .finished, "same completed ride")
        try engine.requireDurableFinishedSnapshot(now: end)
        let frozen = try ArchiveFinalizedSnapshotInput(snapshot: finished, storeURL: session)
        check(frozen.matchesCurrent(engine.snapshot), "actual durable session proof")
        let saved = try Data(contentsOf: session)
        let plan = try ArchiveFinalizedGPXPlan(input: frozen, now: end,
            newDayIdentifier: "2025-12-29", encode: RideSampleGPXMapper.encode(samples:))
        let originalBytes = try RideSampleGPXMapper.encode(samples: engine.samples)
        check(plan.gpxData == originalBytes, "exact production GPX encoding")
        let parsed = try GPXCodec.parse(data: plan.gpxData).primaryRoutePoints
        check(parsed.count == 2, "both route points")
        check(parsed[0].timestamp == p1.timestamp && parsed[1].timestamp == p2.timestamp, "original timestamps")
        check(parsed[0].elevationMeters == nil && parsed[1].elevationMeters == 207, "unavailable altitude not invented")
        check(parsed[0].extensions.heartRateBpm == 120 && parsed[1].extensions.heartRateBpm == nil, "missing heart rate not invented")
        check(parsed[0].extensions.powerWatts == 150 && parsed[1].extensions.powerWatts == 0, "power including measured zero")
        check(parsed[0].extensions.cadenceRpm == 80 && parsed[1].extensions.cadenceRpm == 0, "cadence including measured zero")
        check(parsed[0].extensions.temperatureCelsius == 9 && parsed[1].extensions.temperatureCelsius == nil, "temperature provenance")
        check(parsed[0].extensions.speedMetersPerSecond == 4 && parsed[1].extensions.speedMetersPerSecond == 0, "speed including measured zero")
        let durations = engine.durations(at: end)
        check(plan.totalSeconds == Int(durations.totalSeconds), "total duration parity")
        check(plan.ridingSeconds == Int(durations.ridingSeconds), "riding duration parity")
        check(plan.pausedSeconds == Int(durations.pausedSeconds), "pause duration parity")
        // A path alias must block a pending write and preserve the session.
        let alias = root.appendingPathComponent("linked-session.json")
        try fm.linkItem(at: session, to: alias)
        reject("hardlinked snapshot") { _ = try plan.write(documents: docs, archiveURL: index) }
        check(!fm.fileExists(atPath: index.path), "no index on ownership conflict")
        try check(fm.contentsOfDirectory(atPath: docs.path).isEmpty, "no GPX on ownership conflict")
        try check(Data(contentsOf: alias) == saved, "alias unchanged")
        try fm.removeItem(at: alias)
        let file = try plan.write(documents: docs, archiveURL: index)
        try check(Data(contentsOf: file) == originalBytes, "archive bytes equal production bytes")
        let rows = try RideArchiveStore.loadVerifiedForInventory(storeURL: index)
        check(rows.count == 1 && rows[0].rideID == finished.rideID, "exact archive identity")
        check(rows[0].distanceMeters == finished.distanceMeters && rows[0].finalizedAt == end, "actual final metrics")
        try check(Data(contentsOf: session) == saved, "worker never clears session")
        try check(plan.write(documents: docs, archiveURL: index) == file, "idempotent repeat")
        let repeated = try RideArchiveStore.loadVerifiedForInventory(storeURL: index)
        check(repeated.count == 1, "no duplicate rows")
        // A new generation with the same UUID must not release the older one.
        var changed = finished; changed.distanceMeters += 1
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(changed).write(to: session, options: .atomic)
        check(!frozen.matchesCurrent(engine.snapshot), "changed durable snapshot is not the previous receipt")
        let conflictingBytes = try Data(contentsOf: session)
        check(!engine.clearFinalizedSession(matching: finished), "same UUID with changed durable contents must not clear")
        try check(Data(contentsOf: session) == conflictingBytes, "failed clear must neither rewrite nor remove the durable data")
        check(engine.snapshot == finished, "failed clear retains in-memory original")
        reject("stale worker write") { _ = try plan.write(documents: docs, archiveURL: index) }
        try check(Data(contentsOf: file) == originalBytes, "archived GPX unchanged")
        try saved.write(to: session, options: .atomic)
        check(frozen.matchesCurrent(engine.snapshot), "verified restoration")
        check(engine.clearFinalizedSession(matching: finished), "exact serialized finalized session clear")
        check(!fm.fileExists(atPath: session.path), "session removed only after verified archival")
        guard let next = engine.start(now: end.addingTimeInterval(60)) else { fatalError("next ride") }
        check(next.rideID != finished.rideID, "next ride is independent")
        // Empty-session rollover must also reject a same-UUID durable conflict.
        let emptyURL = root.appendingPathComponent("empty.json")
        let emptyEngine = RideSessionEngine(storeURL: emptyURL, now: start)
        guard emptyEngine.start(now: start) != nil,
              let empty = emptyEngine.finish(now: end) else { fatalError("empty fixture") }
        let emptyBytes = try Data(contentsOf: emptyURL)
        var nonempty = empty
        nonempty.samples = [p1]
        try encoder.encode(nonempty).write(to: emptyURL, options: .atomic)
        let nonemptyBytes = try Data(contentsOf: emptyURL)
        check(emptyEngine.start(now: end.addingTimeInterval(60)) == nil, "empty rollover rejects durable original samples")
        try check(Data(contentsOf: emptyURL) == nonemptyBytes, "empty rollover preserves samples")
        check(emptyEngine.snapshot == empty, "empty rollover retains previous state")
        try emptyBytes.write(to: emptyURL, options: .atomic)
        check(emptyEngine.start(now: end.addingTimeInterval(60))?.rideID != empty.rideID &&
              emptyEngine.snapshot?.phase == .recording, "verified empty rollover remains possible")
        print("\(count)/\(count) native finalized session/GPX assertions passed (synthetic data, no iOS device or HealthKit)")
    }
}
