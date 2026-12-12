import Foundation

@main enum WatchHeartRatePolicySelfTest {
    static func main() throws {
        var assertions = 0
        func check(_ value: Bool, _ why: String) { precondition(value, why); assertions += 1 }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = now.addingTimeInterval(-60)
        let connection = UUID(), challenge = UUID(), owner = UUID()
        func sample(_ age: TimeInterval = 0, bpm: Double = 123, id: UUID = UUID(), duration: TimeInterval = 1) -> WatchPulseMeasurement {
            let end = now.addingTimeInterval(-age)
            return .init(id: id, bpm: bpm, startDate: end.addingTimeInterval(-duration), endDate: end)
        }
        let original = sample()
        func packet(_ sequence: UInt64, phase: WatchPulsePhase = .running,
                    measurement: WatchPulseMeasurement? = nil,
                    nonce: UUID? = nil, session: UUID? = nil, began: Date? = nil) -> WatchPulsePacket {
            .init(challengeID: nonce ?? challenge, sessionID: session ?? owner, sessionStartedAt: began ?? start,
                  activity: .indoorCycling, sequence: sequence, phase: phase,
                  measurement: phase == .running ? (measurement ?? original) : measurement)
        }
        var policy = WatchHeartRatePolicy()
        check(!policy.receive(packet(1), on: connection, at: now, uptime: 100), "no packet can create its own connection")
        policy.beginConnection(connection, challenge: challenge)
        check(!policy.receive(packet(1, nonce: UUID()), on: connection, at: now, uptime: 100), "unknown handshake cannot authorize a value")
        let wire = WatchPulseWire.encode(packet(1))!
        check(WatchPulseWire.decode(WatchPulsePacket.self, from: wire) == packet(1), "wire preserves source identity, original interval and actual value")
        check(policy.receive(wire, on: connection, at: now, uptime: 100), "fresh packet accepted on the established companion connection")
        let selected = policy.liveHeartRate(at: now, uptime: 100)!
        check(selected.value == original.bpm && selected.id == original.id && selected.endDate == original.endDate && selected.transport == .watch,
              "consumer receives the real Watch measurement, never a Bluetooth-labelled replacement")
        check(policy.liveHeartRate(at: now.addingTimeInterval(5), uptime: 105) != nil, "original five-second boundary remains usable")
        check(policy.liveHeartRate(at: now.addingTimeInterval(5.001), uptime: 105.001) == nil, "stale original value expires")
        check(policy.liveHeartRate(at: now, uptime: 106) == nil, "wall rollback cannot keep an old received pulse live")
        check(policy.liveHeartRate(at: now, uptime: 1) == nil, "uptime reset cannot promote a cached pulse")
        check(!policy.receive(packet(1), on: connection, at: now, uptime: 101), "duplicate sequence ignored")
        check(policy.receive(packet(2), on: connection, at: now, uptime: 104) &&
              policy.liveHeartRate(at: now, uptime: 106) == nil, "same measurement in a newer status cannot refresh its receipt age")
        var duplicatedStatistic = WatchHeartRatePolicy()
        duplicatedStatistic.beginConnection(connection, challenge: challenge)
        _ = duplicatedStatistic.receive(packet(1), on: connection, at: now, uptime: 100)
        check(duplicatedStatistic.receive(packet(2, measurement: sample()), on: connection, at: now, uptime: 104) &&
              duplicatedStatistic.latestReading?.id == original.id &&
              duplicatedStatistic.liveHeartRate(at: now, uptime: 106) == nil,
              "different UUID with the same original interval cannot refresh receipt time during clock rollback")
        check(!duplicatedStatistic.receive(packet(3, measurement: sample(bpm: 124)), on: connection, at: now, uptime: 104),
              "contradictory value at the same measurement end is rejected")
        let changedIdentity = sample(bpm: 124, id: original.id)
        check(!policy.receive(packet(3, measurement: changedIdentity), on: connection, at: now, uptime: 104),
              "one measurement ID cannot change its value")
        check(!policy.receive(packet(3, session: UUID()), on: connection, at: now, uptime: 104), "different workout cannot replace an established owner")
        check(!policy.receive(packet(3, began: start.addingTimeInterval(1)), on: connection, at: now, uptime: 104), "workout start cannot move within a session")
        check(!policy.receive(packet(3, measurement: sample(2)), on: connection, at: now, uptime: 104), "late measurement cannot move the visible pulse backwards")
        check(policy.receive(packet(3, phase: .paused, measurement: nil), on: connection, at: now, uptime: 104) &&
              policy.liveHeartRate(at: now, uptime: 104) == nil, "pause removes live pulse immediately")
        check(policy.receive(packet(4, measurement: sample()), on: connection, at: now, uptime: 105), "genuine subsequent running packet can resume")
        policy.disconnect(UUID())
        check(policy.liveHeartRate(at: now, uptime: 105) != nil, "a stale disconnect callback cannot close the current channel")
        policy.disconnect(connection)
        check(policy.liveHeartRate(at: now, uptime: 105) == nil, "current disconnect removes live pulse")
        let secondConnection = UUID(), secondChallenge = UUID()
        policy.beginConnection(secondConnection, challenge: secondChallenge)
        check(!policy.receive(packet(5), on: connection, at: now, uptime: 105), "old HKWorkoutSession callback cannot feed the new channel")
        check(!policy.receive(packet(5), on: secondConnection, at: now, uptime: 105), "old queued challenge cannot feed a reconnected mirrored object")
        check(policy.receive(packet(5, nonce: secondChallenge), on: secondConnection, at: now, uptime: 105), "fresh handshake can recover the same still-active workout")
        check(policy.receive(packet(6, phase: .ended, measurement: nil, nonce: secondChallenge), on: secondConnection, at: now, uptime: 106) &&
              policy.liveHeartRate(at: now, uptime: 106) == nil, "confirmed end removes live pulse")
        check(!policy.receive(packet(7, nonce: secondChallenge), on: secondConnection, at: now, uptime: 106), "higher sequence cannot resurrect an ended workout")
        policy.beginConnection(connection, challenge: challenge)
        check(!policy.receive(packet(8), on: connection, at: now, uptime: 107), "reconnect cannot resurrect a known ended identity")
        let newOwner = UUID()
        check(policy.receive(packet(1, session: newOwner), on: connection, at: now, uptime: 108), "a new explicitly started workout receives its own identity")
        policy.endConnection(connection, failed: true)
        check(policy.liveHeartRate(at: now, uptime: 108) == nil && policy.phase == .failed, "delegate failure closes the actual receiver state")

        var delayed = WatchHeartRatePolicy()
        delayed.beginConnection(connection, challenge: challenge)
        check(delayed.receive(packet(1, measurement: sample(30)), on: connection, at: now, uptime: 100) &&
              delayed.liveHeartRate(at: now, uptime: 100) == nil, "background backlog retains old time instead of becoming live on arrival")
        check(!delayed.receive(packet(2, measurement: sample(-2)), on: connection, at: now, uptime: 100), "future packet beyond tolerance rejected")
        check(!delayed.receive(packet(2, measurement: sample(duration: 6)), on: connection, at: now, uptime: 100), "long aggregate interval is not a live pulse")
        check(!delayed.receive(packet(2, measurement: sample(61)), on: connection, at: now, uptime: 100), "pre-session value cannot become this workout's pulse")
        check(!delayed.receive(packet(2, measurement: sample(bpm: .nan)), on: connection, at: now, uptime: 100), "NaN does not enter the real receiver")
        check(!delayed.receive(packet(2, measurement: sample(bpm: 251)), on: connection, at: now, uptime: 100), "invalid physiological sentinel rejected")
        check(!delayed.receive(Data(repeating: 0, count: WatchPulseWire.maximumPacketBytes + 1), on: connection, at: now, uptime: 100), "oversized packet is rejected before decoding")
        check(!delayed.receive(Data("malformed".utf8), on: connection, at: now, uptime: 100), "malformed data never provides a pulse")
        var malformedVersion = try JSONSerialization.jsonObject(with: wire) as! [String: Any]
        malformedVersion["version"] = 999
        check(!delayed.receive(try JSONSerialization.data(withJSONObject: malformedVersion), on: connection, at: now, uptime: 100), "unknown wire version fails closed")

        let watch = original.reading(sessionID: owner, receivedAt: now)
        func reading(_ transport: VitalTransport) -> VitalReading {
            .init(metric: .heartRate, value: 100, startDate: now, endDate: now,
                  receivedAt: now, sourceID: transport.rawValue, sourceName: transport.title, transport: transport)
        }
        let ble = reading(.bluetooth), health = reading(.health)
        check(VitalReadingPolicy.selectHeartRate(bluetooth: ble, health: health, watch: watch, mode: .automatic, at: now) == ble,
              "existing fresh Bluetooth priority remains unchanged")
        check(VitalReadingPolicy.selectHeartRate(bluetooth: nil, health: health, watch: watch, mode: .automatic, at: now) == watch,
              "direct live Watch precedes a stored Health sample")
        check(VitalReadingPolicy.selectHeartRate(bluetooth: ble, health: health, watch: watch, mode: .watch, at: now) == watch,
              "explicit Watch mode selects only Watch")
        check(VitalReadingPolicy.selectHeartRate(bluetooth: ble, health: health, mode: .watch, at: now) == nil,
              "missing Watch never silently switches an explicit source")
        check(VitalReadingPolicy.selectHeartRate(bluetooth: nil, health: health, watch: watch, mode: .bluetooth, at: now) == nil,
              "Watch cannot bypass the Bluetooth-only source choice")
        print("\(assertions)/\(assertions) Watch pulse policy assertions passed using production wire, receiver and source selection")
    }
}
