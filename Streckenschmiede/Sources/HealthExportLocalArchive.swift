import Foundation

/// Production storage boundary. No HealthKit writes, no GPX reconstruction and
/// no automatic deletion based on a missing row alone.
enum HealthExportLocalArchive {
    static func documents() throws -> URL {
        guard let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw HealthExportArchiveBridge.Failure.missingArchive
        }
        return url
    }

    static func payload(rideID: UUID, ownership: RideSessionOwnershipEvidence) throws -> HealthExportPayload {
        try HealthExportArchiveBridge.payload(rideID: rideID, ownership: ownership,
            archive: RideArchiveStore.loadVerifiedForInventory(),
            originalState: UnifiedRideStore.healthOriginalSamples(rideID: rideID), documents: documents())
    }

    static func requireArchiveWritable(_ snapshot: RideSessionSnapshot) throws {
        try HealthExportArchiveBridge.requireArchiveWritable(snapshot: snapshot,
            state: UnifiedRideStore.healthOriginalSamples(rideID: snapshot.rideID))
    }

    static func preserveBeforeSessionClear(_ snapshot: RideSessionSnapshot) throws {
        try HealthExportArchiveBridge.preserveBeforeSessionClear(snapshot: snapshot,
            state: UnifiedRideStore.healthOriginalSamples(rideID: snapshot.rideID),
            save: UnifiedRideStore.saveHealthOriginalSamples)
    }

    /// Explicit reset may protect this same ride until the caller clears its
    /// own session. The marker then remains pending for verified recovery.
    static func delete(_ entry: RideArchiveEntry,
                       ownership: RideSessionOwnershipEvidence) throws -> [RideArchiveEntry] {
        let documents = try documents()
        let file = documents.appendingPathComponent(entry.gpxFileName, isDirectory: false)
        let identity = HealthOriginalRemovalIdentity(rideID: entry.rideID, gpxFileName: entry.gpxFileName,
                                                     fingerprint: try HealthOriginalGPXFingerprint.capture(file))
        let result = try HealthOriginalArchiveLifecycle.delete(
            begin: { try UnifiedRideStore.beginHealthOriginalRemoval(identity) },
            deleteArchive: { try RideArchiveStore.delete(entry) },
            verifyAfterSuccess: { _ in try evidence(identity, documents: documents, ownership: ownership) },
            verifyAfterFailure: { try evidence(identity, documents: documents, ownership: ownership) },
            resolve: { try UnifiedRideStore.resolveHealthOriginalRemoval(identity, evidence: $0) })
        return result.remaining
    }

    static func recoverPending(ownership: RideSessionOwnershipEvidence) throws {
        guard case .verified = ownership else { return }
        let pending = try UnifiedRideStore.pendingHealthOriginalRemovalsReadOnly()
        guard !pending.isEmpty else { return }
        // A missing archive is not an empty archive. Keep all pending intents.
        let archive = try RideArchiveStore.loadVerifiedForInventory()
        let names = Dictionary(uniqueKeysWithValues: archive.map { ($0.rideID, $0.gpxFileName) })
        let documents = try documents()
        for identity in pending where ownership.allowsAutomaticReconciliation(for: identity.rideID) {
            let result = try HealthOriginalRemovalRecovery.reconcile(identity,
                verifiedPendingIdentities: pending, verifiedArchiveFileNames: names,
                documents: documents, ownership: ownership)
            if case .unknown = result.evidence { continue }
            try UnifiedRideStore.resolveHealthOriginalRemoval(identity, evidence: result.evidence)
        }
    }

    private static func evidence(_ identity: HealthOriginalRemovalIdentity, documents: URL,
                                 ownership: RideSessionOwnershipEvidence) throws -> HealthOriginalArchiveDeletionEvidence {
        guard case .verified(let protected) = ownership else { return .unknown }
        let archive = try RideArchiveStore.loadVerifiedForInventory()
        return identity.removalEvidence(
            verifiedArchiveFileNames: Dictionary(uniqueKeysWithValues: archive.map { ($0.rideID, $0.gpxFileName) }),
            documents: documents, protectedSessionIDs: protected, sessionStateVerified: true)
    }
}
