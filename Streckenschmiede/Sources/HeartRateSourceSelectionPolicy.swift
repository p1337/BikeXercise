import Foundation

struct BluetoothHeartRateCandidate {
    let deviceID: UUID
    let isConnected: Bool
    let reading: VitalReading
}

/// A preferred connection is not proof of a current pulse. Apply validity
/// and age before preference, and keep Health samples out of the BLE list.
enum HeartRateSourceSelectionPolicy {
    static func acceptsMeasurement(bpm: Int, contactDetected: Bool?) -> Bool {
        contactDetected != false && (20...250).contains(bpm)
    }

    static func bluetoothReading(from candidates: [BluetoothHeartRateCandidate],
                                 preferredDeviceID: UUID?, at date: Date) -> VitalReading? {
        let fresh = candidates.filter {
            $0.isConnected && $0.reading.transport == .bluetooth &&
                VitalReadingPolicy.liveHeartRate($0.reading, at: date) != nil
        }
        if let preferredDeviceID,
           let preferred = fresh.first(where: { $0.deviceID == preferredDeviceID }) {
            return preferred.reading
        }
        return fresh.sorted {
            if $0.reading.endDate != $1.reading.endDate { return $0.reading.endDate > $1.reading.endDate }
            return $0.deviceID.uuidString < $1.deviceID.uuidString
        }.first?.reading
    }
}
