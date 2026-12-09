import Foundation
@main struct RiderHealthReadAdapterDisabledSelfTest {
    @MainActor static func main() async throws {
        let adapter = RiderHealthReadAdapter()
        precondition(!adapter.isAvailable)
        let wanted = RiderHealthPrefillPersistence.healthFields
        let snapshot = await adapter.read(fields: wanted, now: Date())
        precondition(snapshot.readings.isEmpty && snapshot.birth == nil && snapshot.failed == wanted)
        do { try await adapter.requestReadAccess(fields: wanted); preconditionFailure("permission succeeded without capability") }
        catch RiderHealthReadAdapter.ReadError.unavailable {}
        print("3/3 disabled HealthKit adapter assertions passed")
    }
}
