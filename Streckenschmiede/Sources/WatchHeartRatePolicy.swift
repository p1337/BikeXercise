import Foundation

/// The real iPhone receiver uses this state machine. A new mirrored object
/// gets a new connection/challenge; queued packets from an older object or
/// handshake cannot lend it a pulse. Nothing is persisted or re-dated.
struct WatchHeartRatePolicy {
    private(set) var connectionID: UUID?
    private(set) var challengeID: UUID?
    private(set) var sessionID: UUID?
    private(set) var sessionStartedAt: Date?
    private(set) var activity: WatchPulseActivity?
    private(set) var phase: WatchPulsePhase?
    private(set) var lastSequence: UInt64?
    private(set) var latestReading: VitalReading?
    private var receivedUptime: TimeInterval?
    // Keep the measurement floor through pause/reconnect. Clearing the live
    // display must not give a duplicated sample a new receipt timestamp.
    private var measurementRecord: (reading: VitalReading, uptime: TimeInterval)?
    private var retiredSessions: [UUID] = []

    mutating func beginConnection(_ id: UUID, challenge: UUID) {
        connectionID = id; challengeID = challenge
        sessionID = nil; sessionStartedAt = nil; activity = nil
        phase = nil; lastSequence = nil; clearReading()
    }

    mutating func disconnect(_ id: UUID) {
        guard id == connectionID else { return }
        connectionID = nil; challengeID = nil; clearReading()
    }

    mutating func endConnection(_ id: UUID, failed: Bool = false) {
        guard id == connectionID else { return }
        if let sessionID { retire(sessionID) }
        phase = failed ? .failed : .ended
        connectionID = nil; challengeID = nil; clearReading()
    }

    mutating func clearReading() { latestReading = nil; receivedUptime = nil }

    @discardableResult
    mutating func receive(_ data: Data, on connection: UUID, at now: Date, uptime: TimeInterval) -> Bool {
        guard let packet = WatchPulseWire.decode(WatchPulsePacket.self, from: data) else { return false }
        return receive(packet, on: connection, at: now, uptime: uptime)
    }

    @discardableResult
    mutating func receive(_ packet: WatchPulsePacket, on connection: UUID,
                          at now: Date, uptime: TimeInterval) -> Bool {
        guard connection == connectionID, packet.challengeID == challengeID,
              packet.version == WatchPulseWire.version,
              now.timeIntervalSince1970.isFinite, uptime.isFinite, uptime >= 0,
              packet.sessionStartedAt.timeIntervalSince1970.isFinite,
              packet.sessionStartedAt.timeIntervalSince1970 >= 0,
              packet.sessionStartedAt.timeIntervalSince(now) <= VitalReadingPolicy.futureTolerance,
              !retiredSessions.contains(packet.sessionID), phase?.isTerminal != true,
              sessionID == nil || sessionID == packet.sessionID,
              sessionStartedAt == nil || sessionStartedAt == packet.sessionStartedAt,
              activity == nil || activity == packet.activity,
              lastSequence.map({ packet.sequence > $0 }) ?? true,
              packet.phase == .running || packet.measurement == nil else { return false }

        var reading: VitalReading?
        var readingUptime: TimeInterval?
        if let measurement = packet.measurement {
            let candidate = measurement.reading(sessionID: packet.sessionID, receivedAt: now)
            guard VitalReadingPolicy.isValid(candidate),
                  measurement.startDate >= packet.sessionStartedAt,
                  measurement.endDate.timeIntervalSince(measurement.startDate) <= VitalReadingPolicy.liveHeartRateMaximumDuration else { return false }
            if let record = measurementRecord, record.reading.sourceID == candidate.sourceID {
                let previous = record.reading
                guard candidate.endDate >= previous.endDate else { return false }
                if candidate.id == previous.id || candidate.endDate == previous.endDate {
                    guard candidate.value == previous.value, candidate.startDate == previous.startDate,
                          candidate.endDate == previous.endDate else { return false }
                    reading = previous; readingUptime = record.uptime
                } else { reading = candidate; readingUptime = uptime }
            } else { reading = candidate; readingUptime = uptime }
        }
        sessionID = packet.sessionID; sessionStartedAt = packet.sessionStartedAt
        activity = packet.activity; lastSequence = packet.sequence; phase = packet.phase
        if packet.phase == .running {
            if let reading, let readingUptime {
                latestReading = reading; receivedUptime = readingUptime
                measurementRecord = (reading, readingUptime)
            }
        } else { clearReading() }
        if packet.phase.isTerminal { retire(packet.sessionID) }
        return true
    }

    func liveHeartRate(at date: Date, uptime: TimeInterval) -> VitalReading? {
        guard connectionID != nil, phase == .running, let receivedUptime,
              uptime.isFinite, uptime >= receivedUptime,
              uptime - receivedUptime <= VitalReadingPolicy.liveHeartRateMaximumAge else { return nil }
        return VitalReadingPolicy.liveHeartRate(latestReading, at: date)
    }

    private mutating func retire(_ id: UUID) {
        guard !retiredSessions.contains(id) else { return }
        retiredSessions.append(id)
        if retiredSessions.count > 64 { retiredSessions.removeFirst(retiredSessions.count - 64) }
    }
}
