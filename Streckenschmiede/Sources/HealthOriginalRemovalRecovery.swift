import Foundation

/// Preparatory recovery for a durable, user-authorized removal intent.
/// Serializing this with the archive/session owner is mandatory. Never
/// deletes an unexplained GPX or backup. No HealthKit action is performed.
enum HealthOriginalRemovalRecovery {
    struct Result {
        let evidence: HealthOriginalArchiveDeletionEvidence
        let restoredBackup: Bool
    }

    static func reconcile(_ identity: HealthOriginalRemovalIdentity,
                          verifiedPendingIdentities: [HealthOriginalRemovalIdentity],
                          verifiedArchiveFileNames: [UUID: String]?, documents: URL,
                          ownership: RideSessionOwnershipEvidence,
                          fileManager: FileManager = .default) throws -> Result {
        guard verifiedPendingIdentities.filter({ $0.rideID == identity.rideID }) == [identity],
              case .verified(let protected) = ownership,
              !protected.contains(identity.rideID), identity.isValid,
              let fingerprint = identity.fingerprint, fingerprint.isValid,
              let entries = verifiedArchiveFileNames,
              Set(entries.values).count == entries.count,
              !entries.contains(where: { $0.key != identity.rideID && $0.value == identity.gpxFileName }) else {
            return .init(evidence: .unknown, restoredBackup: false)
        }
        let evidence = identity.removalEvidence(verifiedArchiveFileNames: entries, documents: documents,
                                         protectedSessionIDs: protected, sessionStateVerified: true,
                                         fileManager: fileManager)
        guard case .unknown = evidence else { return .init(evidence: evidence, restoredBackup: false) }
        // If the original row survived a crash between rename and index
        // commit, the only non-destructive recovery is to roll back the move.
        // If the index row is absent, a surviving backup is *not* enough to
        // authorize erasure: preserve the pending intent and file.
        let root = documents.standardizedFileURL
        guard entries[identity.rideID] == identity.gpxFileName,
              let parent = try? fileManager.attributesOfItem(atPath: root.path),
              parent[.type] as? FileAttributeType == .typeDirectory else {
            return .init(evidence: .unknown, restoredBackup: false)
        }
        let original = root.appendingPathComponent(identity.gpxFileName, isDirectory: false)
        let backup = root.appendingPathComponent(identity.backupFileName, isDirectory: false)
        guard HealthOriginalRemovalIdentity.fileState(original, fileManager: fileManager) == .absent,
              HealthOriginalRemovalIdentity.fileState(backup, fileManager: fileManager) == .regular,
              fingerprint.kind == .present, fingerprint.matches(backup),
              HealthOriginalGPXFingerprint.absent.matches(original) else {
            return .init(evidence: .unknown, restoredBackup: false)
        }
        try fileManager.moveItem(at: backup, to: original)
        let verified = identity.removalEvidence(verifiedArchiveFileNames: entries, documents: root,
                                         protectedSessionIDs: protected, sessionStateVerified: true,
                                         fileManager: fileManager)
        return .init(evidence: verified, restoredBackup: true)
    }
}
