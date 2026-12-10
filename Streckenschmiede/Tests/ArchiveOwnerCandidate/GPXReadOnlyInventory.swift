import Foundation
#if canImport(Darwin)
import Darwin
import CryptoKit
#elseif canImport(Glibc)
import Glibc
#if BX_FINGERPRINT_LINUX_SELFTEST
import COpenSSL
#endif
#endif

/// Preparatory read-only inventory. Caller must supply the complete, freshly
/// decoded authoritative archive and outstanding durable removal intents.
/// No result authorizes writing an index row, deleting a file or exporting Health.
enum GPXReadOnlyInventory {
    enum Failure: Error { case archiveUnverified, directoryUnverified, resourceLimit }
    enum Classification: Equatable {
        case indexed(UUID), recoverableCandidate(UUID), pendingRemoval, unverifiedRoute, unsafePath, missingIndexed(UUID)
    }
    struct Item: Equatable {
        let name: String
        let classification: Classification
    }
    struct FinalizedSnapshotEvidence {
        let rideID: UUID
        let startedAt: Date
        let finalizedAt: Date
        let expectedGPX: Data
    }
    struct PendingRemoval {
        let rideID: UUID
        let gpxFileName: String
    }
    static func scan(documents: URL, authoritativeArchive: [RideArchiveEntry]?,
                     finalizedSnapshots: [FinalizedSnapshotEvidence], pendingRemovals: [PendingRemoval]?,
                     fileManager: FileManager = .default,
                     maximumFiles: Int = 50_000, maximumComparisonBytes: Int = 64 * 1024 * 1024) throws -> [Item] {
        guard let rows = authoritativeArchive, let pending = pendingRemovals,
              rows.allSatisfy(\.isValid), Set(rows.map(\.rideID)).count == rows.count,
              Set(rows.map(\.gpxFileName)).count == rows.count,
              pending.allSatisfy({ validPendingName($0.gpxFileName) }),
              Set(pending.map(\.rideID)).count == pending.count,
              Set(pending.map(\.gpxFileName)).count == pending.count else { throw Failure.archiveUnverified }
        guard maximumFiles > 0, maximumComparisonBytes > 0 else { throw Failure.resourceLimit }
        let root = documents.standardizedFileURL
        guard let attrs = try? fileManager.attributesOfItem(atPath: root.path),
              attrs[.type] as? FileAttributeType == .typeDirectory else { throw Failure.directoryUnverified }
        let names = try fileManager.contentsOfDirectory(atPath: root.path)
        guard names.count <= maximumFiles, rows.count <= maximumFiles,
              pending.count <= maximumFiles, finalizedSnapshots.count <= maximumFiles else { throw Failure.resourceLimit }
        let namesSet = Set(names)
        let prefix = ".bikexercise-delete-"
        let rowByName = Dictionary(uniqueKeysWithValues: rows.map { ($0.gpxFileName, $0.rideID) })
        let indexedIDs = Set(rows.map(\.rideID))
        var pendingIDs = Set(pending.map(\.rideID))
        let pendingNames = Set(pending.map(\.gpxFileName))
        // A leftover backup also blocks recovery even when the intent is absent
        // or a previous app version failed before recording the intent.
        var unresolvedBackup = false
        for name in names where name.hasPrefix(prefix) {
            guard name.hasSuffix(".gpx"), name.count > prefix.count + 4 else { unresolvedBackup = true; continue }
            let raw = String(name.dropFirst(prefix.count).dropLast(4))
            if let id = UUID(uuidString: raw) { pendingIDs.insert(id) }
            else { unresolvedBackup = true }
        }
        let evidenceByID = Dictionary(grouping: finalizedSnapshots, by: \.rideID)
        var evidenceByName: [String: FinalizedSnapshotEvidence] = [:]
        for (id, entries) in evidenceByID where entries.count == 1 {
            let e = entries[0]
            guard e.startedAt.timeIntervalSinceReferenceDate.isFinite,
                  e.finalizedAt.timeIntervalSinceReferenceDate.isFinite, e.finalizedAt >= e.startedAt,
                  !e.expectedGPX.isEmpty,
                  e.expectedGPX.count <= maximumComparisonBytes,
                  !indexedIDs.contains(id),
                  let name = try? RideArchiveGPXIdentity.generatedName(rideID: id, startedAt: e.startedAt) else { continue }
            evidenceByName[name] = e
        }
        var result: [Item] = []
        for name in names.sorted() where name.lowercased().hasSuffix(".gpx") || name.hasPrefix(prefix) {
            let url = root.appendingPathComponent(name, isDirectory: false)
            guard url.deletingLastPathComponent().standardizedFileURL.path == root.path,
                  let attrs = try? fileManager.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular else {
                result.append(.init(name: name, classification: .unsafePath)); continue
            }
            let suffixID: UUID? = name.hasSuffix(".gpx") && name.count >= 40
                ? UUID(uuidString: String(name.dropLast(4).suffix(36))) : nil
            let associatedID = rowByName[name] ?? evidenceByName[name]?.rideID ?? suffixID
            if name.hasPrefix(prefix) || pendingNames.contains(name) || associatedID.map({ pendingIDs.contains($0) }) == true {
                result.append(.init(name: name, classification: .pendingRemoval)); continue
            }
            if let id = rowByName[name] { result.append(.init(name: name, classification: .indexed(id))); continue }
            // Names/UUIDs are not recovery authority. Only the exact bytes
            // reconstructed from one authoritative finalized snapshot qualify.
            if !unresolvedBackup, let e = evidenceByName[name], let size = attrs[.size] as? NSNumber,
               size.uint64Value == UInt64(e.expectedGPX.count),
               matchesRegularFile(url, expected: e.expectedGPX) {
                result.append(.init(name: name, classification: .recoverableCandidate(e.rideID)))
            } else { result.append(.init(name: name, classification: .unverifiedRoute)) }
        }
        for row in rows where !namesSet.contains(row.gpxFileName) {
            result.append(.init(name: row.gpxFileName, classification: pendingIDs.contains(row.rideID) || pendingNames.contains(row.gpxFileName) ? .pendingRemoval : .missingIndexed(row.rideID)))
        }
        return result.sorted { $0.name < $1.name }
    }

    private static func validPendingName(_ name: String) -> Bool {
        (name.hasPrefix("Fahrt-") || name.hasPrefix("Tagesfahrt-")) && name.hasSuffix(".gpx")
            && name.utf8.count <= 255 && !name.contains("..") && !name.contains("/")
            && !name.contains("\\") && !name.contains("\0")
            && URL(fileURLWithPath: name).lastPathComponent == name
    }

    // Reuse the production fingerprint's single-link, stable-inode and
    // bounded streaming checks. The expected bytes come from the snapshot,
    // not from a second read of the candidate path.
    static func matchesRegularFile(_ url: URL, expected: Data) -> Bool {
        guard !expected.isEmpty, expected.count <= HealthOriginalGPXFingerprint.maximumBytes else { return false }
        guard let actual = try? HealthOriginalGPXFingerprint.capture(url),
              actual.kind == .present, actual.byteCount == expected.count else { return false }
        #if canImport(Darwin)
        let digest = Data(SHA256.hash(data: expected))
        #elseif canImport(Glibc) && BX_FINGERPRINT_LINUX_SELFTEST
        var result = [UInt8](repeating: 0, count: 32)
        let valid = expected.withUnsafeBytes { bytes in
            SHA256(bytes.bindMemory(to: UInt8.self).baseAddress, expected.count, &result) != nil
        }
        guard valid else { return false }
        let digest = Data(result)
        #else
        return false
        #endif
        return actual.sha256 == digest
    }
}
