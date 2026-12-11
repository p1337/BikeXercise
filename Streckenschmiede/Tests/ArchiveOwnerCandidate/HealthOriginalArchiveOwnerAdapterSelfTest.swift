import Foundation

@main enum HealthOriginalArchiveOwnerAdapterSelfTest {
    static func main() throws {
        let fm = FileManager.default
        guard let fixture = ProcessInfo.processInfo.environment["BX_FIXTURE_ROOT"], !fixture.isEmpty else { fatalError("isolated fixture required") }
        let root = URL(fileURLWithPath: fixture).appendingPathComponent("Documents", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let index = root.appendingPathComponent("archive.json")
        let adapter = HealthOriginalArchiveOwnerAdapter(documents: root, archiveURL: index)
        let start = Date(timeIntervalSince1970: 1_800_000_000.123456), end = start.addingTimeInterval(60)
        let samples = [RideSample(latitude: 1, longitude: 2, altitude: 3, horizontalAccuracy: 4, verticalAccuracy: -1, speedMetersPerSecond: 5, courseDegrees: -1, timestamp: start)]
        let bytes = Data("synthetic-GPX".utf8)
        var count = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); count += 1 }
        func rejected(_ why: String, _ operation: () throws -> Void) {
            do { try operation(); fatalError("must reject: \(why)") } catch { count += 1 }
        }
        func row(_ id: UUID, name: String? = nil) -> RideArchiveEntry {
            .init(dayIdentifier: "synthetic", rideID: id, startedAt: start, updatedAt: end, distanceMeters: 42, totalSeconds: 60, ridingSeconds: 60, pausedSeconds: 0, maximumSpeedKmh: 20, ascentMeters: 0, descentMeters: 0, pointCount: 1, gpxFileName: name ?? "Fahrt-\(id.uuidString).gpx", finalizedAt: end)
        }
        func original(_ id: UUID) -> HealthRideOriginalSamples { .init(rideID: id, startedAt: start, finalizedAt: end, samples: samples) }
        func path(_ row: RideArchiveEntry) -> URL { root.appendingPathComponent(row.gpxFileName) }
        func identity(_ row: RideArchiveEntry) throws -> HealthOriginalRemovalIdentity { .init(rideID: row.rideID, gpxFileName: row.gpxFileName, fingerprint: try HealthOriginalGPXFingerprint.capture(path(row))) }
        func archive(_ row: RideArchiveEntry, data: Data = bytes) throws -> URL {
            try data.write(to: path(row), options: .atomic)
            try RideArchiveStore.upsert(row, storeURL: index)
            return path(row)
        }
        func finalize(_ row: RideArchiveEntry, clear: Bool = true, wrongBytes: Bool = false) throws -> URL {
            try adapter.complete(original: original(row.rideID), expectedGPX: bytes, persistSession: {},
                                 archive: { try archive(row, data: wrongBytes ? Data("wrong".utf8) : bytes) }, clearSession: { clear })
        }
        let a = row(UUID()), b = row(UUID())
        try adapter.requireWritable(rideID: a.rideID, finalizedOriginal: nil)
        check(try finalize(a) == path(a), "first finalization")
        check(try UnifiedRideStore.healthOriginalSamples(rideID: a.rideID) == .available(original(a.rideID)), "original persisted")
        rejected("active rewrite over immutable original") { try adapter.requireWritable(rideID: a.rideID, finalizedOriginal: nil) }
        try adapter.requireWritable(rideID: a.rideID, finalizedOriginal: original(a.rideID))
        rejected("wrong original owner") { try adapter.requireWritable(rideID: a.rideID, finalizedOriginal: original(b.rideID)) }
        rejected("session cannot be removed") { _ = try finalize(b, clear: false) }
        check(try UnifiedRideStore.healthOriginalSamples(rideID: b.rideID) == .available(original(b.rideID)), "sidecar survives failed clear")
        check(try finalize(b) == path(b), "retry idempotent")
        check(try RideArchiveStore.load(storeURL: index).count == 2, "one row per ride")
        let stale = row(a.rideID, name: b.gpxFileName)
        rejected("stale path not deletion authority") { _ = try adapter.delete(stale, ownership: .verified([])) }
        rejected("active history delete") { _ = try adapter.delete(a, ownership: .verified([a.rideID])) }
        rejected("unknown owner") { _ = try adapter.delete(a, ownership: .unknown) }
        check(try UnifiedRideStore.pendingHealthOriginalRemovals().isEmpty, "rejected deletions create no intent")
        let removed = try adapter.delete(a, ownership: .verified([]))
        check(!removed.originalCleanupPending && removed.remaining.map(\.rideID) == [b.rideID], "selected row and original removed")
        check(try UnifiedRideStore.healthOriginalSamples(rideID: a.rideID) == .removed, "durable tombstone")
        check(fm.fileExists(atPath: path(b).path) && !fm.fileExists(atPath: path(a).path), "other GPX untouched")
        rejected("tombstone blocks writer") { try adapter.requireWritable(rideID: a.rideID, finalizedOriginal: original(a.rideID)) }
        let c = row(UUID()); _ = try finalize(c)
        let ci = try identity(c), backup = root.appendingPathComponent(ci.backupFileName)
        try UnifiedRideStore.beginHealthOriginalRemoval(ci)
        try fm.moveItem(at: path(c), to: backup)
        rejected("existing backup remains") { _ = try adapter.delete(c, ownership: .verified([])) }
        check(try UnifiedRideStore.healthOriginalSamples(rideID: c.rideID) == .removalPending, "interrupted intent durable")
        check(fm.fileExists(atPath: backup.path), "backup preserved")
        let held = try adapter.recover(ownership: .verified([c.rideID]))
        check(held.remaining == 1 && held.restoredBackups == 0, "active owner protected during recovery")
        let restored = try adapter.recover(ownership: .verified([]))
        check(restored.remaining == 0 && restored.resolved == 1 && restored.restoredBackups == 1, "rollback restored backup")
        check(try UnifiedRideStore.healthOriginalSamples(rideID: c.rideID) == .available(original(c.rideID)), "rollback restored original")
        check(fm.fileExists(atPath: path(c).path) && !fm.fileExists(atPath: backup.path), "rollback file identity")
        let d = row(UUID()); _ = try finalize(d)
        let di = try identity(d)
        try UnifiedRideStore.beginHealthOriginalRemoval(di)
        _ = try RideArchiveStore.delete(d, storeURL: index, documentsURL: root)
        rejected("non-explicit active reset") { try adapter.verifyUnindexedReset(rideID: d.rideID, ownership: .verified([b.rideID])) }
        try adapter.verifyUnindexedReset(rideID: d.rideID, ownership: .verified([d.rideID]))
        check(try UnifiedRideStore.healthOriginalSamples(rideID: d.rideID) == .removed, "explicit reset resolves pending absent archive")
        try adapter.verifyUnindexedReset(rideID: d.rideID, ownership: .verified([d.rideID]))
        let e = row(UUID()); _ = try finalize(e)
        check(!(try adapter.delete(e, ownership: .verified([e.rideID]), explicitCurrentReset: true)).originalCleanupPending, "explicit current reset allowed")
        let f = row(UUID())
        rejected("wrong GPX bytes") { _ = try finalize(f, wrongBytes: true) }
        check(try UnifiedRideStore.healthOriginalSamples(rideID: f.rideID) == .missing, "wrong bytes never authorize sidecar")
        check(try finalize(f) == path(f), "corrected retry succeeds")
        let g = row(UUID()); _ = try finalize(g)
        try UnifiedRideStore.beginHealthOriginalRemoval(identity(g)); _ = try RideArchiveStore.delete(g, storeURL: index, documentsURL: root)
        let savedIndex = try Data(contentsOf: index)
        try Data("corrupt".utf8).write(to: index)
        rejected("corrupt index cannot authorize recovery") { _ = try adapter.recover(ownership: .verified([])) }
        check(try UnifiedRideStore.healthOriginalSamples(rideID: g.rideID) == .removalPending, "corrupt index leaves pending")
        try savedIndex.write(to: index, options: .atomic)
        let recovered = try adapter.recover(ownership: .verified([]))
        check(recovered.resolved == 1 && recovered.remaining == 0, "recovery after verified index restored")
        check(try UnifiedRideStore.healthOriginalSamples(rideID: g.rideID) == .removed, "durable cleanup after recovery")
        check(try UnifiedRideStore.healthOriginalSamples(rideID: b.rideID) == .available(original(b.rideID)), "unrelated original retained")
        // The current tracker classifies the underlying storage failure for
        // bounded foreground retry. The adapter must not erase that evidence.
        let h = row(UUID())
        let underlying = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        do {
            _ = try adapter.complete(original: original(h.rideID), expectedGPX: bytes, persistSession: {},
                archive: { try archive(h) }, clearSession: { throw underlying })
            fatalError("clear must fail")
        } catch let error as NSError {
            check(error.domain == underlying.domain && error.code == underlying.code, "typed clear failure propagated")
            check(ArchiveRetryStorageFailurePolicy.allowsAutomaticRetry(error), "current retry classifier accepts typed storage failure")
        }
        check(try UnifiedRideStore.healthOriginalSamples(rideID: h.rideID) == .available(original(h.rideID)), "original preserved on typed clear error")
        check(try Data(contentsOf: path(h)) == bytes, "GPX preserved on typed clear error")
        check(try finalize(h) == path(h), "retry after typed clear error succeeds")
        check(try RideArchiveStore.load(storeURL: index).filter { $0.rideID == h.rideID }.count == 1, "single archive row after retry")
        check(!ArchiveRetryStorageFailurePolicy.allowsAutomaticRetry(HealthOriginalFinalizationPolicy.Failure.sessionClearFailed), "unclassified false clear must not auto-retry")
        check(!ArchiveRetryStorageFailurePolicy.allowsAutomaticRetry(HealthOriginalFinalizationPolicy.Failure.conflictingOriginal), "conflicting original must not auto-retry")
        // A backup that existed before a durable intent is unexplained.
        let i = row(UUID()); _ = try finalize(i)
        let ii = try identity(i), unexplained = root.appendingPathComponent(ii.backupFileName)
        try Data("unrelated".utf8).write(to: unexplained)
        rejected("unexplained pre-intent backup") { _ = try adapter.delete(i, ownership: .verified([])) }
        check(try UnifiedRideStore.healthOriginalSamples(rideID: i.rideID) == .available(original(i.rideID)), "no pending intent created for unexplained backup")
        check(try Data(contentsOf: path(i)) == bytes, "original stays intact")
        try fm.removeItem(at: unexplained)
        try UnifiedRideStore.beginHealthOriginalRemoval(ii)
        try fm.moveItem(at: path(i), to: unexplained)
        try Data("wrong-content".utf8).write(to: unexplained)
        let heldWrong = try adapter.recover(ownership: .verified([]))
        check(heldWrong.remaining == 1 && heldWrong.restoredBackups == 0, "wrong backup remains pending")
        check(!fm.fileExists(atPath: path(i).path), "wrong backup not promoted")
        check(try Data(contentsOf: unexplained) == Data("wrong-content".utf8), "unknown bytes preserved")
        try bytes.write(to: unexplained)
        let restoredRight = try adapter.recover(ownership: .verified([]))
        check(restoredRight.remaining == 0 && restoredRight.restoredBackups == 1, "exact durable fingerprint recovers")
        // A second name for the same inode is not an authoritative independent GPX.
        let linked = row(UUID()), alias = root.appendingPathComponent("linked.gpx")
        var cleared = false
        rejected("hardlink cannot authorize finalization") {
            _ = try adapter.complete(original: original(linked.rideID), expectedGPX: bytes, persistSession: {},
                archive: {
                    let url = try archive(linked)
                    try fm.linkItem(at: url, to: alias)
                    return url
                }, clearSession: { cleared = true; return true })
        }
        check(!cleared, "linked GPX cannot clear session")
        check(try UnifiedRideStore.healthOriginalSamples(rideID: linked.rideID) == .missing, "no sidecar on linked GPX")
        check(try Data(contentsOf: path(linked)) == bytes && Data(contentsOf: alias) == bytes, "both link names preserved")
        try fm.removeItem(at: alias)
        check(try finalize(linked) == path(linked), "retry after link conflict resolved")
        // An off-main commit must never clear the live session. A matching
        // lease and a fresh owner/snapshot proof are required afterwards.
        let workerRide = row(UUID()), wrong = UUID()
        var gate = ArchiveCommitLeaseGate()
        check(gate.begin(owner: workerRide.rideID, ownership: .unknown, durableSnapshotVerified: true) == nil, "unknown owner rejects lease")
        check(gate.begin(owner: workerRide.rideID, ownership: .verified([wrong]), durableSnapshotVerified: true) == nil, "other owner rejects lease")
        check(gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: false) == nil, "unverified snapshot rejects lease")
        let workerLease = gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: true)!
        check(!gate.permitsOtherArchiveMutation, "in-flight lease excludes mutations")
        check(gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: true) == nil, "duplicate worker rejected")
        rejected("worker lease belongs to another ride") {
            _ = try adapter.commit(lease: workerLease, original: original(wrong), expectedGPX: bytes,
                verifyDurableSession: {}, archive: { fatalError("wrong lease reached archive") })
        }
        var archiveCalled = false
        rejected("worker snapshot verification failed") {
            _ = try adapter.commit(lease: workerLease, original: original(workerRide.rideID), expectedGPX: bytes,
                verifyDurableSession: { throw underlying }, archive: { archiveCalled = true; return try archive(workerRide) })
        }
        let stateAfterFailedProof = try UnifiedRideStore.healthOriginalSamples(rideID: workerRide.rideID)
        check(!archiveCalled && stateAfterFailedProof == .missing, "no archive write after failed proof")
        check(gate.finish(workerLease, receipt: nil, currentOwner: workerRide.rideID, ownership: .verified([workerRide.rideID]), sameDurableSnapshot: true) == .preserveSession, "failure preserves session")
        let retry = gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: true)!
        check(gate.finish(workerLease, receipt: nil, currentOwner: workerRide.rideID, ownership: .verified([workerRide.rideID]), sameDurableSnapshot: true) == .stale, "old completion cannot release new lease")
        check(!gate.permitsOtherArchiveMutation, "new lease still held")
        let receipt = try adapter.commit(lease: retry, original: original(workerRide.rideID), expectedGPX: bytes,
            verifyDurableSession: {}, archive: { try archive(workerRide) })
        check(receipt.commit.rideID == workerRide.rideID && receipt.commit.gpxURL == path(workerRide), "matching committed receipt")
        check(try UnifiedRideStore.healthOriginalSamples(rideID: workerRide.rideID) == .available(original(workerRide.rideID)), "original persisted before clear")
        check(gate.finish(retry, receipt: receipt, currentOwner: wrong, ownership: .verified([wrong]), sameDurableSnapshot: true) == .preserveSession, "late result cannot clear another ride")
        let staleSameOwner = gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: true)!
        check(gate.finish(staleSameOwner, receipt: receipt, currentOwner: workerRide.rideID, ownership: .verified([workerRide.rideID]), sameDurableSnapshot: true) == .preserveSession, "receipt from prior generation cannot authorize clear")
        let sameID = gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: true)!
        let sameReceipt = try adapter.commit(lease: sameID, original: original(workerRide.rideID), expectedGPX: bytes, verifyDurableSession: {}, archive: { try archive(workerRide) })
        check(gate.finish(sameID, receipt: sameReceipt, currentOwner: workerRide.rideID, ownership: .verified([workerRide.rideID]), sameDurableSnapshot: false) == .preserveSession, "same UUID not sufficient after snapshot mutation")
        let unknown = gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: true)!
        let unknownReceipt = try adapter.commit(lease: unknown, original: original(workerRide.rideID), expectedGPX: bytes, verifyDurableSession: {}, archive: { try archive(workerRide) })
        check(gate.finish(unknown, receipt: unknownReceipt, currentOwner: workerRide.rideID, ownership: .unknown, sameDurableSnapshot: true) == .preserveSession, "unknown ownership preserves session")
        let fresh = gate.begin(owner: workerRide.rideID, ownership: .verified([workerRide.rideID]), durableSnapshotVerified: true)!
        let replayed = try adapter.commit(lease: fresh, original: original(workerRide.rideID), expectedGPX: bytes,
            verifyDurableSession: {}, archive: { try archive(workerRide) })
        check(gate.finish(fresh, receipt: replayed, currentOwner: workerRide.rideID, ownership: .verified([workerRide.rideID]), sameDurableSnapshot: true) == .clearAuthorized, "only verified current receipt permits clear")
        let workerRows = try RideArchiveStore.load(storeURL: index).filter { $0.rideID == workerRide.rideID }
        check(gate.permitsOtherArchiveMutation && workerRows.count == 1, "idempotent commit and lease released")
        print("\(count)/\(count) archive owner adapter assertions passed (actual archive and SQLite, isolated fixture; iOS data protection not tested)")
    }
}
