import Foundation

/// A claim made at the explicit Outdoor bicycle start, never inferred from
/// speed, a GPX label, an imported workout or a later export preference.
/// It identifies the original recording intent; it is not a claim that GPS
/// alone proves the person's physical activity.
struct HealthRideActivityOrigin: Codable, Equatable {
    enum Kind: String, Codable { case explicitOutdoorCycling }
    enum Exclusion: String, Codable, Hashable {
        case automotive, softwareSimulation, testRecording, unknownInterruption
    }

    let version: Int
    let rideID: UUID
    let startedAt: Date
    let kind: Kind
    private(set) var exclusions: Set<Exclusion>

    static func explicitCycling(rideID: UUID, startedAt: Date,
                                physicalDevice: Bool = true) -> Self {
        Self(version: 1, rideID: rideID, startedAt: startedAt,
             kind: .explicitOutdoorCycling,
             exclusions: physicalDevice ? [] : [.testRecording])
    }

    mutating func exclude(_ reason: Exclusion) { exclusions.insert(reason) }

    func permits(rideID: UUID, startedAt: Date) -> Bool {
        guard version == 1, self.rideID == rideID, kind == .explicitOutdoorCycling,
              exclusions.isEmpty,
              self.startedAt.timeIntervalSince1970.isFinite,
              startedAt.timeIntervalSince1970.isFinite else { return false }
        // The authoritative active snapshot and archive use Unix milliseconds.
        // Accept their exact serialization roundtrip, not an arbitrary window.
        func archived(_ date: Date) -> Date {
            Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000) / 1000)
        }
        return archived(self.startedAt) == archived(startedAt)
    }
}
