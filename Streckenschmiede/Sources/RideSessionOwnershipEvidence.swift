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
