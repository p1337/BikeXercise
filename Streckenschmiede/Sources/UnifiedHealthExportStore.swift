import Foundation

/// Production checkpoint adapter. No external writes or scheduling are initiated here.
@MainActor struct UnifiedHealthExportStore: HealthExportDurableStore {
    func prepare(rideID: UUID, hasRoute: Bool) throws -> StoredHealthExportCheckpoint {
        try UnifiedRideStore.prepareHealthExportCheckpoint(rideID: rideID, hasRoute: hasRoute)
    }

    func advance(expected: StoredHealthExportCheckpoint, to next: HealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        try UnifiedRideStore.advanceHealthExportCheckpoint(expected: expected, to: next)
    }

    func resetDefinitelyNotSubmitted(expected: StoredHealthExportCheckpoint) throws -> StoredHealthExportCheckpoint? {
        try UnifiedRideStore.resetHealthExportDefinitelyNotSubmitted(expected: expected)
    }
}
