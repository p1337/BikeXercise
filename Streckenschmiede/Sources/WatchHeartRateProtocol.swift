import Foundation

/// A session-scoped protocol sent only through HealthKit's paired companion
/// workout channel. No user identity, GPS, device identifier or Health archive.
enum WatchPulsePhase: String, Codable, Equatable {
    case starting, running, paused, ended, failed
    var isTerminal: Bool { self == .ended || self == .failed }
}

enum WatchPulseActivity: String, Codable, Hashable, CaseIterable, Identifiable {
    case indoorCycling, outdoorCycling
    var id: String { rawValue }
    var title: String { self == .indoorCycling ? "Indoor-Radfahrt" : "Outdoor-Radfahrt" }
}

struct WatchPulseMeasurement: Codable, Equatable {
    let id: UUID
    let bpm: Double
    let startDate: Date
    let endDate: Date

    func reading(sessionID: UUID, receivedAt: Date) -> VitalReading {
        VitalReading(id: id, metric: .heartRate, value: bpm, startDate: startDate,
            endDate: endDate, receivedAt: receivedAt,
            sourceID: "watch-workout-" + sessionID.uuidString,
            sourceName: "BikeXercise Watch", deviceName: "Apple Watch", transport: .watch)
    }
}

struct WatchPulsePacket: Codable, Equatable {
    let version: Int
    let challengeID: UUID
    let sessionID: UUID
    let sessionStartedAt: Date
    let activity: WatchPulseActivity
    let sequence: UInt64
    let phase: WatchPulsePhase
    let measurement: WatchPulseMeasurement?

    init(challengeID: UUID, sessionID: UUID, sessionStartedAt: Date,
         activity: WatchPulseActivity, sequence: UInt64, phase: WatchPulsePhase,
         measurement: WatchPulseMeasurement? = nil) {
        self.version = WatchPulseWire.version; self.challengeID = challengeID
        self.sessionID = sessionID; self.sessionStartedAt = sessionStartedAt
        self.activity = activity; self.sequence = sequence; self.phase = phase
        self.measurement = measurement
    }
}

struct WatchPulseControl: Codable, Equatable {
    enum Kind: String, Codable, Equatable { case handshake, stopAndDiscard }
    let version: Int
    let challengeID: UUID
    let sessionID: UUID?
    let kind: Kind

    init(challengeID: UUID, sessionID: UUID? = nil, kind: Kind) {
        self.version = WatchPulseWire.version; self.challengeID = challengeID
        self.sessionID = sessionID; self.kind = kind
    }
}

enum WatchPulseWire {
    static let version = 1
    static let maximumPacketBytes = 8_192
    static let maximumBatchCount = 64

    static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(value), !data.isEmpty,
              data.count <= maximumPacketBytes else { return nil }
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard !data.isEmpty, data.count <= maximumPacketBytes else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970
        return try? decoder.decode(type, from: data)
    }
}
