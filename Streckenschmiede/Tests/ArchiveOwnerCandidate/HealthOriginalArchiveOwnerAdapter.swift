import Foundation

/// The tracker is the serialized owner of the file archive and session.
/// This adapter joins that archive to the private SQLite original-sample store.
/// It neither requests HealthKit permissions nor submits any HealthKit writes.
struct HealthOriginalArchiveOwnerAdapter {
    enum Failure: Error, Equatable {
        case unverifiedOwner, staleArchiveEntry, inconsistentOriginal, unresolvedRemoval
    }

    let documents: URL
    let archiveURL: URL?

    init(documents: URL, archiveURL: URL? = nil) {
        self.documents = documents
        self.archiveURL = archiveURL
    }

    private func verifiedFileNames() throws -> [UUID: String] {
        let rows = try RideArchiveStore.loadVerifiedForInventory(storeURL: archiveURL)
        // The verified reader rejects duplicate ride and file identities.
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.rideID, $0.gpxFileName) })
    }

    func requireWritable(rideID: UUID, finalizedOriginal: HealthRideOriginalSamples?) throws {
        guard finalizedOriginal.map({ $0.rideID == rideID }) ?? true else { throw Failure.inconsistentOriginal }
        try HealthOriginalArchiveWriteGate.requireWritable(
            UnifiedRideStore.healthOriginalSamples(rideID: rideID), finalizedOriginal: finalizedOriginal)
    }

    /// Execute on a serialized archive worker using an immutable snapshot.
    /// No session clear, no UI callbacks, and no HealthKit writes.
    func commit(lease: ArchiveCommitLeaseGate.Lease, original: HealthRideOriginalSamples, expectedGPX: Data,
                verifyDurableSession: () throws -> Void,
                archive: () throws -> URL) throws -> ArchiveCommitLeaseGate.Receipt {
        guard lease.owner == original.rideID else { throw Failure.unverifiedOwner }
        let committed = try HealthOriginalFinalizationPolicy.commit(
            original: original, documents: documents, expectedGPX: expectedGPX,
            verifyDurableSession: verifyDurableSession, archive: archive,
            readArchive: { try RideArchiveStore.loadVerifiedForInventory(storeURL: archiveURL) },
            saveOriginal: UnifiedRideStore.saveHealthOriginalSamples,
            readOriginal: UnifiedRideStore.healthOriginalSamples)
        guard let receipt = ArchiveCommitLeaseGate.Receipt(lease: lease, commit: committed) else { throw Failure.unverifiedOwner }
        return receipt
    }

    func complete(original: HealthRideOriginalSamples, expectedGPX: Data,
                  persistSession: () throws -> Void, archive: () throws -> URL,
                  clearSession: () throws -> Bool) throws -> URL {
        try HealthOriginalFinalizationPolicy.complete(
            original: original, documents: documents, expectedGPX: expectedGPX,
            persistSession: persistSession, archive: archive,
            readArchive: { try RideArchiveStore.loadVerifiedForInventory(storeURL: archiveURL) },
            saveOriginal: UnifiedRideStore.saveHealthOriginalSamples,
            readOriginal: UnifiedRideStore.healthOriginalSamples,
            clearSession: clearSession)
    }

    /// Only a confirmed history deletion, or an explicit reset of the exact
    /// currently owned session, may create a durable deletion intent.
    func delete(_ entry: RideArchiveEntry, ownership: RideSessionOwnershipEvidence,
                explicitCurrentReset: Bool = false) throws -> HealthOriginalArchiveLifecycle.DeletionResult<[RideArchiveEntry]> {
        guard case .verified(let protected) = ownership,
              explicitCurrentReset ? (protected == [entry.rideID] || protected.isEmpty) : !protected.contains(entry.rideID)
        else { throw Failure.unverifiedOwner }
        let rows = try RideArchiveStore.loadVerifiedForInventory(storeURL: archiveURL)
        guard entry.isValid, let current = rows.first(where: { $0.rideID == entry.rideID }),
              current.gpxFileName == entry.gpxFileName else { throw Failure.staleArchiveEntry }
        let proposed = HealthOriginalRemovalIdentity(rideID: current.rideID, gpxFileName: current.gpxFileName)
        guard proposed.isValid else { throw Failure.staleArchiveEntry }
        let file = documents.appendingPathComponent(proposed.gpxFileName, isDirectory: false)
        let backup = documents.appendingPathComponent(proposed.backupFileName, isDirectory: false)
        let identity: HealthOriginalRemovalIdentity
        // The pre-removal fingerprint is persisted in the same transaction
        // as the deletion intent. A retry can never replace that proof with
        // bytes observed after an interrupted transaction.
        switch try UnifiedRideStore.healthOriginalSamples(rideID: current.rideID) {
        case .removed: throw Failure.inconsistentOriginal
        case .removalPending:
            let matches = try UnifiedRideStore.pendingHealthOriginalRemovals().filter { $0.rideID == current.rideID }
            guard matches.count == 1, let pending = matches.first, pending.gpxFileName == proposed.gpxFileName,
                  pending.fingerprint?.isValid == true else { throw Failure.unresolvedRemoval }
            identity = pending
        case .missing, .available:
            guard HealthOriginalGPXFingerprint.absent.matches(backup) else { throw Failure.unresolvedRemoval }
            identity = .init(rideID: current.rideID, gpxFileName: current.gpxFileName,
                             fingerprint: try HealthOriginalGPXFingerprint.capture(file))
        }
        guard let fingerprint = identity.fingerprint, fingerprint.matches(file),
              HealthOriginalGPXFingerprint.absent.matches(backup) else { throw Failure.unresolvedRemoval }
        let evidenceProtected = explicitCurrentReset ? protected.subtracting([current.rideID]) : protected
        func evidence() throws -> HealthOriginalArchiveDeletionEvidence {
            identity.removalEvidence(verifiedArchiveFileNames: try verifiedFileNames(), documents: documents,
                              protectedSessionIDs: evidenceProtected, sessionStateVerified: true)
        }
        return try HealthOriginalArchiveLifecycle.delete(
            begin: { try UnifiedRideStore.beginHealthOriginalRemoval(identity) },
            deleteArchive: {
                guard fingerprint.matches(file), HealthOriginalGPXFingerprint.absent.matches(backup) else {
                    throw Failure.unresolvedRemoval
                }
                return try RideArchiveStore.delete(current, storeURL: archiveURL, documentsURL: documents)
            },
            verifyAfterSuccess: { _ in try evidence() }, verifyAfterFailure: { try evidence() },
            resolve: { try UnifiedRideStore.resolveHealthOriginalRemoval(identity, evidence: $0) })
    }

    /// An explicit reset after an interrupted indexed deletion must not
    /// recreate a tombstoned ride. Do not remove any unexplained backup.
    /// A legacy/unindexed active ride with no sidecar retains its normal reset path.
    func verifyUnindexedReset(rideID: UUID, ownership: RideSessionOwnershipEvidence) throws {
        guard case .verified(let protected) = ownership,
              protected == [rideID] || protected.isEmpty else { throw Failure.unverifiedOwner }
        switch try UnifiedRideStore.healthOriginalSamples(rideID: rideID) {
        case .missing: return
        case .available: throw Failure.inconsistentOriginal
        case .removed:
            guard !(try verifiedFileNames().keys.contains(rideID)) else { throw Failure.inconsistentOriginal }
        case .removalPending:
            let matches = try UnifiedRideStore.pendingHealthOriginalRemovals().filter { $0.rideID == rideID }
            guard matches.count == 1, let identity = matches.first else { throw Failure.unresolvedRemoval }
            guard case .confirmedAbsentFromValidArchive = identity.removalEvidence(
                verifiedArchiveFileNames: try verifiedFileNames(), documents: documents,
                protectedSessionIDs: protected.subtracting([rideID]), sessionStateVerified: true)
            else { throw Failure.unresolvedRemoval }
            try UnifiedRideStore.resolveHealthOriginalRemoval(identity, evidence: .confirmedAbsentFromValidArchive)
            guard try UnifiedRideStore.healthOriginalSamples(rideID: rideID) == .removed else { throw Failure.unresolvedRemoval }
        }
    }

    struct RecoveryReport {
        let resolved: Int
        let remaining: Int
        let restoredBackups: Int
    }

    /// Only called at a serialized lifecycle boundary, never on a GPS tick.
    /// Unknown ownership/unknown index never authorizes recovery. A quiescent
    /// read-only inventory is required before any actual reconciliation.
    func recover(ownership: RideSessionOwnershipEvidence) throws -> RecoveryReport {
        guard case .verified = ownership else { throw Failure.unverifiedOwner }
        let pending = try UnifiedRideStore.pendingHealthOriginalRemovalsReadOnly()
        guard !pending.isEmpty else { return .init(resolved: 0, remaining: 0, restoredBackups: 0) }
        let files = try verifiedFileNames()
        var resolved = 0, restored = 0
        for identity in pending {
            let current = try UnifiedRideStore.pendingHealthOriginalRemovals()
            let recovery = try HealthOriginalRemovalRecovery.reconcile(
                identity, verifiedPendingIdentities: current, verifiedArchiveFileNames: files,
                documents: documents, ownership: ownership)
            if recovery.restoredBackup { restored += 1 }
            if case .unknown = recovery.evidence { continue }
            try UnifiedRideStore.resolveHealthOriginalRemoval(identity, evidence: recovery.evidence)
            if try UnifiedRideStore.healthOriginalSamples(rideID: identity.rideID) != .removalPending { resolved += 1 }
        }
        return .init(resolved: resolved, remaining: pending.count - resolved, restoredBackups: restored)
    }
}
