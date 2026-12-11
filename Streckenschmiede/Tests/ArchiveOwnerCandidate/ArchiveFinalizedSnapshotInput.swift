import Foundation

/// Value-only input for an archive worker. Never captures the live session
/// engine, a UI object, or the engine's shared JSON coders. The owner must
/// serialize all mutations until completion and verify this input again
/// before clearing the live session.
struct ArchiveFinalizedSnapshotInput {
    enum Failure: Error, Equatable { case invalidSnapshot, durableSnapshotUnverified }
    let snapshot: RideSessionSnapshot
    let original: HealthRideOriginalSamples
    private let storeURL: URL

    init(snapshot: RideSessionSnapshot, storeURL: URL) throws {
        guard snapshot.schemaVersion == 1, snapshot.phase == .finished,
              let end = snapshot.endedAt, end >= snapshot.startedAt,
              [snapshot.accumulatedRidingSeconds, snapshot.accumulatedPausedSeconds,
               snapshot.distanceMeters, snapshot.maximumSpeedKmh, snapshot.latestSpeedKmh,
               snapshot.ascentMeters, snapshot.descentMeters].allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            throw Failure.invalidSnapshot
        }
        let original = HealthRideOriginalSamples(rideID: snapshot.rideID,
            startedAt: snapshot.startedAt, finalizedAt: end, samples: snapshot.samples)
        guard original.isPreservable else { throw Failure.invalidSnapshot }
        self.snapshot = snapshot
        self.original = original
        self.storeURL = storeURL.standardizedFileURL
    }

    /// Use the exact v1 date codec from RideSessionEngine, but a fresh encoder
    /// and decoder on every call; never rewrite or repair the durable file here.
    func requireDurableSnapshot() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard DurableRideSnapshotVerification.verify(expected: snapshot, storeURL: storeURL,
                                                       encoder: encoder, decoder: decoder) else {
            throw Failure.durableSnapshotUnverified
        }
    }

    /// Must be called by the serialized owner immediately before synchronous
    /// session clear, with the current exact in-memory value, not just its UUID.
    func matchesCurrent(_ current: RideSessionSnapshot?) -> Bool {
        guard current == snapshot else { return false }
        do { try requireDurableSnapshot(); return true }
        catch { return false }
    }
}
