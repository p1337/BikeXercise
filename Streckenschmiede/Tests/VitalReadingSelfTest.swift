import Foundation

@main
enum VitalReadingSelfTest {
    static var checks = 0
    static let now = Date(timeIntervalSince1970: 1_700_000_000)

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
        checks += 1
    }

    static func reading(metric: VitalMetric = .heartRate, value: Double = 100,
                        age: TimeInterval = 0, duration: TimeInterval = 0,
                        receiveAge: TimeInterval = 0, source: String = "test.sensor",
                        name: String = "Test sensor", transport: VitalTransport = .bluetooth,
                        manual: Bool = false, aggregate: Bool = false,
                        id: UUID = UUID()) -> VitalReading {
        let end = now.addingTimeInterval(-age)
        return VitalReading(id: id, metric: metric, value: value,
            startDate: end.addingTimeInterval(-duration), endDate: end,
            receivedAt: now.addingTimeInterval(-receiveAge), sourceID: source,
            sourceName: name, transport: transport, isUserEntered: manual, isAggregate: aggregate)
    }

    static func main() {
        freshness()
        sourceSelection()
        validation()
        latestAndOxygen()
        print("\(checks)/\(checks) vital-reading assertions passed")
    }

    static func freshness() {
        expect(VitalReadingPolicy.liveHeartRate(nil, at: now) == nil, "missing value stays missing")
        for age in [0.0, 1, 4.999, 5] {
            let value = reading(age: age)
            expect(VitalReadingPolicy.liveHeartRate(value, at: now) == value, "inclusive measured-age boundary")
        }
        for age in [5.001, 60, 3_600, 86_400] {
            let old = reading(age: age, receiveAge: 0, transport: .health)
            expect(VitalReadingPolicy.isValid(old), "historical value can be valid history")
            expect(VitalReadingPolicy.liveHeartRate(old, at: now) == nil,
                   "fresh query cannot give old measurement a new time")
        }
        let actual = reading(age: 4, receiveAge: 1, transport: .health)
        expect(VitalReadingPolicy.liveHeartRate(actual, at: now) != nil, "recent Health sample eligible")
        expect(VitalReadingPolicy.liveHeartRate(actual, at: now.addingTimeInterval(2)) == nil,
               "same sample expires without a new callback")
        expect(VitalReadingPolicy.liveHeartRate(reading(age: -1), at: now) != nil,
               "bounded callback ordering tolerance")
        expect(VitalReadingPolicy.liveHeartRate(reading(age: -1.001), at: now) == nil,
               "future measurement rejected")
        expect(VitalReadingPolicy.liveHeartRate(reading(receiveAge: -1.001), at: now) == nil,
               "future receipt cannot create a usable reading")
        expect(VitalReadingPolicy.liveHeartRate(reading(duration: 5), at: now) != nil,
               "short measurement interval accepted")
        expect(VitalReadingPolicy.liveHeartRate(reading(duration: 5.001), at: now) == nil,
               "long average not labelled current")
        expect(VitalReadingPolicy.liveHeartRate(reading(manual: true), at: now) == nil,
               "manual entry is not current sensor telemetry")
        expect(VitalReadingPolicy.liveHeartRate(reading(aggregate: true), at: now) == nil,
               "condensed series is not an instantaneous reading")
        expect(VitalReadingPolicy.liveHeartRate(reading(metric: .oxygenSaturation, value: 98), at: now) == nil,
               "oxygen cannot become pulse")
    }

    static func sourceSelection() {
        let ble = reading(age: 2), health = reading(value: 120, age: 1, transport: .health)
        let oldBLE = reading(age: 6), oldHealth = reading(age: 6, transport: .health)
        func select(_ b: VitalReading?, _ h: VitalReading?, _ mode: HeartRateSourceMode) -> VitalReading? {
            VitalReadingPolicy.selectHeartRate(bluetooth: b, health: h, mode: mode, at: now)
        }
        expect(select(ble, health, .automatic) == ble, "auto prefers fresh direct BLE")
        expect(select(oldBLE, health, .automatic) == health, "auto falls back when BLE becomes stale")
        expect(select(ble, oldHealth, .automatic) == ble, "stale Health cannot override direct sensor")
        expect(select(oldBLE, oldHealth, .automatic) == nil, "both stale means no live measurement")
        expect(select(ble, health, .bluetooth) == ble, "explicit BLE selection")
        expect(select(oldBLE, health, .bluetooth) == nil, "forced BLE never silently selects Health")
        expect(select(ble, health, .health) == health, "explicit Health selection")
        expect(select(ble, oldHealth, .health) == nil, "forced Health never silently selects BLE")
        expect(select(health, ble, .automatic) == nil, "mislabeled transport slots rejected")
        expect(select(nil, nil, .automatic) == nil, "no invented zero for missing readings")
        let manual = reading(transport: .health, manual: true)
        expect(select(nil, manual, .automatic) == nil, "manual Health entry cannot fill missing BLE")
        expect(VitalReadingPolicy.latestLiveHeartRate([manual, health], at: now) == health,
               "newer manual entry cannot hide a still-fresh real Health source")
        let aggregate = reading(transport: .health, aggregate: true)
        expect(VitalReadingPolicy.latestLiveHeartRate([aggregate, health], at: now) == health,
               "newer aggregate cannot hide a still-fresh real source")
        expect(VitalReadingPolicy.latestLiveHeartRate([health], at: now.addingTimeInterval(5)) == nil,
               "candidate set respects the requested recording timestamp")
        let incomplete = VitalReadingPolicy.completeTimestampGroups([manual, health],
            receivedCount: 64, limit: 64, oldestReturnedEndDate: health.endDate)
        expect(incomplete == [manual], "bounded read excludes its incomplete older timestamp group")
        expect(VitalReadingPolicy.latestLiveHeartRate(incomplete, at: now) == nil,
               "filtering a newest manual entry cannot promote a truncated live-source group")
        let current = reading(age: 0.5, transport: .health)
        let complete = VitalReadingPolicy.completeTimestampGroups([manual, current, health],
            receivedCount: 64, limit: 64, oldestReturnedEndDate: health.endDate)
        expect(VitalReadingPolicy.latestLiveHeartRate(complete, at: now) == current,
               "newer complete live group remains available")
        expect(VitalReadingPolicy.completeTimestampGroups([health], receivedCount: 63,
            limit: 64, oldestReturnedEndDate: health.endDate) == [health],
               "untruncated query preserves its oldest group")
        expect(VitalReadingPolicy.completeTimestampGroups([health], receivedCount: 64,
            limit: 64, oldestReturnedEndDate: nil).isEmpty,
               "unknown truncation boundary is not assumed complete")
        expect(HeartRateSourceMode.allCases.count == 3, "all supported modes exposed")
        expect(Set(HeartRateSourceMode.allCases.map(\.id)).count == 3, "persistent identities unique")
        expect(HeartRateSourceMode.allCases.allSatisfy { !$0.title.isEmpty }, "picker has descriptive titles")
    }

    static func validation() {
        for value in [Double.nan, .infinity, -.infinity, 19.99, 250.01] {
            expect(!VitalReadingPolicy.isValid(reading(value: value)), "invalid pulse value rejected")
        }
        for value in [20.0, 100, 250] {
            expect(VitalReadingPolicy.isValid(reading(value: value)), "pulse range boundaries accepted")
        }
        expect(!VitalReadingPolicy.isValid(reading(duration: -1)), "reversed interval rejected")
        expect(!VitalReadingPolicy.isValid(reading(source: " \n")), "blank source identity rejected")
        expect(!VitalReadingPolicy.isValid(reading(name: "\t")), "blank source name rejected")
        let value = reading()
        for invalidDate in [Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: .infinity)] {
            let invalid = VitalReading(metric: .heartRate, value: 100,
                startDate: invalidDate, endDate: now, receivedAt: now,
                sourceID: "test", sourceName: "Test", transport: .health)
            expect(!VitalReadingPolicy.isValid(invalid), "nonfinite source interval rejected")
            expect(VitalReadingPolicy.liveHeartRate(value, at: invalidDate) == nil,
                   "nonfinite evaluation clock rejected")
        }
        let receivedBeforeMeasurement = reading(age: 0, receiveAge: 2)
        expect(!VitalReadingPolicy.isValid(receivedBeforeMeasurement), "receipt cannot precede original measurement")
    }

    static func latestAndOxygen() {
        let older = reading(age: 3_600, transport: .health)
        let newer = reading(age: 60, transport: .health)
        expect(VitalReadingPolicy.latest([older, newer], metric: .heartRate, at: now) == newer,
               "last reading display uses original measurement time")
        expect(VitalReadingPolicy.liveHeartRate(newer, at: now) == nil,
               "last reading display does not confer live eligibility")
        expect(VitalReadingPolicy.latest([], metric: .heartRate, at: now) == nil,
               "authoritative empty refresh clears historical result")
        let a = reading(source: "a", transport: .health)
        let b = reading(source: "b", transport: .health)
        expect(VitalReadingPolicy.latest([b, a], metric: .heartRate, at: now) == a,
               "same-time source tie resolved deterministically")
        expect(VitalReadingPolicy.latest([a, b], metric: .heartRate, at: now) == a,
               "query return order cannot switch source")
        expect(a.sourceName == "Test sensor" && a.endDate == now && a.transport == .health,
               "provenance and original time are retained")
        expect(VitalReadingPolicy.oxygenPercent(fromHealthFraction: 0.98) == 98,
               "HealthKit fractional oxygen becomes display percent")
        expect(VitalReadingPolicy.oxygenPercent(fromHealthFraction: 1) == 100,
               "oxygen upper boundary")
        expect(VitalReadingPolicy.oxygenPercent(fromHealthFraction: 0) == nil,
               "zero oxygen is not a usable saturation reading")
        for fraction in [-0.01, 0, 1.01, 98, Double.nan, .infinity] {
            expect(VitalReadingPolicy.oxygenPercent(fromHealthFraction: fraction) == nil,
                   "reject invalid or already-scaled Health fraction")
        }
        for percent in [-1.0, 0, 100.1, Double.nan, .infinity] {
            expect(!VitalReadingPolicy.isValid(reading(metric: .oxygenSaturation, value: percent)),
                   "invalid oxygen percent rejected")
        }
        let oxygen = reading(metric: .oxygenSaturation, value: 98, age: 3_600, transport: .health)
        expect(VitalReadingPolicy.latest([oxygen], metric: .oxygenSaturation, at: now) == oxygen,
               "older oxygen remains explicitly dated history")
        expect(VitalReadingPolicy.latest([oxygen], metric: .heartRate, at: now) == nil,
               "separate oxygen and pulse selection")
    }
}
