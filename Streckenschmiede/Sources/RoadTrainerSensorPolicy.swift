import Foundation

/// Evidence of a stationary crank from real CSC/Cycling Power packets. This
/// never refreshes a measured positive cadence or bridges a receive gap.
struct RoadTrainerCrankEvidence {
    static let maximumPacketAge: TimeInterval = 2
    static let stationaryInterval: TimeInterval = 2

    private var count: UInt16?
    private var ticks: UInt16?
    private var receivedAt: TimeInterval?
    private var lastChangeAt: TimeInterval?
    private var repeated = false

    mutating func receive(count: UInt16, ticks: UInt16, at now: TimeInterval) {
        guard now.isFinite, now >= 0 else { self = Self(); return }
        guard let previousAt = receivedAt, now >= previousAt,
              now - previousAt <= Self.maximumPacketAge else {
            self.count = count
            self.ticks = ticks
            receivedAt = now
            lastChangeAt = now
            repeated = false
            return
        }
        if self.count == count && self.ticks == ticks {
            repeated = true
        } else {
            lastChangeAt = now
            repeated = false
        }
        self.count = count
        self.ticks = ticks
        receivedAt = now
    }

    /// Only zero can be derived. A cadence estimate is never invented from
    /// unchanged packets; a new turn requires the ordinary revolution tracker.
    func stationaryCadence(at now: TimeInterval) -> Double? {
        guard now.isFinite, repeated, let receivedAt, let lastChangeAt,
              now >= receivedAt, now - receivedAt <= Self.maximumPacketAge,
              now >= lastChangeAt, now - lastChangeAt >= Self.stationaryInterval else { return nil }
        return 0
    }
}
