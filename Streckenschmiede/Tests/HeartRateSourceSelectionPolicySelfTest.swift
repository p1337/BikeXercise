import Foundation

@main
struct HeartRateSourceSelectionPolicySelfTest {
    static var assertions = 0
    static let now = Date(timeIntervalSince1970: 10_000)
    static let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        guard condition() else { fatalError(message) }
    }

    static func candidate(_ id: UUID, age: Double, connected: Bool = true,
                          value: Double = 100, transport: VitalTransport = .bluetooth,
                          metric: VitalMetric = .heartRate) -> BluetoothHeartRateCandidate {
        let date = now.addingTimeInterval(-age)
        return BluetoothHeartRateCandidate(deviceID: id, isConnected: connected,
            reading: VitalReading(metric: metric, value: value,
                startDate: date, endDate: date, receivedAt: now,
                sourceID: id.uuidString, sourceName: "Test sensor", transport: transport))
    }

    static func selected(_ candidates: [BluetoothHeartRateCandidate], preferred: UUID? = nil) -> String? {
        HeartRateSourceSelectionPolicy.bluetoothReading(from: candidates,
            preferredDeviceID: preferred, at: now)?.sourceID
    }

    static func main() {
        let newer = candidate(second, age: 1)
        let preferred = candidate(first, age: 2)
        expect(selected([newer, preferred], preferred: first) == first.uuidString,
               "a valid preferred source wins over the newest sample")
        expect(selected([newer, preferred]) == second.uuidString,
               "automatic BLE selection uses the newest valid sample")
        expect(selected([newer, candidate(first, age: 5.01)], preferred: first) == second.uuidString,
               "connected but stale preferred sensor cannot hide a fresh replacement")
        expect(selected([newer, candidate(first, age: 2, connected: false)], preferred: first) == second.uuidString,
               "disconnected preferred source cannot hide a fresh replacement")
        expect(selected([newer, candidate(first, age: 2, value: 0)], preferred: first) == second.uuidString,
               "invalid preferred pulse cannot hide a fresh replacement")
        expect(selected([newer], preferred: first) == second.uuidString,
               "missing preferred device leaves a fresh alternative")
        expect(selected([candidate(first, age: 5.001)]) == nil, "samples older than five seconds expire")
        expect(selected([candidate(first, age: 5)]) == first.uuidString, "five-second boundary is inclusive")
        expect(selected([candidate(first, age: -1.01)]) == nil, "future sample beyond receive-order tolerance rejected")
        expect(selected([candidate(first, age: 1, transport: .health)]) == nil,
               "Health source cannot masquerade as a connected Bluetooth source")
        expect(selected([candidate(first, age: 1, value: 98, metric: .oxygenSaturation)]) == nil,
               "oxygen value cannot become pulse")
        expect(selected([candidate(second, age: 1), candidate(first, age: 1)]) == first.uuidString,
               "equal-time sources have deterministic device ordering")
        expect(selected([]) == nil, "no candidate produces no reading")
        expect(selected([candidate(first, age: 1, connected: false)]) == nil,
               "disconnect discards even a very recent value")
        expect(selected([candidate(first, age: 1, value: .nan)]) == nil, "NaN pulse rejected")
        expect(selected([candidate(first, age: 1, value: .infinity)]) == nil, "infinite pulse rejected")
        expect(selected([candidate(first, age: 1, value: 251)]) == nil, "out-of-range pulse rejected")

        expect(HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: 20, contactDetected: true), "lower valid pulse boundary accepted")
        expect(HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: 250, contactDetected: true), "upper valid pulse boundary accepted")
        expect(HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: 100, contactDetected: nil), "sensor without contact feature remains usable")
        expect(!HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: 100, contactDetected: false), "explicit loss of skin contact rejected")
        expect(!HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: 19, contactDetected: true), "below-range pulse rejected before publishing")
        expect(!HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: 251, contactDetected: true), "above-range pulse rejected before publishing")
        expect(!HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: 65535, contactDetected: nil), "unsigned sensor sentinel rejected")
        print("HeartRateSourceSelectionPolicySelfTest: \(assertions) assertions passed")
    }
}
