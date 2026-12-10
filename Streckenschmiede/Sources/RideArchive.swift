import Foundation

struct RideArchiveEntry: Codable, Equatable, Identifiable {
    let dayIdentifier: String
    let rideID: UUID
    let startedAt: Date
    let updatedAt: Date
    let distanceMeters: Double
    let totalSeconds: Int
    let ridingSeconds: Int
    let pausedSeconds: Int
    let maximumSpeedKmh: Double
    let ascentMeters: Double
    let descentMeters: Double
    let pointCount: Int
    let gpxFileName: String
    // Older rows and active GPX snapshots intentionally decode as nil.
    var finalizedAt: Date? = nil
    // Missing in legacy archives. Evidence alone never authorizes HealthKit export.
    var healthSpeedEvidence: HealthRideSpeedCapture? = nil
    // Exact pause events, optional for old and recovery-interrupted rides.
    var healthPauseTimeline: HealthRidePauseTimeline? = nil

    var id: UUID { rideID }

    var averageSpeedKmh: Double {
        ridingSeconds > 0 ? distanceMeters / Double(ridingSeconds) * 3.6 : 0
    }

    var isValid: Bool {
        !dayIdentifier.isEmpty
            && dayIdentifier.count <= 32
            && distanceMeters.isFinite && distanceMeters >= 0
            && maximumSpeedKmh.isFinite && maximumSpeedKmh >= 0
            && ascentMeters.isFinite && ascentMeters >= 0
            && descentMeters.isFinite && descentMeters >= 0
            && totalSeconds >= 0
            && ridingSeconds >= 0
            && pausedSeconds >= 0
            && ridingSeconds <= totalSeconds
            && pausedSeconds <= totalSeconds
            && pointCount >= 0
            && (finalizedAt.map { $0 >= startedAt && $0 <= updatedAt } ?? true)
            && (gpxFileName.hasPrefix("Tagesfahrt-") || gpxFileName.hasPrefix("Fahrt-"))
            && gpxFileName.hasSuffix(".gpx")
            && !gpxFileName.contains("..")
            && URL(fileURLWithPath: gpxFileName).lastPathComponent == gpxFileName
    }
}

private struct RideArchiveEnvelope: Codable {
    let schemaVersion: Int
    let entries: [RideArchiveEntry]
}

enum RideArchiveStore {
    static let maximumEntries = 3_650

    static func load(storeURL: URL? = nil) throws -> [RideArchiveEntry] {
        let url = storeURL ?? defaultStoreURL()
        // An unreadable or nonregular archive is not an empty archive.
        guard try regularFileExistsForDeletion(at: url, fileManager: .default) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let envelope = try decoder.decode(
            RideArchiveEnvelope.self,
            from: Data(contentsOf: url)
        )
        guard envelope.schemaVersion == 1,
              envelope.entries.count <= maximumEntries,
              envelope.entries.allSatisfy(\.isValid),
              Set(envelope.entries.map(\.rideID)).count == envelope.entries.count,
              Set(envelope.entries.map(\.gpxFileName)).count == envelope.entries.count else {
            throw archiveError("Ungültige Fahrtenhistorie")
        }
        return envelope.entries.sorted { $0.startedAt > $1.startedAt }
    }

    @discardableResult
    static func upsert(
        _ entry: RideArchiveEntry,
        storeURL: URL? = nil
    ) throws -> [RideArchiveEntry] {
        guard entry.isValid else { throw archiveError("Ungültiger Historieneintrag") }
        let url = storeURL ?? defaultStoreURL()
        var entries = try load(storeURL: url)
        try requireCapacity(for: entry.rideID, in: entries)
        if entries.contains(where: { $0.rideID == entry.rideID && $0.finalizedAt != nil }),
           entry.finalizedAt == nil {
            throw archiveError("Eine abgeschlossene Fahrt darf nicht durch einen Zwischenstand ersetzt werden")
        }
        entries.removeAll { $0.rideID == entry.rideID }
        entries.append(entry)
        entries.sort { $0.startedAt > $1.startedAt }
        try persist(entries, to: url)
        return entries
    }

    /// The existing resource bound is not permission to silently evict an
    /// older indexed ride (or a new backfill) and orphan private GPX/SQLite data.
    /// Existing entries remain editable even when capacity is exhausted.
    static func requireCapacity(for rideID: UUID, in entries: [RideArchiveEntry]) throws {
        guard entries.count <= maximumEntries,
              entries.count < maximumEntries || entries.contains(where: { $0.rideID == rideID }) else {
            throw archiveError("Fahrtenarchiv voll – vorhandene Fahrten bleiben erhalten")
        }
    }

    @discardableResult
    static func delete(
        _ entry: RideArchiveEntry,
        storeURL: URL? = nil,
        documentsURL: URL? = nil
    ) throws -> [RideArchiveEntry] {
        guard entry.isValid else { throw archiveError("Ungültiger Historieneintrag") }
        let archiveURL = storeURL ?? defaultStoreURL()
        let originalEntries = try load(storeURL: archiveURL)
        guard let current = originalEntries.first(where: { $0.id == entry.id }) else {
            throw archiveError("Fahrt wurde nicht gefunden")
        }
        // Never use a stale caller's file name as deletion authority. A
        // different file may now belong to another ride.
        guard current.gpxFileName == entry.gpxFileName else {
            throw archiveError("Fahrtenhistorie wurde geändert; bitte erneut auswählen")
        }
        guard let gpxURL = gpxURL(for: current, documentsURL: documentsURL) else {
            throw archiveError("Ungültiger GPX-Dateipfad")
        }
        let fileManager = FileManager.default
        let parent = gpxURL.deletingLastPathComponent()
        guard try fileManager.attributesOfItem(atPath: parent.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw archiveError("Ungültiger GPX-Ordner")
        }
        // A stable backup name is required for subsequent durable removal recovery.
        // Never overwrite or remove an unexplained backup, symlink or directory.
        let backupURL = deletionBackupURL(rideID: current.rideID, documents: parent)
        guard try !regularFileExistsForDeletion(at: backupURL, fileManager: fileManager) else {
            throw archiveError("Ungeklärte GPX-Löschsicherung vorhanden")
        }
        var movedGPX = false
        if try regularFileExistsForDeletion(at: gpxURL, fileManager: fileManager) {
            try fileManager.moveItem(at: gpxURL, to: backupURL)
            movedGPX = true
        }

        var remaining = originalEntries
        remaining.removeAll { $0.id == entry.id }
        do {
            try persist(remaining, to: archiveURL)
            if movedGPX {
                do {
                    try fileManager.removeItem(at: backupURL)
                } catch {
                    try? persist(originalEntries, to: archiveURL)
                    try? fileManager.moveItem(at: backupURL, to: gpxURL)
                    throw archiveError("GPX-Datei konnte nicht sicher gelöscht werden")
                }
            }
            return remaining
        } catch {
            if movedGPX, fileManager.fileExists(atPath: backupURL.path) {
                try? fileManager.moveItem(at: backupURL, to: gpxURL)
            }
            throw error
        }
    }

    static func deletionBackupURL(rideID: UUID, documents: URL) -> URL {
        documents.appendingPathComponent(".bikexercise-delete-\(rideID.uuidString.lowercased()).gpx", isDirectory: false)
    }

    static func regularFileExistsForDeletion(at url: URL, fileManager: FileManager) throws -> Bool {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try fileManager.attributesOfItem(atPath: url.path) }
        catch {
            let e = error as NSError
            if e.domain == NSCocoaErrorDomain && (e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError) { return false }
            throw error
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw archiveError("Unerwarteter GPX-Dateityp; Löschung abgebrochen")
        }
        return true
    }

    private static func persist(_ entries: [RideArchiveEntry], to url: URL) throws {
        guard entries.count <= maximumEntries,
              entries.allSatisfy(\.isValid),
              Set(entries.map(\.rideID)).count == entries.count,
              Set(entries.map(\.gpxFileName)).count == entries.count else {
            throw archiveError("Ungültige Fahrtenhistorie")
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try encoder.encode(
            RideArchiveEnvelope(schemaVersion: 1, entries: entries)
        ).write(to: url, options: .atomic)
    }

    static func gpxURL(
        for entry: RideArchiveEntry,
        documentsURL: URL? = nil
    ) -> URL? {
        guard entry.isValid else { return nil }
        let root = documentsURL ?? FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let url = root.appendingPathComponent(entry.gpxFileName, isDirectory: false)
        guard url.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL else {
            return nil
        }
        return url
    }

    private static func defaultStoreURL() -> URL {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("Streckenschmiede", isDirectory: true)
            .appendingPathComponent("ride-archive-v1.json", isDirectory: false)
    }

    private static func archiveError(_ message: String) -> NSError {
        NSError(
            domain: "Streckenschmiede.RideArchive",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

/// Resolve the authoritative GPX path before writing. A retry for an existing
/// ride keeps its recorded name, and a new ride uses a full UUID in UTC.
/// The archive/session owner serializes this with writes and deletions.
enum RideArchiveGPXIdentity {
    struct Destination: Equatable {
        let fileName: String
        let url: URL
        let needsWrite: Bool
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "BikeXercise.RideArchiveIdentity", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func validName(_ name: String) -> Bool {
        (name.hasPrefix("Fahrt-") || name.hasPrefix("Tagesfahrt-"))
            && name.hasSuffix(".gpx") && name.utf8.count <= 255
            && !name.contains("..") && !name.contains("/")
            && !name.contains("\\") && !name.contains("\0")
            && URL(fileURLWithPath: name).lastPathComponent == name
    }

    static func generatedName(rideID: UUID, startedAt: Date) throws -> String {
        guard startedAt.timeIntervalSinceReferenceDate.isFinite else { throw error("Ungültiger Fahrtbeginn") }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = formatter.string(from: startedAt)
        guard !stamp.isEmpty else { throw error("Ungültiger Fahrtbeginn") }
        return "Fahrt-\(stamp)-\(rideID.uuidString.lowercased()).gpx"
    }

    static func resolve(rideID: UUID, startedAt: Date, finalizedAt: Date?,
                        archive: [RideArchiveEntry], documents: URL,
                        gpxData: Data, fileManager: FileManager = .default) throws -> Destination {
        guard startedAt.timeIntervalSinceReferenceDate.isFinite,
              finalizedAt.map({ $0.timeIntervalSinceReferenceDate.isFinite && $0 >= startedAt }) ?? true,
              !gpxData.isEmpty, archive.allSatisfy(\.isValid),
              Set(archive.map(\.rideID)).count == archive.count,
              Set(archive.map(\.gpxFileName)).count == archive.count,
              let parent = try? fileManager.attributesOfItem(atPath: documents.path),
              parent[.type] as? FileAttributeType == .typeDirectory else {
            throw error("Ungültiger Archivzustand")
        }
        // The serialized session owner calls resolve before writing GPX.
        // Preflight here as well as at upsert, so capacity cannot create a
        // known-unindexable new GPX file on the normal finalization path.
        try RideArchiveStore.requireCapacity(for: rideID, in: archive)
        let existing = archive.first { $0.rideID == rideID }
        let name: String
        if let existing {
            // Legacy names remain stable even after time zone changes.
            guard archiveDate(startedAt) == archiveDate(existing.startedAt) else {
                throw error("Abweichender Fahrtbeginn")
            }
            if let end = existing.finalizedAt {
                guard let proposedEnd = finalizedAt,
                      archiveDate(proposedEnd) == archiveDate(end) else {
                    throw error("Abgeschlossene Fahrt hat eine andere Identität")
                }
            }
            name = existing.gpxFileName
        } else {
            name = try generatedName(rideID: rideID, startedAt: startedAt)
        }
        guard validName(name), !archive.contains(where: { $0.rideID != rideID && $0.gpxFileName == name }) else {
            throw error("GPX-Dateiname bereits zugeordnet oder ungültig")
        }
        let root = documents.standardizedFileURL
        // An interrupted deletion may leave a known backup. Do not recreate
        // or rewrite the GPX until that state has been explicitly reconciled.
        guard try !RideArchiveStore.regularFileExistsForDeletion(
            at: RideArchiveStore.deletionBackupURL(rideID: rideID, documents: root),
            fileManager: fileManager) else { throw error("Ungeklärte GPX-Löschsicherung vorhanden") }
        let url = root.appendingPathComponent(name, isDirectory: false)
        guard url.deletingLastPathComponent().standardizedFileURL.path == root.path else {
            throw error("Ungültiger GPX-Pfad")
        }
        let attributes: [FileAttributeKey: Any]
        do { attributes = try fileManager.attributesOfItem(atPath: url.path) }
        catch {
            let e = error as NSError
            guard e.domain == NSCocoaErrorDomain,
                  e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError else { throw error }
            return .init(fileName: name, url: url, needsWrite: true)
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw error("GPX-Dateistatus nicht sicher prüfbar")
        }
        if let size = attributes[.size] as? NSNumber, size.uint64Value == UInt64(gpxData.count),
           try Data(contentsOf: url) == gpxData {
            return .init(fileName: name, url: url, needsWrite: false)
        }
        // Only a known active archive row may replace its intermediate GPX.
        guard let existing, existing.finalizedAt == nil else {
            throw error("GPX-Inhalt widerspricht Archividentität; Original bleibt erhalten")
        }
        return .init(fileName: name, url: url, needsWrite: true)
    }

    private static func archiveDate(_ value: Date) -> Date {
        Date(timeIntervalSince1970: (value.timeIntervalSince1970 * 1000) / 1000)
    }
}
