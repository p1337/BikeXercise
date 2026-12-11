import Foundation

/// Preparatory durable session-identity check for private archive recovery.
/// Missing data and unreadable data are different states. The session owner
/// must serialize this with all archive/removal and session mutations.
enum RideSessionOwnershipEvidence: Equatable {
    case verified(Set<UUID>)
    case unknown

    /// decodeRideID must decode and validate the *entire* persisted snapshot,
    /// not just a header. An empty or corrupt file is never treated as absent.
    static func assess(storeURL: URL, inMemoryRideID: UUID?,
                       decodeRideID: (Data) throws -> UUID,
                       fileManager: FileManager = .default) -> Self {
        let parent = storeURL.deletingLastPathComponent()
        let parentAttributes: [FileAttributeKey: Any]
        do { parentAttributes = try fileManager.attributesOfItem(atPath: parent.path) }
        catch {
            // Do not infer an empty session from missing or inaccessible storage
            // roots; the first real successful session write creates the root.
            return .unknown
        }
        guard parentAttributes[.type] as? FileAttributeType == .typeDirectory else { return .unknown }
        let attributes: [FileAttributeKey: Any]
        do { attributes = try fileManager.attributesOfItem(atPath: storeURL.path) }
        catch {
            let e = error as NSError
            guard e.domain == NSCocoaErrorDomain,
                  e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError else { return .unknown }
            return .verified(Set([inMemoryRideID].compactMap { $0 }))
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.referenceCount] as? NSNumber)?.uint64Value == 1,
              let persistedID = try? decodeRideID(Data(contentsOf: storeURL)) else { return .unknown }
        // A different durable owner is an inconsistency, not evidence that an
        // unrelated deletion is safe. Neither owner may be silently overwritten.
        guard inMemoryRideID.map({ $0 == persistedID }) ?? true else { return .unknown }
        return .verified([persistedID])
    }

    func allowsAutomaticReconciliation(for rideID: UUID) -> Bool {
        guard case .verified(let ids) = self else { return false }
        return !ids.contains(rideID)
    }
}

/// The archive writer must prove that the exact current snapshot survives a
/// roundtrip through durable storage before publishing GPX/index entries.
/// The caller serializes snapshot changes and passes the existing date codec.
enum DurableRideSnapshotVerification {
    static func verify<Snapshot: Codable & Equatable>(
        expected: Snapshot, storeURL: URL, encoder: JSONEncoder,
        decoder: JSONDecoder, fileManager: FileManager = .default
    ) -> Bool {
        do {
            let parent = try fileManager.attributesOfItem(atPath: storeURL.deletingLastPathComponent().path)
            let attributes = try fileManager.attributesOfItem(atPath: storeURL.path)
            guard parent[.type] as? FileAttributeType == .typeDirectory,
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.referenceCount] as? NSNumber)?.uint64Value == 1 else { return false }
            // Compare with the canonical decoded representation, not an
            // in-memory Date that may differ at sub-millisecond precision.
            let canonical = try decoder.decode(Snapshot.self, from: encoder.encode(expected))
            let saved = try decoder.decode(Snapshot.self, from: Data(contentsOf: storeURL))
            return saved == canonical
        } catch { return false }
    }
}

extension RideSessionOwnershipEvidence {
    /// A new session requires a proven empty slot. An existing session may
    /// rewrite only its own slot (including a missing file in a known root).
    func permitsPersistence(rideID: UUID?) -> Bool {
        self == .verified(Set([rideID].compactMap { $0 }))
    }
}
