import Foundation

/// Preparatory explicit-reset guard. The caller must reload the authoritative
/// archive and serialize reset with session finalization and other deletions.
/// Legacy/unindexed names are never guessed from a stale UI export URL.
enum RideResetUnindexedFilePolicy {
    enum Failure: Error, Equatable {
        case archiveNotAuthoritative, sessionNotAuthoritative, fileIdentityUnverified
        case backupUnresolved, contentMismatch
    }

    /// Only call after user explicitly confirmed deleting the current ride.
    /// A known archive row must go through its existing archive transaction.
    /// With no row, remove only the exact current-session generated name whose
    /// bytes are demonstrably the current snapshot's GPX; otherwise abort.
    @discardableResult
    static func removeIfVerified(rideID: UUID, snapshotRideID: UUID?, startedAt: Date?,
                                 ownership: RideSessionOwnershipEvidence,
                                 archive: [RideArchiveEntry], documents: URL,
                                 uiExportURL: URL?, expectedGPXData: Data?,
                                 fileManager: FileManager = .default) throws -> Bool {
        guard archive.allSatisfy(\.isValid), Set(archive.map(\.rideID)).count == archive.count,
              Set(archive.map(\.gpxFileName)).count == archive.count,
              !archive.contains(where: { $0.rideID == rideID }) else { throw Failure.archiveNotAuthoritative }
        guard case .verified(let owners) = ownership else { throw Failure.sessionNotAuthoritative }
        // No snapshot means no unindexed path authority; an old UI URL may
        // refer to another ride. Never remove such a file.
        guard let snapshotRideID, let startedAt else {
            guard owners.isEmpty, uiExportURL == nil, snapshotRideID == nil, startedAt == nil else {
                throw Failure.sessionNotAuthoritative
            }
            return false
        }
        guard snapshotRideID == rideID, owners == [rideID] else { throw Failure.sessionNotAuthoritative }
        let root = documents.standardizedFileURL
        guard let parent = try? fileManager.attributesOfItem(atPath: root.path),
              parent[.type] as? FileAttributeType == .typeDirectory else { throw Failure.fileIdentityUnverified }
        let name = try RideArchiveGPXIdentity.generatedName(rideID: rideID, startedAt: startedAt)
        let url = root.appendingPathComponent(name, isDirectory: false)
        guard !archive.contains(where: { $0.gpxFileName == name }),
              url.deletingLastPathComponent().standardizedFileURL.path == root.path,
              uiExportURL.map({ $0.standardizedFileURL.path == url.path }) ?? true else { throw Failure.fileIdentityUnverified }
        guard try !RideArchiveStore.regularFileExistsForDeletion(
            at: RideArchiveStore.deletionBackupURL(rideID: rideID, documents: root),
            fileManager: fileManager) else { throw Failure.backupUnresolved }
        guard try RideArchiveStore.regularFileExistsForDeletion(at: url, fileManager: fileManager) else { return false }
        guard let expectedGPXData, !expectedGPXData.isEmpty,
              try Data(contentsOf: url) == expectedGPXData else { throw Failure.contentMismatch }
        try fileManager.removeItem(at: url)
        return true
    }
}
