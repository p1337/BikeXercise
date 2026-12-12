import Foundation

enum VitalMetric: String, CaseIterable, Hashable {
    case heartRate
    case oxygenSaturation
}

enum VitalTransport: String, Equatable {
    case bluetooth
    case health
    case watch

    var title: String {
        switch self {
        case .bluetooth: return "Bluetooth"
        case .health: return "Apple Health"
        case .watch: return "Apple Watch live"
        }
    }
}

enum HeartRateSourceMode: String, CaseIterable, Identifiable, Hashable {
    case automatic
    case bluetooth
    case health
    case watch

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Automatisch"
        case .bluetooth: return "Nur Bluetooth"
        case .health: return "Nur Apple Health"
        case .watch: return "Nur Apple Watch live"
        }
    }
}

/// A value with its original measurement interval and provenance. SpO2 values
/// use display percent (98 means 98%), never HealthKit's 0...1 fraction. A query
/// or refresh may change receivedAt, but must never re-date startDate/endDate.
struct VitalReading: Equatable, Identifiable {
    let id: UUID
    let metric: VitalMetric
    let value: Double
    let startDate: Date
    let endDate: Date
    let receivedAt: Date
    let sourceID: String
    let sourceName: String
    let deviceName: String?
    let transport: VitalTransport
    let isUserEntered: Bool
    let isAggregate: Bool

    init(id: UUID = UUID(), metric: VitalMetric, value: Double,
         startDate: Date, endDate: Date, receivedAt: Date,
         sourceID: String, sourceName: String, deviceName: String? = nil,
         transport: VitalTransport, isUserEntered: Bool = false,
         isAggregate: Bool = false) {
        self.id = id
        self.metric = metric
        self.value = value
        self.startDate = startDate
        self.endDate = endDate
        self.receivedAt = receivedAt
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.deviceName = deviceName
        self.transport = transport
        self.isUserEntered = isUserEntered
        self.isAggregate = isAggregate
    }
}

enum VitalReadingPolicy {
    // Software freshness policy shared by display and recording, not a promise
    // about a ring's or Apple's sensor/synchronization rate.
    static let liveHeartRateMaximumAge: TimeInterval = 5
    static let liveHeartRateMaximumDuration: TimeInterval = 5
    static let futureTolerance: TimeInterval = 1

    static func isValid(_ reading: VitalReading) -> Bool {
        guard reading.value.isFinite,
              reading.startDate.timeIntervalSince1970.isFinite,
              reading.endDate.timeIntervalSince1970.isFinite,
              reading.receivedAt.timeIntervalSince1970.isFinite,
              reading.endDate >= reading.startDate,
              reading.endDate.timeIntervalSince(reading.receivedAt) <= futureTolerance,
              !reading.sourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !reading.sourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch reading.metric {
        case .heartRate: return (20...250).contains(reading.value)
        case .oxygenSaturation: return reading.value > 0 && reading.value <= 100
        }
    }

    static func liveHeartRate(_ reading: VitalReading?, at now: Date) -> VitalReading? {
        guard let reading, reading.metric == .heartRate, isValid(reading),
              now.timeIntervalSince1970.isFinite,
              !reading.isUserEntered, !reading.isAggregate,
              reading.endDate.timeIntervalSince(reading.startDate) <= liveHeartRateMaximumDuration else { return nil }
        let age = now.timeIntervalSince(reading.endDate)
        let receiveAge = now.timeIntervalSince(reading.receivedAt)
        guard age >= -futureTolerance, age <= liveHeartRateMaximumAge,
              receiveAge >= -futureTolerance else { return nil }
        return reading
    }

    /// Explicit transport modes never silently select the other transport.
    /// Automatic prefers fresh direct BLE, then the active Watch session,
    /// then a fresh stored Health sample. Explicit modes never cross sources.
    static func selectHeartRate(bluetooth: VitalReading?, health: VitalReading?,
                                watch: VitalReading? = nil, mode: HeartRateSourceMode, at now: Date) -> VitalReading? {
        let ble = bluetooth?.transport == .bluetooth ? liveHeartRate(bluetooth, at: now) : nil
        let saved = health?.transport == .health ? liveHeartRate(health, at: now) : nil
        let streamed = watch?.transport == .watch ? liveHeartRate(watch, at: now) : nil
        switch mode {
        case .automatic: return ble ?? streamed ?? saved
        case .bluetooth: return ble
        case .health: return saved
        case .watch: return streamed
        }
    }

    /// Select a last measurement for a clearly dated history/status display.
    /// This does not confer live eligibility; callers must use liveHeartRate.
    static func latest(_ readings: [VitalReading], metric: VitalMetric, at now: Date) -> VitalReading? {
        guard now.timeIntervalSince1970.isFinite else { return nil }
        return readings.filter {
            $0.metric == metric && isValid($0) &&
                $0.endDate.timeIntervalSince(now) <= futureTolerance
        }.sorted {
            if $0.endDate != $1.endDate { return $0.endDate > $1.endDate }
            if $0.sourceID != $1.sourceID { return $0.sourceID < $1.sourceID }
            return $0.id.uuidString < $1.id.uuidString
        }.first
    }

    static func latestLiveHeartRate(_ readings: [VitalReading], at now: Date) -> VitalReading? {
        latest(readings.compactMap { liveHeartRate($0, at: now) }, metric: .heartRate, at: now)
    }

    /// A limited descending query may cut through its oldest timestamp group.
    /// Exclude that whole group before later filtering manual/aggregate values;
    /// otherwise filtering can promote an incomplete group to "latest live".
    static func completeTimestampGroups(_ readings: [VitalReading], receivedCount: Int,
                                        limit: Int, oldestReturnedEndDate: Date?) -> [VitalReading] {
        guard receivedCount >= 0, limit > 0 else { return [] }
        guard receivedCount >= limit else { return readings }
        guard let oldestReturnedEndDate,
              oldestReturnedEndDate.timeIntervalSince1970.isFinite else { return [] }
        return readings.filter { $0.endDate > oldestReturnedEndDate }
    }

    static func oxygenPercent(fromHealthFraction fraction: Double) -> Double? {
        guard fraction.isFinite, fraction > 0, fraction <= 1 else { return nil }
        return fraction * 100
    }
}
