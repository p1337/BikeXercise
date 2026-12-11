import Foundation

/// Production-core integration: actual gear input -> load -> ACK ramp -> FTMS
/// bytes, plus the same indication, session and stop guards used by SensorHub.
/// This does not emulate CoreBluetooth or claim a native callback/hardware test.
@main
enum RoadTrainerSimulationIntegrationSelfTest {
    static var checks = 0
    static let ratios = [48.0, 40, 34, 28, 24, 21, 18, 15, 13, 11].map { 40 / $0 }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("Road simulation integration failed: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }

    static func main() throws {
        try simulationWithoutCadenceOrRanges()
        try actualGearInputToWire(grade: nil)
        try actualGearInputToWire(grade: 0.015)
        try routeAndDeviceBoundaries()
        try indicationAndOwnershipGuards()
        try terminalStopWithTargetInFlight()
        try rejectionAndAckProvenance()
        print("\(checks)/\(checks) road trainer simulation integration assertions passed")
    }

    static func simulationCapabilities() throws -> FTMSTargetCapabilities {
        // All measurement features are absent, including cadence. The ONLY
        // target capability is bit 13; no power, resistance or inclination mode.
        try FTMSControlCodec.targetCapabilities(Data([0, 0, 0, 0, 0, 0x20, 0, 0]))
    }

    static func encode(_ command: FTMSControlCommand,
                       capabilities: FTMSTargetCapabilities) throws -> Data {
        try FTMSControlCodec.encode(command, capabilities: capabilities,
                                    resistanceRange: nil, inclinationRange: nil,
                                    powerRange: nil)
    }

    static func load(ratio: Double, grade: Double?) throws -> RoadTrainerSimulationLoad.Output {
        try RoadTrainerSimulationLoad.output(grade: grade, gearRatio: ratio,
                                             minimumRatio: ratios.first!,
                                             maximumRatio: ratios.last!)
    }

    static func simulationWithoutCadenceOrRanges() throws {
        let capabilities = try simulationCapabilities()
        expect(capabilities.indoorBikeSimulation, "bit 13 enables simulation")
        expect(!capabilities.power && !capabilities.resistance && !capabilities.inclination,
               "simulation does not infer other control capabilities")
        let output = try load(ratio: ratios[4], grade: nil)
        expect(!output.gradeKnown, "missing route elevation remains explicitly unknown")
        expect(output.requestedGradePercent > 0,
               "a real gear still produces a load request without cadence, profile mass or DEM")
        let packet = try encode(.setSimulationGrade(1.25), capabilities: capabilities)
        expect(packet == Data([0x11, 0x00, 0x00, 0x7d, 0x00, 40, 51]),
               "range-free simulation has standard opcode, little-endian grade and existing coefficients")
        let neutral = try encode(.setSimulationGrade(0), capabilities: capabilities)
        expect(neutral == Data([0x11, 0, 0, 0, 0, 40, 51]),
               "neutral grade retains road coefficients; it is not represented as a stop")
        let control = try encode(.requestControl, capabilities: capabilities)
        let start = try encode(.startOrResume, capabilities: capabilities)
        expect(control == Data([0x00]) && start == Data([0x07]),
               "standard request-control and start commands need no power range")
        for unsupported in [FTMSControlCommand.setPower(50), .setResistance(1), .setInclination(1)] {
            do {
                _ = try encode(unsupported, capabilities: capabilities)
                expect(false, "missing target feature cannot be bypassed")
            } catch FTMSControlError.unsupported {
                expect(true, "unsupported target mode rejected")
            }
        }
        do {
            _ = try encode(.setSimulationGrade(1), capabilities: FTMSTargetCapabilities(power: true))
            expect(false, "ERG support is not simulation authorization")
        } catch FTMSControlError.unsupported {
            expect(true, "bit 13 is required even if ERG is advertised")
        }
    }

    /// Converge using only encoded-and-decoded wire values as acknowledged
    /// baselines. There is deliberately no substitute transport state machine.
    static func settle(_ desired: Double, ramp: inout RoadTrainerSimulationRamp,
                       now: inout TimeInterval,
                       capabilities: FTMSTargetCapabilities) throws -> Double {
        guard let goal = ramp.quantizedTarget(desired) else {
            preconditionFailure("Integration fixture must provide a valid load")
        }
        for _ in 0..<32 {
            if ramp.confirmedPercent == goal { return goal }
            now += 0.5
            guard let next = ramp.next(requestedPercent: desired, at: now),
                  let previous = ramp.confirmedPercent else {
                preconditionFailure("Acknowledged fresh ramp must progress")
            }
            expect(next <= previous || next - previous <= 0.250_000_001,
                   "a delayed frame cannot send an unbounded load increase")
            let request = FTMSControlCommand.setSimulationGrade(next)
            let packet = try encode(request, capabilities: capabilities)
            let bytes = Array(packet)
            let independentUnits = Int16(bitPattern: UInt16(bytes[3]) | UInt16(bytes[4]) << 8)
            expect(bytes.count == 7 && bytes[0] == 0x11,
                   "actual output is a simulation command, not a local-only gear update")
            expect(Int((next * 100).rounded()) == Int(independentUnits),
                   "the actual encoded grade matches the legal ramp target")
            let wire = try FTMSControlCodec.wireCommand(request, payload: packet)
            guard case let .setSimulationGrade(acknowledged) = wire else {
                preconditionFailure("The acknowledged mode must remain simulation")
            }
            expect(ramp.confirm(percent: acknowledged, at: now),
                   "the actual wire grade becomes the next baseline")
        }
        preconditionFailure("Bounded simulation ramp did not reach its target")
    }

    static func actualGearInputToWire(grade: Double?) throws {
        let capabilities = try simulationCapabilities()
        var gears = try IndoorGearControl(ratios: ratios, selectedGear: 5)
        var ramp = RoadTrainerSimulationRamp()
        expect(ramp.next(requestedPercent: 6, at: 1) == nil,
               "no load increase before any acknowledged neutral baseline")
        expect(ramp.confirm(percent: 0, at: 0), "neutral wire baseline accepted")
        var now = 0.0
        let original = try load(ratio: gears.ratio, grade: grade)
        let before = try settle(original.requestedGradePercent, ramp: &ramp,
                                now: &now, capabilities: capabilities)
        let up = gears.handle(source: "click-plus", direction: .up, at: now + 0.1)
        expect(up?.toGear == 6, "real Click input engine selects next tooth ratio")
        _ = gears.handle(source: "click-plus", direction: nil, at: now + 0.2)
        let harder = try load(ratio: gears.ratio, grade: grade)
        let afterUp = try settle(harder.requestedGradePercent, ramp: &ramp,
                                 now: &now, capabilities: capabilities)
        expect(afterUp > before, "plus produces a larger encoded trainer grade on the same route")
        let down = gears.handle(source: "click-minus", direction: .down, at: now + 0.1)
        expect(down?.toGear == 5, "minus returns to original tooth ratio")
        _ = gears.handle(source: "click-minus", direction: nil, at: now + 0.2)
        let easier = try load(ratio: gears.ratio, grade: grade)
        let afterDown = try settle(easier.requestedGradePercent, ramp: &ramp,
                                   now: &now, capabilities: capabilities)
        expect(afterDown == before && afterDown < afterUp,
               "minus lowers the actual wire load without requiring a changed route or cadence")
        expect(easier.gradeKnown == (grade != nil), "gear changes preserve unknown-height provenance")
        gears.cancelAll()
        expect(gears.poll(at: now + 60) == nil, "ended input session cannot replay held shifts")
    }

    static func routeAndDeviceBoundaries() throws {
        let capabilities = try simulationCapabilities()
        let noHeight = try load(ratio: ratios[4], grade: nil)
        let flat = try load(ratio: ratios[4], grade: 0)
        let uphill = try load(ratio: ratios[4], grade: 0.02)
        expect(noHeight.requestedGradePercent == flat.requestedGradePercent,
               "unknown height uses gear load without inventing route slope")
        expect(!noHeight.gradeKnown && flat.gradeKnown, "unknown and confirmed flat remain distinct")
        expect(uphill.requestedGradePercent > flat.requestedGradePercent,
               "known ascent adds real route demand to the same gear")
        let steep = try load(ratio: ratios.last!, grade: 0.25)
        let descent = try load(ratio: ratios.first!, grade: -0.06)
        expect(steep.gradeLimited && steep.requestedGradePercent == 6,
               "D100 route-plus-gear command cannot exceed the 6 percent model ceiling")
        expect(descent.gradeLimited && descent.requestedGradePercent == 0,
               "unverified negative physical grade is not sent")
        let ceiling = try encode(.setSimulationGrade(steep.requestedGradePercent), capabilities: capabilities)
        expect(Array(ceiling)[3...4] == [0x58, 0x02], "6 percent encodes as 600 little-endian wire units")
    }

    static func indicationAndOwnershipGuards() throws {
        final class CharacteristicIdentity {}
        let first = CharacteristicIdentity(), replacement = CharacteristicIdentity()
        let firstID = ObjectIdentifier(first), replacementID = ObjectIdentifier(replacement)
        var indications = FTMSIndicationGate()
        indications.install(firstID)
        expect(!indications.ready(firstID, writable: true, indicatable: true, notifying: true),
               "a notifying characteristic alone does not confirm its subscription")
        expect(!indications.receive(replacementID, subscribed: true), "foreign indication callback ignored")
        expect(indications.receive(firstID, subscribed: true), "current subscription callback accepted")
        expect(indications.ready(firstID, writable: true, indicatable: true, notifying: true),
               "all real transport properties and subscription confirmation enable commands")
        indications.install(replacementID)
        expect(!indications.ready(firstID, writable: true, indicatable: true, notifying: true),
               "old characteristic cannot retain the control lease after reconnect")
        expect(!indications.receive(firstID, subscribed: true), "late old callback cannot authorize replacement")

        let session = UUID(), trainer = UUID()
        var ownership = WorkoutTrainerOwnership()
        expect(ownership.reserve(session: session, trainer: trainer), "road handshake reserves central ownership")
        expect(!ownership.reserve(session: UUID(), trainer: trainer), "a concurrent session cannot steal trainer")
        expect(!ownership.permitsTarget(session: UUID(), trainer: trainer, target: .init(step: 0, watts: 50)),
               "an unrelated ERG workout cannot interleave with a simulation reservation")
        let rejected = try FTMSControlCodec.response(Data([0x80, 0x00, 0x05]))
        expect(rejected.requestOpcode == 0 && rejected.result == .controlNotPermitted,
               "Request Control refusal is decoded as refusal")
        expect(ownership.cancelReservation(session: session, trainer: trainer),
               "rejected pre-start control request can release its reservation without claiming a stop")
        expect(ownership.session == nil, "failed pre-start attempt leaves no orphan owner")
    }

    static func terminalStopWithTargetInFlight() throws {
        let capabilities = try simulationCapabilities()
        let trainer = UUID(), session = UUID()
        var ownership = WorkoutTrainerOwnership()
        var stop = TrainerStopGate()
        expect(ownership.reserve(session: session, trainer: trainer), "simulation session reserved")
        _ = try encode(.setSimulationGrade(1), capabilities: capabilities)
        expect(ownership.requestTerminalStop(session: session) == trainer, "stop stays bound to original trainer")
        expect(stop.requestStop(connected: true, hasControl: true, pending: true, pendingIsStop: false) == .none,
               "stop waits for the current single FTMS procedure")
        expect(!stop.permitsOrdinaryCommands, "no new load can pass the stop gate")
        expect(!ownership.cancelReservation(session: session, trainer: trainer),
               "an active terminal session cannot use pre-start cancellation")
        expect(!ownership.release(trainer: trainer, stopConfirmed: false), "unconfirmed stop cannot release ownership")
        expect(stop.procedureCompleted(wasStop: false, succeeded: true, connected: true, hasControl: true) == .sendStop,
               "a late target completion leads directly to stop, never another load")
        let packet = try encode(.stop, capabilities: capabilities)
        expect(packet == Data([0x08, 0x01]), "terminal command is standard FTMS stop")
        let response = try FTMSControlCodec.response(Data([0x80, 0x08, 0x01]))
        expect(response.requestOpcode == 0x08 && response.result == .success, "stop indication is correlated by opcode")
        _ = stop.procedureCompleted(wasStop: true, succeeded: true, connected: true, hasControl: true)
        expect(stop.state == .confirmed, "successful stop completes stop gate")
        expect(ownership.release(trainer: trainer, stopConfirmed: true), "confirmed terminal stop releases road ownership")
        expect(!stop.beginNewSession(explicit: false, connected: true, noPending: true),
               "stop does not silently restart on returning telemetry")
    }

    static func rejectionAndAckProvenance() throws {
        var ramp = RoadTrainerSimulationRamp()
        expect(ramp.confirm(percent: 1.15, at: 10), "binary-sensitive 1.15 percent is a legal exact wire baseline")
        let before = ramp.confirmedPercent
        let denied = try FTMSControlCodec.response(Data([0x80, 0x11, 0x02]))
        expect(denied.requestOpcode == 0x11 && denied.result == .opcodeNotSupported,
               "firmware refusal of simulation is surfaced, not changed into success")
        expect(ramp.confirmedPercent == before, "decoding a rejected response does not itself confirm a target")
        expect(!ramp.confirm(percent: 1.151, at: 11), "unencoded fractional grades cannot become ACK baselines")
        expect(!ramp.confirm(percent: 6.01, at: 11), "above-model-limit ACK rejected")
        expect(!ramp.confirm(percent: 1, at: 9), "late older ACK cannot rewind the ramp clock")
        expect(ramp.next(requestedPercent: 6, at: 13) == before,
               "stale acknowledgement allows refresh but no upward load jump")
        expect(ramp.next(requestedPercent: 0, at: 13) == 0, "stale baseline still permits reducing load")
        // Ordinary machine Stop/Pause is terminal for the ride, but not a
        // transport failure: retain the matching procedure until its response.
        // SensorHubFTMSHarness independently exercises the actual adapter.
        for status in [FTMSMachineStatus.stopped, .paused] {
            expect(!FTMSStatusSafetyPolicy.invalidatesPending(.setSimulationGrade(2), on: status),
                   "ordinary terminal status must preserve the matching in-flight token")
            var terminalGate = TrainerStopGate()
            expect(terminalGate.requestStop(connected: true, hasControl: true,
                                            pending: true, pendingIsStop: false) == .none,
                   "terminal status cannot issue concurrent Stop")
            expect(terminalGate.state == .waitingForPrevious && !terminalGate.permitsOrdinaryCommands,
                   "terminal status forbids further ordinary commands")
            expect(terminalGate.procedureCompleted(wasStop: false, succeeded: true,
                                                   connected: true, hasControl: true) == .sendStop,
                   "matching target response dispatches only terminal Stop")
            expect(terminalGate.state == .waitingForStop && !terminalGate.permitsOrdinaryCommands,
                   "late target response cannot resume the ride")
            expect(terminalGate.procedureCompleted(wasStop: true, succeeded: true,
                                                   connected: true, hasControl: true) == .none,
                   "matching Stop response finishes serialized drain")
            expect(terminalGate.state == .confirmed &&
                   !terminalGate.beginNewSession(explicit: false, connected: true, noPending: true),
                   "confirmed Stop cannot restart without explicit user action")
            var lost = TrainerStopGate()
            _ = lost.requestStop(connected: true, hasControl: true,
                                 pending: true, pendingIsStop: false)
            expect(lost.transportUncertain() == .adviseManualStop && lost.state == .manualRequired &&
                   !lost.permitsOrdinaryCommands,
                   "missing target response requires manual stop, not new load")
        }
        for status in [FTMSMachineStatus.reset, .safetyStop] {
            expect(FTMSStatusSafetyPolicy.invalidatesPending(.setSimulationGrade(2), on: status),
                   "reset or safety stop invalidates in-flight simulation completion")
        }
        let accepted = FTMSConfirmedTargets.accepting(.setSimulationGrade(1.15))
        expect(accepted.grade == 1.15 && accepted.power == nil, "simulation ACK is not mislabeled as watts")
        let cleared = FTMSConfirmedTargets.accepting(.stop)
        expect(cleared.grade == nil && cleared.power == nil, "stop clears stale target-mode evidence")
        do {
            _ = try FTMSControlCodec.response(Data([0x80, 0x11]))
            expect(false, "truncated success cannot be accepted")
        } catch FTMSControlError.truncated {
            expect(true, "truncated response rejected")
        }
    }
}
