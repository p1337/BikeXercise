import Foundation

/// Main-owner coordination only, not a thread-safe lock. All methods must
/// run on the existing serialized ride owner. Every mutation entry point must
/// respect the lease before off-main archive IO can be enabled.
struct ArchiveCommitLeaseGate {
    struct Lease: Equatable {
        let owner: UUID
        let generation: UUID
        fileprivate init(owner: UUID) { self.owner = owner; generation = UUID() }
    }
    struct Receipt {
        let lease: Lease
        let commit: HealthOriginalFinalizationPolicy.CommitReceipt
        init?(lease: Lease, commit: HealthOriginalFinalizationPolicy.CommitReceipt) {
            guard lease.owner == commit.rideID else { return nil }
            self.lease = lease; self.commit = commit
        }
    }
    enum Completion: Equatable { case stale, preserveSession, clearAuthorized }
    private(set) var activeLease: Lease?
    var permitsOtherArchiveMutation: Bool { activeLease == nil }

    mutating func begin(owner: UUID, ownership: RideSessionOwnershipEvidence,
                        durableSnapshotVerified: Bool) -> Lease? {
        guard activeLease == nil, durableSnapshotVerified,
              ownership == .verified([owner]) else { return nil }
        let lease = Lease(owner: owner)
        activeLease = lease
        return lease
    }

    /// Only a matching receipt and the same durable, immutable snapshot can
    /// authorize clearing. The owner must execute the clear synchronously in
    /// this callback before yielding, and must handle clear failure separately.
    /// Owner change/background never unlocks a still-running worker.
    mutating func finish(_ lease: Lease, receipt: Receipt?, currentOwner: UUID?,
                         ownership: RideSessionOwnershipEvidence,
                         sameDurableSnapshot: Bool) -> Completion {
        guard activeLease == lease else { return .stale }
        activeLease = nil
        guard receipt?.lease == lease, receipt?.commit.rideID == lease.owner, currentOwner == lease.owner,
              ownership == .verified([lease.owner]), sameDurableSnapshot else { return .preserveSession }
        return .clearAuthorized
    }
}
