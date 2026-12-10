import Foundation

/// A recoverable or not-yet-archived snapshot is authoritative even when the
/// UI reports an inactive session. Only unrelated history entries may be deleted.
enum RideHistoryDeletionPolicy {
    static func allowsDeletion(rideID: UUID, snapshotRideID: UUID?, activeRideID: UUID?) -> Bool {
        rideID != snapshotRideID && rideID != activeRideID
    }
}
