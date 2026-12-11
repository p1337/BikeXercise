import Foundation

/// Preparatory private-storage coordinator. The ride owner must serialize
/// finalization, explicit reset, archive deletion and recovery. No HealthKit calls.
enum HealthOriginalFinalizationPolicy {
    enum Failure: Error, Equatable {
        case invalidOriginal, removalPreventsFinalization, conflictingOriginal
        case archiveIdentityUnverified, gpxIdentityUnverified
        case originalReadbackUnverified, sessionClearFailed
    }

    /// Receipt is issued only after archive/GPX and private SQLite readback.
    /// It does not authorize session deletion by itself; the caller must keep
    /// an exclusive archive lease and re-verify the same durable snapshot.
    struct CommitReceipt {
        let rideID: UUID
        let gpxURL: URL
        fileprivate init(rideID: UUID, gpxURL: URL) {
            self.rideID = rideID; self.gpxURL = gpxURL
        }
    }

    /// Run only for a finalized, nonempty snapshot. Retain the authoritative
    /// session on *every* failure. A private sidecar is never created before the
    /// finalized archive row and GPX are verifiably present. A retry may see an
    /// already committed sidecar; immutable sample comparison makes it idempotent.
    static func commit(
        original: HealthRideOriginalSamples,
        documents: URL,
        expectedGPX: Data,
        verifyDurableSession: () throws -> Void,
        archive: () throws -> URL,
        readArchive: () throws -> [RideArchiveEntry],
        saveOriginal: (HealthRideOriginalSamples) throws -> Void,
        readOriginal: (UUID) throws -> HealthOriginalSamplesState,
        fileManager: FileManager = .default
    ) throws -> CommitReceipt {
        guard original.isPreservable else { throw Failure.invalidOriginal }
        // The expected bytes come from the same authoritative finalized snapshot
        // and production GPX codec, never from the file being verified.
        guard !expectedGPX.isEmpty, expectedGPX.count <= 64 * 1024 * 1024 else {
            throw Failure.gpxIdentityUnverified
        }
        // A crash during an explicitly authorized deletion can leave the
        // snapshot in memory/on disk even though its archive was removed.
        // Never recreate its GPX or index from a pending/removed sidecar.
        switch try readOriginal(original.rideID) {
        case .missing: break
        case .available(let previous):
            guard try previous.equivalentAfterSnapshotRoundtrip(to: original) else {
                throw Failure.conflictingOriginal
            }
        case .removalPending, .removed:
            throw Failure.removalPreventsFinalization
        }
        // The worker verifies the already persisted immutable snapshot; it
        // does not mutate or clear the live session.
        try verifyDurableSession()
        let writtenURL = try archive()
        let rows = try readArchive()
        guard rows.allSatisfy(\.isValid),
              Set(rows.map(\.rideID)).count == rows.count,
              Set(rows.map(\.gpxFileName)).count == rows.count,
              let row = rows.first(where: { $0.rideID == original.rideID }),
              let end = row.finalizedAt, row.pointCount == original.samples.count,
              original.matchesArchiveIdentity(rideID: row.rideID, start: row.startedAt, end: end) else {
            throw Failure.archiveIdentityUnverified
        }
        let identity = HealthOriginalRemovalIdentity(rideID: row.rideID, gpxFileName: row.gpxFileName)
        let root = documents.standardizedFileURL
        guard identity.isValid,
              writtenURL.standardizedFileURL.path == root.appendingPathComponent(identity.gpxFileName, isDirectory: false).path,
              case .archiveAndGPXPresent = identity.evidence(
                verifiedArchiveFileNames: Dictionary(uniqueKeysWithValues: rows.map { ($0.rideID, $0.gpxFileName) }),
                documents: root, protectedSessionIDs: [], sessionStateVerified: true, fileManager: fileManager) else {
            // This is a presence/identity check, not authorization for deletion.
            throw Failure.gpxIdentityUnverified
        }
        guard GPXReadOnlyInventory.matchesRegularFile(writtenURL, expected: expectedGPX) else {
            throw Failure.gpxIdentityUnverified
        }
        try saveOriginal(original)
        guard case .available(let saved) = try readOriginal(original.rideID),
              try saved.equivalentAfterSnapshotRoundtrip(to: original) else {
            throw Failure.originalReadbackUnverified
        }
        // A successful SQLite commit is not authority to discard the snapshot
        // if the GPX changed during that commit. Leave it for recovery.
        guard GPXReadOnlyInventory.matchesRegularFile(writtenURL, expected: expectedGPX) else {
            throw Failure.gpxIdentityUnverified
        }
        return CommitReceipt(rideID: original.rideID, gpxURL: writtenURL)
    }

    /// Compatibility path for the existing serialized synchronous harness.
    static func complete(
        original: HealthRideOriginalSamples,
        documents: URL,
        expectedGPX: Data,
        persistSession: () throws -> Void,
        archive: () throws -> URL,
        readArchive: () throws -> [RideArchiveEntry],
        saveOriginal: (HealthRideOriginalSamples) throws -> Void,
        readOriginal: (UUID) throws -> HealthOriginalSamplesState,
        clearSession: () throws -> Bool,
        fileManager: FileManager = .default
    ) throws -> URL {
        let receipt = try commit(original: original, documents: documents, expectedGPX: expectedGPX,
            verifyDurableSession: persistSession, archive: archive, readArchive: readArchive,
            saveOriginal: saveOriginal, readOriginal: readOriginal, fileManager: fileManager)
        guard try clearSession() else { throw Failure.sessionClearFailed }
        return receipt.gpxURL
    }
}
