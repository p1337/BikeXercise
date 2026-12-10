import Foundation

/// Coordinates the existing file-based archive transaction with the new
/// protected SQLite original-sample store. Caller must serialize these operations
/// with finalization on the same ride owner. No HealthKit action is performed.
enum HealthOriginalArchiveLifecycle {
    struct DeletionResult<Archive> {
        let remaining: Archive
        let originalCleanupPending: Bool
    }

    /// If preparation fails, do not touch the existing archive. If archive
    /// deletion fails, resolve pending state only from fresh, verified evidence.
    /// A cleanup failure after successful archive deletion must not be reported
    /// as a failed archive transaction: keep the durable pending marker instead.
    static func delete<Archive>(
        begin: () throws -> Void,
        deleteArchive: () throws -> Archive,
        verifyAfterSuccess: (Archive) throws -> HealthOriginalArchiveDeletionEvidence,
        verifyAfterFailure: () throws -> HealthOriginalArchiveDeletionEvidence,
        resolve: (HealthOriginalArchiveDeletionEvidence) throws -> Void
    ) throws -> DeletionResult<Archive> {
        try begin()
        let remaining: Archive
        do { remaining = try deleteArchive() }
        catch {
            let archiveError = error
            if let evidence = try? verifyAfterFailure() { try? resolve(evidence) }
            throw archiveError
        }
        // A successful archive transaction alone is not proof that the
        // known original and deletion backup are both absent. Require the
        // same exact filesystem/identity evidence as interrupted recovery.
        do {
            guard case .confirmedAbsentFromValidArchive = try verifyAfterSuccess(remaining) else {
                return .init(remaining: remaining, originalCleanupPending: true)
            }
            try resolve(.confirmedAbsentFromValidArchive)
            return .init(remaining: remaining, originalCleanupPending: false)
        } catch {
            return .init(remaining: remaining, originalCleanupPending: true)
        }
    }

    /// nil means the archive is missing/unreadable/unverified, not an empty
    /// archive. For a known present entry, GPX presence must also be verified.
    /// An active or recovery-required ride must not be resolved automatically.
    static func recoveryEvidence(rideID: UUID,
                                 verifiedArchiveIDs: Set<UUID>?,
                                 verifiedGPXIDs: Set<UUID>,
                                 verifiedAbsentGPXAndBackupIDs: Set<UUID>,
                                 protectedSessionIDs: Set<UUID>,
                                 sessionStateVerified: Bool) -> HealthOriginalArchiveDeletionEvidence {
        guard sessionStateVerified, !protectedSessionIDs.contains(rideID),
              let archiveIDs = verifiedArchiveIDs else { return .unknown }
        if archiveIDs.contains(rideID) {
            return verifiedGPXIDs.contains(rideID) && !verifiedAbsentGPXAndBackupIDs.contains(rideID) ? .archiveAndGPXPresent : .unknown
        }
        // An archive can drop an old index entry without deleting its GPX.
        // Absence of the row alone is not proof of explicit deletion. The
        // caller needs a durable path identity and a verified absent original
        // and deletion backup; unknown or contradictory evidence stays pending.
        guard verifiedAbsentGPXAndBackupIDs.contains(rideID),
              !verifiedGPXIDs.contains(rideID) else { return .unknown }
        return .confirmedAbsentFromValidArchive
    }
}
