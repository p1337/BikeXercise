import Foundation

/// Preparatory worker-side GPX writer extracted from the finalized branch of
/// RideTracker.writeDailyGPX. The serialized owner must keep the archive lease
/// until it handles the verified commit receipt; this does not clear a session,
/// publish UI state, start a new ride or write to HealthKit.
struct ArchiveFinalizedGPXPlan {
    enum Failure: Error, Equatable { case invalidMetadata, invalidGPX }
    let input: ArchiveFinalizedSnapshotInput
    let gpxData: Data
    let now: Date
    let newDayIdentifier: String
    let totalSeconds: Int
    let ridingSeconds: Int
    let pausedSeconds: Int

    /// Use the same GPXCodec and mapper as the production tracker. Encoding
    /// receives only the frozen samples, and is done by the worker.
    init(input: ArchiveFinalizedSnapshotInput, now: Date, newDayIdentifier: String,
         encode: ([RideSample]) throws -> Data) throws {
        let snapshot = input.snapshot
        guard let end = snapshot.endedAt, now.timeIntervalSinceReferenceDate.isFinite,
              !newDayIdentifier.isEmpty, newDayIdentifier.count <= 32 else { throw Failure.invalidMetadata }
        let total = end.timeIntervalSince(snapshot.startedAt)
        // Avoid trapping on an out-of-range conversion of damaged snapshot data.
        guard total.isFinite, total >= 0, total < Double(Int.max) else { throw Failure.invalidMetadata }
        totalSeconds = Int(total)
        ridingSeconds = Int(min(snapshot.accumulatedRidingSeconds, total))
        pausedSeconds = Int(min(snapshot.accumulatedPausedSeconds, total))
        let bytes = try encode(snapshot.samples)
        guard !bytes.isEmpty, bytes.count <= 64 * 1024 * 1024 else { throw Failure.invalidGPX }
        self.input = input; gpxData = bytes; self.now = now; self.newDayIdentifier = newDayIdentifier
    }

    func write(documents: URL, archiveURL: URL?) throws -> URL {
        try input.requireDurableSnapshot()
        let snapshot = input.snapshot
        let archive = try RideArchiveStore.load(storeURL: archiveURL)
        let existing = archive.first { $0.rideID == snapshot.rideID }
        let destination = try RideArchiveGPXIdentity.resolve(rideID: snapshot.rideID,
            startedAt: snapshot.startedAt, finalizedAt: snapshot.endedAt,
            archive: archive, documents: documents, gpxData: gpxData)
        let entry = RideArchiveEntry(dayIdentifier: existing?.dayIdentifier ?? newDayIdentifier,
            rideID: snapshot.rideID, startedAt: snapshot.startedAt,
            updatedAt: max(now, snapshot.endedAt ?? now), distanceMeters: snapshot.distanceMeters,
            totalSeconds: totalSeconds, ridingSeconds: ridingSeconds, pausedSeconds: pausedSeconds,
            maximumSpeedKmh: snapshot.maximumSpeedKmh, ascentMeters: snapshot.ascentMeters,
            descentMeters: snapshot.descentMeters, pointCount: snapshot.samples.count,
            gpxFileName: destination.fileName, finalizedAt: snapshot.endedAt,
            healthSpeedEvidence: snapshot.healthSpeedEvidence, healthPauseTimeline: snapshot.healthPauseTimeline)
        guard entry.isValid else { throw Failure.invalidMetadata }
        // A failure after the GPX write leaves the durable session intact. The
        // same exact bytes can be retried by the current archive identity policy.
        if destination.needsWrite { try gpxData.write(to: destination.url, options: .atomic) }
        _ = try RideArchiveStore.upsert(entry, storeURL: archiveURL)
        return destination.url
    }
}
