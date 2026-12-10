import Foundation

/// Preparatory guard for *every* GPX/index writer, including intermediate
/// exports and history refresh. A durable removal may not be undone by stale
/// session recovery. No database or HealthKit mutation is performed here.
enum HealthOriginalArchiveWriteGate {
    enum Failure: Error, Equatable { case removalPending, removed, conflictingOriginal }

    static func requireWritable(_ state: HealthOriginalSamplesState,
                                finalizedOriginal: HealthRideOriginalSamples?) throws {
        switch state {
        case .missing: return
        case .removalPending: throw Failure.removalPending
        case .removed: throw Failure.removed
        case .available(let saved):
            // An immutable sidecar can belong only to a finalized snapshot.
            // An active/intermediate writer must not overwrite that identity.
            guard let finalizedOriginal, finalizedOriginal.isPreservable,
                  try saved.equivalentAfterSnapshotRoundtrip(to: finalizedOriginal) else {
                throw Failure.conflictingOriginal
            }
        }
    }
}
