import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("RideSessionEngine test failed: \(message)\n".utf8))
        exit(1)
    }
}

private func sample(
    latitude: Double,
    timestamp: Date,
    speed: Double = 4,
    heartRateBpm: Int? = nil,
    speedAccuracy: Double? = nil,
    courseAccuracy: Double? = nil,
    simulated: Bool? = nil
) -> RideSample {
    RideSample(
        latitude: latitude,
        longitude: 9,
        altitude: 250,
        horizontalAccuracy: 5,
        verticalAccuracy: 5,
        speedMetersPerSecond: speed,
        courseDegrees: 90,
        timestamp: timestamp,
        heartRateBpm: heartRateBpm,
        speedAccuracyMetersPerSecond: speedAccuracy,
        courseAccuracyDegrees: courseAccuracy,
        isSimulatedBySoftware: simulated
    )
}

@main
enum RideSessionEngineSelfTest {
    static func main() throws {
        let base = Date(timeIntervalSince1970: 2_000_000_000)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-session-test-\(UUID().uuidString)", isDirectory: true)
        let store = root.appendingPathComponent("active.json")
        defer { try? FileManager.default.removeItem(at: root) }

        let engine = RideSessionEngine(storeURL: store, now: base)
        engine.start(now: base)
        expect(engine.append(sample(latitude: 48, timestamp: base.addingTimeInterval(1), speedAccuracy: 0.8, courseAccuracy: -1, simulated: false), now: base.addingTimeInterval(1)), "first point")
        expect(engine.append(sample(latitude: 48.0001, timestamp: base.addingTimeInterval(4)), now: base.addingTimeInterval(4)), "second point")
        expect((engine.snapshot?.distanceMeters ?? 0) > 10, "distance calculation")
        expect(!engine.append(sample(latitude: 49, timestamp: base.addingTimeInterval(5)), now: base.addingTimeInterval(5)), "reject GPS jump")
        engine.pause(now: base.addingTimeInterval(10))
        engine.resume(now: base.addingTimeInterval(20))
        engine.finish(now: base.addingTimeInterval(30))
        let durations = engine.durations(at: base.addingTimeInterval(30))
        expect(durations.totalSeconds == 30, "total time")
        expect(durations.ridingSeconds == 20, "riding time")
        expect(durations.pausedSeconds == 10, "paused time")

        let completedID = engine.snapshot!.rideID
        let completionTime = base.addingTimeInterval(30)
        let late = base.addingTimeInterval(3600)
        let awaitingArchive = RideSessionEngine(storeURL: store, now: late)
        expect(awaitingArchive.hasPendingArchive, "finished session remains available after relaunch")
        expect(awaitingArchive.phase == .finished, "completed ride must not reopen")
        expect(awaitingArchive.snapshot?.endedAt == completionTime, "original completion timestamp retained")
        expect(awaitingArchive.durations(at: late) == durations, "no synthetic downtime after finish")
        expect(awaitingArchive.start(now: late)!.rideID == completedID, "new ride cannot replace pending archive")
        expect(awaitingArchive.samples.count == 2, "pending archive points retained")
        expect(awaitingArchive.samples.first?.speedAccuracyMetersPerSecond == 0.8, "original GPS speed accuracy retained")
        expect(awaitingArchive.samples.first?.courseAccuracyDegrees == -1, "negative accuracy sentinel retained")
        expect(awaitingArchive.samples.first?.isSimulatedBySoftware == false, "source simulation status retained")
        expect(awaitingArchive.samples.last?.speedAccuracyMetersPerSecond == nil, "legacy optional accuracy remains unknown")
        let sampleData = try JSONEncoder().encode(awaitingArchive.samples[0])
        var legacySample = try JSONSerialization.jsonObject(with: sampleData) as! [String: Any]
        for key in ["speedAccuracyMetersPerSecond", "courseAccuracyDegrees", "isSimulatedBySoftware"] {
            legacySample.removeValue(forKey: key)
        }
        let legacy = try JSONDecoder().decode(RideSample.self, from: JSONSerialization.data(withJSONObject: legacySample))
        expect(legacy.speedAccuracyMetersPerSecond == nil && legacy.courseAccuracyDegrees == nil && legacy.isSimulatedBySoftware == nil, "old sample schema compatible")
        var interruptedFinish = awaitingArchive.snapshot!
        interruptedFinish.phase = .finishing
        interruptedFinish.endedAt = nil
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(interruptedFinish).write(to: store, options: .atomic)
        let recoveredFinish = RideSessionEngine(storeURL: store, now: late)
        expect(recoveredFinish.hasPendingArchive, "crash during finishing remains pending")
        expect(recoveredFinish.snapshot?.endedAt == completionTime, "finishing intent fixes end time")
        expect(recoveredFinish.durations(at: late) == durations, "interrupted finish does not add duration")
        recoveredFinish.clearPersistedSession()
        expect(recoveredFinish.start(now: late)!.rideID != completedID, "new ride allowed after archive clears")
        expect(!engine.clearPersistedSession(), "stale engine cannot clear new owner")
        expect(recoveredFinish.clearPersistedSession(), "actual new owner cleared for next fixture")
        let interrupted = RideSessionEngine(storeURL: store, now: base)
        interrupted.start(now: base)
        expect(interrupted.append(sample(latitude: 48, timestamp: base.addingTimeInterval(1), heartRateBpm: 147), now: base.addingTimeInterval(1)), "recovery first point")
        expect(interrupted.append(sample(latitude: 48.0001, timestamp: base.addingTimeInterval(5)), now: base.addingTimeInterval(5)), "recovery second point")
        interrupted.persistNow(now: base.addingTimeInterval(5))

        let recovered = RideSessionEngine(storeURL: store, now: base.addingTimeInterval(20))
        expect(recovered.phase == .recoveryRequired, "recovery phase")
        expect(recovered.samples.count == 2, "recovered points")
        expect(recovered.samples.first?.heartRateBpm == 147, "recovered sensor telemetry")
        let recoveryDurations = recovered.durations(at: base.addingTimeInterval(20))
        expect(recoveryDurations.ridingSeconds == 5, "recovered riding time")
        expect(recoveryDurations.pausedSeconds == 15, "interruption counted as pause")
        recovered.resume(now: base.addingTimeInterval(25))
        recovered.finish(now: base.addingTimeInterval(35))
        expect(recovered.durations(at: base.addingTimeInterval(35)).ridingSeconds == 15, "continued riding time")
        expect(recovered.lastPersistenceError == nil, "atomic persistence")
        let clearStore = root.appendingPathComponent("clear-test.json")
        let clearEngine = RideSessionEngine(storeURL: clearStore, now: base)
        clearEngine.start(now: base)
        expect(clearEngine.append(sample(latitude: 48, timestamp: base.addingTimeInterval(1)), now: base.addingTimeInterval(1)), "clear test first point")
        clearEngine.finish(now: base.addingTimeInterval(30))
        let pendingBefore = clearEngine.snapshot
        try FileManager.default.removeItem(at: clearStore)
        try FileManager.default.createDirectory(at: clearStore, withIntermediateDirectories: false)
        let unrelated = clearStore.appendingPathComponent("unrelated.txt")
        try Data("keep".utf8).write(to: unrelated)
        expect(!clearEngine.clearPersistedSession(), "unexpected directory must not be cleared")
        expect(clearEngine.snapshot == pendingBefore && clearEngine.hasPendingArchive, "failed clear retains pending ride")
        expect(FileManager.default.fileExists(atPath: unrelated.path), "failed clear preserves unrelated file")
        expect(clearEngine.start(now: late)!.rideID == pendingBefore?.rideID, "failed clear blocks replacing pending archive")
        try FileManager.default.removeItem(at: clearStore)
        expect(clearEngine.clearPersistedSession() && clearEngine.snapshot == nil, "successful retry clears memory")
        // Use the real persisted snapshot decoder in addition to the pure
        // file-evidence fixture. No corruption is applied to user data.
        let ownerStore = root.appendingPathComponent("owner-test.json")
        let ownerEngine = RideSessionEngine(storeURL: ownerStore, now: base)
        let unrelatedID = UUID()
        expect(ownerEngine.ownershipEvidence() == .verified([]), "known empty session path")
        let owned = ownerEngine.start(now: base)!.rideID
        expect(ownerEngine.ownershipEvidence() == .verified([owned]), "actual persisted owner")
        expect(!ownerEngine.ownershipEvidence().allowsAutomaticReconciliation(for: owned), "protect current owner")
        expect(ownerEngine.ownershipEvidence().allowsAutomaticReconciliation(for: unrelatedID), "allow unrelated archive")
        let validOwnerData = try Data(contentsOf: ownerStore)
        try Data("{}".utf8).write(to: ownerStore, options: .atomic)
        expect(ownerEngine.ownershipEvidence() == .unknown, "damaged snapshot protects history")
        let failedLoad = RideSessionEngine(storeURL: ownerStore, now: base)
        expect(failedLoad.snapshot == nil && failedLoad.ownershipEvidence() == .unknown, "nil after failed load is not absence")
        try validOwnerData.write(to: ownerStore, options: .atomic)
        expect(ownerEngine.ownershipEvidence() == .verified([owned]), "restored ownership")
        var otherSnapshot = ownerEngine.snapshot!
        // A separate store creates a different UUID using the actual engine.
        let otherEngine = RideSessionEngine(storeURL: root.appendingPathComponent("different-owner.json"), now: base)
        otherSnapshot = otherEngine.start(now: base)!
        try encoder.encode(otherSnapshot).write(to: ownerStore, options: .atomic)
        expect(ownerEngine.ownershipEvidence() == .unknown, "durable memory mismatch")
        try validOwnerData.write(to: ownerStore, options: .atomic)
        expect(ownerEngine.clearPersistedSession(), "clear test fixture")
        expect(ownerEngine.ownershipEvidence() == .verified([]), "confirmed empty after clear")
        let durableStore = root.appendingPathComponent("durable-finish.json")
        let durable = RideSessionEngine(storeURL: durableStore, now: base)
        durable.start(now: base)
        expect(durable.append(sample(latitude: 48, timestamp: base.addingTimeInterval(1)), now: base.addingTimeInterval(1)), "durable sample")
        durable.finish(now: base.addingTimeInterval(30))
        try durable.requireDurableFinishedSnapshot(now: late)
        let durableBytes = try Data(contentsOf: durableStore)
        let otherStore = root.appendingPathComponent("other-finish.json")
        let other = RideSessionEngine(storeURL: otherStore, now: base)
        other.start(now: base)
        let foreign = try Data(contentsOf: otherStore)
        try foreign.write(to: durableStore, options: .atomic)
        var rejected = false
        do { try durable.requireDurableFinishedSnapshot(now: late) } catch { rejected = true }
        expect(rejected, "foreign owner blocks archive")
        expect(!durable.clearPersistedSession(), "foreign owner blocks clear")
        let stillForeign = try Data(contentsOf: durableStore)
        expect(stillForeign == foreign, "foreign snapshot preserved")
        expect(durable.hasPendingArchive, "finished snapshot retained")
        try durableBytes.write(to: durableStore, options: .atomic)
        try durable.requireDurableFinishedSnapshot(now: late)
        expect(durable.clearPersistedSession(), "valid owner can clear")
        let blockedStore = root.appendingPathComponent("blocked-start.json")
        let damaged = Data("{}".utf8)
        try damaged.write(to: blockedStore)
        let blocked = RideSessionEngine(storeURL: blockedStore, now: base)
        expect(blocked.start(now: base) == nil, "corrupt durable session blocks new start")
        expect(blocked.snapshot == nil && blocked.lastPersistenceError != nil, "no false active session")
        let unchangedDamage = try Data(contentsOf: blockedStore)
        expect(unchangedDamage == damaged, "corrupt file is retained byte-for-byte")
        try FileManager.default.removeItem(at: blockedStore)
        expect(blocked.start(now: base) != nil, "start after confirmed empty slot")
        let first = blocked.snapshot!.rideID
        expect(blocked.start(now: late) == nil && blocked.snapshot?.rideID == first, "repeated start cannot replace active session")
        try foreign.write(to: blockedStore, options: .atomic)
        blocked.finish(now: late)
        let unchangedForeign = try Data(contentsOf: blockedStore)
        expect(unchangedForeign == foreign, "finish cannot overwrite foreign owner")
        expect(blocked.lastPersistenceError != nil, "foreign persistence failure visible")
        // GPS/foreground retries share a ride-specific monotonic budget.
        // Explicit retry remains available and a pending archive warning must
        // survive a successful snapshot write until archive finalization.
        var archiveGate = RideArchiveRetryGate()
        let archiveOwner = UUID(), nextArchiveOwner = UUID()
        expect(archiveGate.begin(rideID: archiveOwner, automatic: false, uptime: 10), "explicit archive finish")
        expect(!archiveGate.begin(rideID: archiveOwner, automatic: true, uptime: 10), "no immediate automatic retry")
        var archiveAttempts = 0
        for index in 1...600 {
            if archiveGate.begin(rideID: archiveOwner, automatic: true, uptime: 10 + Double(index) / 10) {
                archiveAttempts += 1
            }
        }
        expect(archiveAttempts == 12, "bounded automatic archive retry")
        expect(!archiveGate.begin(rideID: archiveOwner, automatic: true, uptime: 70.1), "same owner gated")
        expect(archiveGate.begin(rideID: archiveOwner, automatic: false, uptime: 70.1), "explicit archive retry")
        expect(!archiveGate.begin(rideID: archiveOwner, automatic: true, uptime: 75), "explicit retry reserves cadence")
        expect(archiveGate.begin(rideID: nextArchiveOwner, automatic: true, uptime: 75), "new archive owner independent")
        expect(!archiveGate.begin(rideID: nextArchiveOwner, automatic: true, uptime: 75), "same new owner gated")
        expect(archiveGate.begin(rideID: nextArchiveOwner, automatic: true, uptime: 80), "new archive deadline")
        expect(!archiveGate.begin(rideID: nextArchiveOwner, automatic: true, uptime: 79), "regressive time rejected")
        expect(!archiveGate.begin(rideID: nextArchiveOwner, automatic: true, uptime: .nan), "invalid time rejected")
        expect(!archiveGate.begin(rideID: nextArchiveOwner, automatic: false, uptime: -1), "invalid forced time rejected")
        for pending in [false, true] {
            for failed in [false, true] {
                expect(RideArchiveRetryGate.needsWarning(archiveAwaitingSave: pending, persistenceFailed: failed) == (pending || failed), "warning reflects archive and persistence separately")
            }
        }

        // Actual large-session persistence with a valid owner, injected pre-write I/O
        // failure, a burst of accepted GPS fixes, a wall-clock change and recovery.
        let retryStore = root.appendingPathComponent("bounded-retry.json")
        var uptime = 100.0
        var failWrites = false
        var writeAttempts = 0
        let retry = RideSessionEngine(storeURL: retryStore, now: base,
                                      persistenceUptime: { uptime },
                                      writeSnapshot: { data, url in
            writeAttempts += 1
            if failWrites { throw NSError(domain: "SyntheticRideWriteFailure", code: 1) }
            try data.write(to: url, options: .atomic)
        })
        expect(retry.start(now: base) != nil, "retry fixture starts")
        for i in 1...6000 {
            let time = base.addingTimeInterval(Double(i))
            expect(retry.append(sample(latitude: 48 + Double(i) * 0.00005, timestamp: time), now: time),
                   "long fixture accepts point")
        }
        let seededAt = base.addingTimeInterval(6000)
        retry.persistNow(now: seededAt)
        let priorBytes = try Data(contentsOf: retryStore)
        let retryID = retry.snapshot!.rideID
        expect(retry.ownershipEvidence() == .verified([retryID]), "long fixture valid owner")
        expect(retry.lastPersistedAt == seededAt, "last successful checkpoint")
        writeAttempts = 0
        failWrites = true
        for second in 1...60 {
            uptime = 100 + Double(second)
            for fix in 1...5 {
                let index = (second - 1) * 5 + fix
                let time = seededAt.addingTimeInterval(Double(index) / 5)
                expect(retry.append(sample(latitude: 48.3 + Double(index) * 0.00004, timestamp: time), now: time),
                       "batch accepts measurement during write outage")
                retry.persistHealthSpeedEvidenceIfDue(now: time)
            }
        }
        expect(writeAttempts == 12, "one periodic write attempt per five seconds despite outage")
        expect(retry.samples.count == 6300, "accepted samples retained in memory")
        expect(retry.lastPersistenceError != nil, "write failure remains visible")
        expect(retry.lastPersistedAt == seededAt, "failed attempt is not a successful checkpoint")
        let bytesAfterFailure = try Data(contentsOf: retryStore)
        expect(bytesAfterFailure == priorBytes, "previous durable checkpoint unchanged")
        uptime = 161
        retry.persistHealthSpeedEvidenceIfDue(now: base.addingTimeInterval(-3600))
        expect(writeAttempts == 12, "wall clock rollback cannot change monotonic cadence")
        uptime = 165
        failWrites = false
        retry.persistHealthSpeedEvidenceIfDue(now: seededAt.addingTimeInterval(65))
        expect(writeAttempts == 13 && retry.lastPersistenceError == nil, "periodic recovery")
        expect(retry.lastPersistedAt == seededAt.addingTimeInterval(65), "recovery checkpoint confirmed")
        let recoveredBytes = try Data(contentsOf: retryStore)
        let retryDecoder = JSONDecoder()
        retryDecoder.dateDecodingStrategy = .millisecondsSince1970
        let recoveredSnapshot = try retryDecoder.decode(RideSessionSnapshot.self, from: recoveredBytes)
        expect(recoveredSnapshot.rideID == retryID && recoveredSnapshot.samples.count == 6300, "recovery persists all accepted points")
        uptime = 166
        failWrites = true
        retry.finish(now: seededAt.addingTimeInterval(66))
        expect(writeAttempts == 15, "forced finishing and finish bypass periodic interval")
        var completionRejected = false
        do { try retry.requireDurableFinishedSnapshot(now: seededAt.addingTimeInterval(66)) }
        catch { completionRejected = true }
        expect(completionRejected && retry.hasPendingArchive, "failed completion cannot release archive")
        let bytesAfterFinishFailure = try Data(contentsOf: retryStore)
        expect(bytesAfterFinishFailure == recoveredBytes, "forced failure retains prior durable data")
        failWrites = false
        try retry.requireDurableFinishedSnapshot(now: seededAt.addingTimeInterval(66))
        let retryRelaunch = RideSessionEngine(storeURL: retryStore, now: seededAt.addingTimeInterval(90))
        expect(retryRelaunch.phase == .finished && retryRelaunch.samples.count == 6300 &&
               retryRelaunch.snapshot?.rideID == retryID, "single completed ride survives relaunch")
        print("RideSessionEngine self-test passed")
    }
}
