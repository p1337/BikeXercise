import Foundation

/// Durable identity for a user-authorized removal. No locations or user data
/// beyond the local ride ID and its existing archive file name are stored.
struct HealthOriginalRemovalIdentity: Codable, Equatable {
    let rideID: UUID
    let gpxFileName: String
    let fingerprint: HealthOriginalGPXFingerprint?

    init(rideID: UUID, gpxFileName: String, fingerprint: HealthOriginalGPXFingerprint? = nil) {
        self.rideID = rideID; self.gpxFileName = gpxFileName; self.fingerprint = fingerprint
    }
    var backupFileName: String {
        ".bikexercise-delete-\(rideID.uuidString.lowercased()).gpx"
    }

    var isValid: Bool {
        (gpxFileName.hasPrefix("Fahrt-") || gpxFileName.hasPrefix("Tagesfahrt-"))
            && gpxFileName.hasSuffix(".gpx") && gpxFileName.utf8.count <= 255
            && !gpxFileName.contains("..") && !gpxFileName.contains("/")
            && !gpxFileName.contains("\\") && !gpxFileName.contains("\0")
            && URL(fileURLWithPath:gpxFileName).lastPathComponent == gpxFileName
            && (fingerprint?.isValid ?? true)
    }

    enum FileState: Equatable { case regular, absent, unknown }

    /// Check the exact paths, not a filename pattern or a missing index row.
    /// A permission error, symlink, nonregular file or unavailable parent is
    /// unknown. Does not remove, move or rewrite any file.
    static func fileState(_ url: URL, fileManager: FileManager = .default) -> FileState {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            return attributes[.type] as? FileAttributeType == .typeRegular ? .regular : .unknown
        } catch {
            let e = error as NSError
            guard e.domain == NSCocoaErrorDomain,
                  e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError else { return .unknown }
            return .absent
        }
    }

    /// Recovery of a durable removal intent additionally requires proof of
    /// the pre-removal GPX bytes. Path-only legacy intents remain pending.
    func removalEvidence(verifiedArchiveFileNames: [UUID:String]?, documents: URL,
                         protectedSessionIDs: Set<UUID>, sessionStateVerified: Bool,
                         fileManager: FileManager = .default) -> HealthOriginalArchiveDeletionEvidence {
        guard let fingerprint, fingerprint.isValid else { return .unknown }
        let candidate = evidence(verifiedArchiveFileNames: verifiedArchiveFileNames, documents: documents,
                                 protectedSessionIDs: protectedSessionIDs, sessionStateVerified: sessionStateVerified,
                                 fileManager: fileManager)
        let gpx = documents.appendingPathComponent(gpxFileName, isDirectory: false)
        let backup = documents.appendingPathComponent(backupFileName, isDirectory: false)
        switch candidate {
        case .archiveAndGPXPresent:
            guard fingerprint.kind == .present, fingerprint.matches(gpx),
                  HealthOriginalGPXFingerprint.absent.matches(backup) else { return .unknown }
        case .confirmedAbsentFromValidArchive:
            guard HealthOriginalGPXFingerprint.absent.matches(gpx),
                  HealthOriginalGPXFingerprint.absent.matches(backup) else { return .unknown }
        case .unknown: return .unknown
        }
        return candidate
    }

    /// nil archive map means unreadable/missing archive, not zero rides.
    /// The caller must serialize this check with finalization and deletion.
    func evidence(verifiedArchiveFileNames: [UUID:String]?, documents: URL,
                  protectedSessionIDs: Set<UUID>, sessionStateVerified: Bool,
                  fileManager: FileManager = .default) -> HealthOriginalArchiveDeletionEvidence {
        guard isValid, sessionStateVerified, !protectedSessionIDs.contains(rideID),
              let entries = verifiedArchiveFileNames,
              Set(entries.values).count == entries.count,
              !entries.contains(where: { $0.key != rideID && $0.value == gpxFileName }),
              let parent = try? fileManager.attributesOfItem(atPath: documents.path),
              parent[.type] as? FileAttributeType == .typeDirectory else { return .unknown }
        let root = documents.standardizedFileURL
        let gpx = root.appendingPathComponent(gpxFileName, isDirectory:false)
        let backup = root.appendingPathComponent(backupFileName, isDirectory:false)
        guard gpx.deletingLastPathComponent().standardizedFileURL.path == root.path,
              backup.deletingLastPathComponent().standardizedFileURL.path == root.path else { return .unknown }
        let originalState = Self.fileState(gpx, fileManager:fileManager)
        let backupState = Self.fileState(backup, fileManager:fileManager)
        if let archivedName = entries[rideID] {
            guard archivedName == gpxFileName, originalState == .regular, backupState == .absent else { return .unknown }
            return .archiveAndGPXPresent
        }
        guard originalState == .absent, backupState == .absent else { return .unknown }
        return .confirmedAbsentFromValidArchive
    }
}
