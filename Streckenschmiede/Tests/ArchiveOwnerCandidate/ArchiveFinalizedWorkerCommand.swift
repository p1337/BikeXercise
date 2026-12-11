import Foundation

/// Value-only command for the serialized archive worker. It never retains a
/// RideTracker, RideSessionEngine, shared JSON coder, or UI callback. The
/// main owner must retain the lease until it synchronously handles completion.
struct ArchiveFinalizedWorkerCommand {
    enum Failure: Error, Equatable { case wrongLease }
    let input: ArchiveFinalizedSnapshotInput
    let lease: ArchiveCommitLeaseGate.Lease
    let documents: URL
    let archiveURL: URL?
    let now: Date
    let newDayIdentifier: String

    func execute(encode: ([RideSample]) throws -> Data) throws -> ArchiveCommitLeaseGate.Receipt {
        guard lease.owner == input.snapshot.rideID else { throw Failure.wrongLease }
        // Fail before even encoding on a stale or inaccessible session.
        try input.requireDurableSnapshot()
        let plan = try ArchiveFinalizedGPXPlan(input: input, now: now,
            newDayIdentifier: newDayIdentifier, encode: encode)
        let adapter = HealthOriginalArchiveOwnerAdapter(documents: documents, archiveURL: archiveURL)
        let receipt = try adapter.commit(lease: lease, original: input.original,
            expectedGPX: plan.gpxData,
            verifyDurableSession: input.requireDurableSnapshot,
            archive: { try plan.write(documents: documents, archiveURL: archiveURL) })
        // A commit may already exist when this fails. Keep the durable session
        // for explicit recovery/retry; do not authorize any clear here.
        try input.requireDurableSnapshot()
        return receipt
    }
}
