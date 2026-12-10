import Foundation

@main enum RideHistoryDeletionPolicySelfTest {
    static func main() {
        let ids = (0..<3).map { _ in UUID() }
        var n = 0
        for target in ids {
            for snapshot in [nil] + ids.map(Optional.some) {
                for active in [nil] + ids.map(Optional.some) {
                    let allowed = ![snapshot, active].compactMap { $0 }.contains(target)
                    precondition(RideHistoryDeletionPolicy.allowsDeletion(rideID: target, snapshotRideID: snapshot, activeRideID: active) == allowed)
                    n += 1
                }
            }
        }
        print("\(n)/\(n) history deletion ownership assertions passed")
    }
}
