import Foundation

/// A read-only join of the authoritative archive, immutable measurements and
/// exact GPX bytes. The recording owner serializes calls on the main queue.
enum HealthExportArchiveBridge {
    enum Failure: Error, LocalizedError {
        case protectedSession, missingArchive, missingOriginal, changedGPX
        var errorDescription: String? {
            switch self {
            case .protectedSession: return "Die Fahrt ist noch aktiv oder ihre Speicherung ist ungeklärt."
            case .missingArchive: return "Der endgültige Archiveintrag fehlt."
            case .missingOriginal: return "Originalmessungen fehlen oder wurden zum Löschen vorgemerkt."
            case .changedGPX: return "Die GPS-Datei stimmt nicht mehr mit der abgeschlossenen Originalfahrt überein."
            }
        }
    }

    static func payload(rideID: UUID, ownership: RideSessionOwnershipEvidence,
                        archive: [RideArchiveEntry], originalState: HealthOriginalSamplesState,
                        documents: URL) throws -> HealthExportPayload {
        guard ownership.allowsAutomaticReconciliation(for: rideID) else { throw Failure.protectedSession }
        guard archive.filter({ $0.rideID == rideID }).count == 1,
              let entry = archive.first(where: { $0.rideID == rideID }) else { throw Failure.missingArchive }
        guard case .available(let original) = originalState else { throw Failure.missingOriginal }
        let payload = try HealthExportPayloadPolicy.make(entry: entry, original: original)
        let data = try RideSampleGPXMapper.encode(samples: original.samples)
        let destination = try RideArchiveGPXIdentity.resolve(rideID: rideID, startedAt: entry.startedAt,
            finalizedAt: entry.finalizedAt, archive: archive, documents: documents, gpxData: data)
        guard !destination.needsWrite, destination.fileName == entry.gpxFileName else { throw Failure.changedGPX }
        return payload
    }

    static func original(for snapshot: RideSessionSnapshot) -> HealthRideOriginalSamples? {
        guard snapshot.phase == .finished, let end = snapshot.endedAt, !snapshot.samples.isEmpty else { return nil }
        return HealthRideOriginalSamples(rideID: snapshot.rideID, startedAt: snapshot.startedAt,
                                         finalizedAt: end, samples: snapshot.samples)
    }

    /// Check every GPX/index writer before it can recreate a removed original.
    static func requireArchiveWritable(snapshot: RideSessionSnapshot,
                                       state: HealthOriginalSamplesState) throws {
        try HealthOriginalArchiveWriteGate.requireWritable(state, finalizedOriginal: original(for: snapshot))
    }

    /// Called after the exact GPX/index transaction and before clearing the
    /// verified durable session. Until then ownership still blocks export.
    /// This order avoids orphan originals for an unindexed failed GPX write.
    /// Failed preservation leaves the finished session available for retry.
    static func preserveBeforeSessionClear(snapshot: RideSessionSnapshot,
                                          state: HealthOriginalSamplesState,
                                          save: (HealthRideOriginalSamples) throws -> Void) throws {
        let original = original(for: snapshot)
        try HealthOriginalArchiveWriteGate.requireWritable(state, finalizedOriginal: original)
        if let original { try save(original) }
    }
}
