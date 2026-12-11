import Foundation

private func ftmsExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("FTMS control test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum FTMSControlSelfTest {
    static func main() throws {
        let capabilities = try FTMSControlCodec.targetCapabilities(Data([
            0x00, 0x00, 0x00, 0x00,
            0x0E, 0x20, 0x00, 0x00
        ]))
        ftmsExpect(capabilities.inclination, "inclination capability")
        ftmsExpect(capabilities.resistance, "resistance capability")
        ftmsExpect(capabilities.power, "power capability")
        ftmsExpect(capabilities.indoorBikeSimulation, "simulation capability")

        let resistanceRange = try FTMSControlCodec.valueRange(
            Data([0x9C, 0xFF, 0xC8, 0x00, 0x05, 0x00]),
            resolution: 0.1
        )
        ftmsExpect(resistanceRange.minimum == -10, "resistance minimum")
        ftmsExpect(resistanceRange.maximum == 20, "resistance maximum")
        ftmsExpect(resistanceRange.increment == 0.5, "resistance increment")

        let powerRange = try FTMSControlCodec.valueRange(
            Data([0x32, 0x00, 0xE8, 0x03, 0x05, 0x00]),
            resolution: 1
        )
        let inclinationRange = resistanceRange

        let resistance = try FTMSControlCodec.encode(
            .setResistance(7.5),
            capabilities: capabilities,
            resistanceRange: resistanceRange,
            inclinationRange: inclinationRange,
            powerRange: powerRange
        )
        ftmsExpect(Array(resistance) == [0x04, 0x4B, 0x00], "resistance payload")

        let power = try FTMSControlCodec.encode(
            .setPower(253),
            capabilities: capabilities,
            resistanceRange: resistanceRange,
            inclinationRange: inclinationRange,
            powerRange: powerRange
        )
        ftmsExpect(Array(power) == [0x05, 0xFF, 0x00], "power quantization")

        let inclination = try FTMSControlCodec.encode(
            .setInclination(7.4),
            capabilities: capabilities,
            resistanceRange: resistanceRange,
            inclinationRange: inclinationRange,
            powerRange: powerRange
        )
        ftmsExpect(Array(inclination) == [0x03, 0x4B, 0x00], "inclination quantization")

        let simulation = try FTMSControlCodec.encode(
            .setSimulationGrade(6.25),
            capabilities: capabilities,
            resistanceRange: resistanceRange,
            inclinationRange: inclinationRange,
            powerRange: powerRange
        )
        ftmsExpect(
            Array(simulation) == [0x11, 0x00, 0x00, 0x71, 0x02, 40, 51],
            "simulation payload"
        )

        // A maximum that is not on the advertised increment grid must not
        // produce an unsupported target at the end of the range.
        let offGrid = FTMSValueRange(minimum: 52, maximum: 600, increment: 13)
        let legalMaximum = try offGrid.quantized(600)
        ftmsExpect(legalMaximum == 598, "off-grid maximum")
        for value in 52...600 {
            let q = try offGrid.quantized(Double(value))
            ftmsExpect(q <= 600 && (q - 52).truncatingRemainder(dividingBy: 13) == 0, "legal target grid")
        }
        let confirmedResistance = try FTMSControlCodec.wireCommand(.setResistance(7.5), payload: resistance)
        let confirmedPower = try FTMSControlCodec.wireCommand(.setPower(253), payload: power)
        let confirmedIncline = try FTMSControlCodec.wireCommand(.setInclination(7.4), payload: inclination)
        let confirmedSimulation = try FTMSControlCodec.wireCommand(.setSimulationGrade(6.254), payload: simulation)
        let negativeIncline = try FTMSControlCodec.wireCommand(.setInclination(-1.3), payload: Data([3, 241, 255]))
        ftmsExpect(confirmedResistance == .setResistance(7.5), "encoded resistance confirmation")
        ftmsExpect(confirmedPower == .setPower(255), "encoded power confirmation")
        ftmsExpect(confirmedIncline == .setInclination(7.5), "encoded incline confirmation")
        ftmsExpect(confirmedSimulation == .setSimulationGrade(6.25), "encoded simulation confirmation")
        ftmsExpect(negativeIncline == .setInclination(-1.5), "signed incline confirmation")
        let confirmedStop = try FTMSControlCodec.wireCommand(.stop, payload: Data([8, 1]))
        let confirmedPause = try FTMSControlCodec.wireCommand(.pause, payload: Data([8, 2]))
        ftmsExpect(confirmedStop == .stop && confirmedPause == .pause, "terminal commands unchanged")
        for invalid in [Double.nan, Double.infinity, -Double.infinity, 601] {
            do {
                _ = try offGrid.quantized(invalid)
                ftmsExpect(false, "invalid target")
            } catch FTMSControlError.outOfRange {}
        }
        for increment in [Double.nan, Double.infinity, -1] {
            do {
                _ = try FTMSValueRange(minimum: 0, maximum: 10, increment: increment).quantized(1)
                ftmsExpect(false, "invalid increment")
            } catch FTMSControlError.outOfRange {}
        }
        for invalid in [Data(), Data([4]), Data([5, 0, 0]), Data([4, 0, 0, 0])] {
            do {
                _ = try FTMSControlCodec.wireCommand(.setResistance(1), payload: invalid)
                ftmsExpect(false, "invalid encoded target")
            } catch FTMSControlError.invalidPacket {}
        }

        let response = try FTMSControlCodec.response(Data([0x80, 0x05, 0x01]))
        ftmsExpect(response == FTMSControlResponse(requestOpcode: 0x05, result: .success), "response")
        let controlLoss = try FTMSControlCodec.machineStatus(Data([0xFF]))
        let pause = try FTMSControlCodec.machineStatus(Data([0x02, 0x02]))
        ftmsExpect(controlLoss == .controlPermissionLost, "control loss")
        ftmsExpect(pause == .paused, "pause status")
        // FTMS 1.0.1 Table 4.16 defines only 0x01 Stop and 0x02 Pause.
        // Every reserved byte must remain unclassified, not manufacture a stop.
        for rawParameter in UInt8.min...UInt8.max {
            let status = try FTMSControlCodec.machineStatus(Data([0x02, rawParameter]))
            let expected: FTMSMachineStatus
            switch rawParameter {
            case 0x01: expected = .stopped
            case 0x02: expected = .paused
            default: expected = .other(0x02)
            }
            ftmsExpect(status == expected, "stop/pause parameter \(rawParameter)")
        }
        for truncated in [Data(), Data([0x02])] {
            do {
                _ = try FTMSControlCodec.machineStatus(truncated)
                ftmsExpect(false, "truncated machine status must fail")
            } catch FTMSControlError.truncated {
                // A missing parameter cannot establish a stop either.
            }
        }

        do {
            _ = try FTMSControlCodec.encode(
                .setSimulationGrade(25),
                capabilities: capabilities,
                resistanceRange: resistanceRange,
                inclinationRange: inclinationRange,
                powerRange: powerRange
            )
            ftmsExpect(false, "unsafe grade must fail")
        } catch FTMSControlError.outOfRange {
            // Expected.
        }

        do {
            _ = try FTMSControlCodec.response(Data([0x80, 0x05]))
            ftmsExpect(false, "truncated response must fail")
        } catch FTMSControlError.truncated {
            // Expected.
        }

        var stopGate = TrainerStopGate()
        ftmsExpect(stopGate.requestStop(connected: true, hasControl: true, pending: true, pendingIsStop: false) == .none, "queue stop")
        ftmsExpect(stopGate.state == .waitingForPrevious && !stopGate.permitsOrdinaryCommands, "lock ordinary writes")
        ftmsExpect(stopGate.procedureCompleted(wasStop: false, succeeded: true, connected: true, hasControl: true) == .sendStop, "send after prior response")
        ftmsExpect(stopGate.procedureCompleted(wasStop: true, succeeded: false, connected: true, hasControl: true) == .adviseManualStop, "stop rejection")
        ftmsExpect(!stopGate.beginNewSession(explicit: true, connected: true, noPending: true), "no unconfirmed restart")
        ftmsExpect(!stopGate.acknowledgeManualStop(explicit: true, transportReady: false), "quarantine")
        ftmsExpect(stopGate.acknowledgeManualStop(explicit: true, transportReady: true), "manual stop confirmed")
        ftmsExpect(!stopGate.permitsOrdinaryCommands, "manual acknowledgment not start")
        ftmsExpect(stopGate.beginNewSession(explicit: true, connected: true, noPending: true), "explicit restart")
        ftmsExpect(stopGate.requestStop(connected: true, hasControl: true, pending: false, pendingIsStop: false) == .sendStop, "immediate stop")
        ftmsExpect(stopGate.transportUncertain() == .adviseManualStop, "timeout manual stop")
        ftmsExpect(stopGate.procedureCompleted(wasStop: true, succeeded: true, connected: true, hasControl: true) == .none && stopGate.state == .manualRequired, "late response ignored")
        stopGate = TrainerStopGate()
        _ = stopGate.requestStop(connected: true, hasControl: true, pending: false, pendingIsStop: false)
        _ = stopGate.procedureCompleted(wasStop: true, succeeded: true, connected: true, hasControl: true)
        ftmsExpect(stopGate.requestStop(connected: true, hasControl: true, pending: false, pendingIsStop: false) == .sendStop, "explicit repeat stop after confirmation")

        // No flag alone grants control: it only permits waiting for an existing
        // Request Control. Absent/disconnected/terminal procedures cannot use it.
        for connected in [false, true] {
            for hasControl in [false, true] {
                for pending in [false, true] {
                    for pendingIsStop in [false, true] {
                        for pendingMayGrantControl in [false, true] {
                            var candidate = TrainerStopGate()
                            let action = candidate.requestStop(
                                connected: connected, hasControl: hasControl,
                                pending: pending, pendingIsStop: pendingIsStop,
                                pendingMayGrantControl: pendingMayGrantControl
                            )
                            let mayWait = pending && !pendingIsStop && pendingMayGrantControl
                            let permitted = connected && (hasControl || mayWait)
                            let expectedState: TrainerStopGate.State = !permitted ? .manualRequired
                                : pending && !pendingIsStop ? .waitingForPrevious : .waitingForStop
                            let expectedAction: TrainerStopGate.Action = !permitted ? .adviseManualStop
                                : pending ? .none : .sendStop
                            ftmsExpect(action == expectedAction, "stop request authorization matrix")
                            ftmsExpect(candidate.state == expectedState, "stop request serialization matrix")
                            ftmsExpect(!candidate.permitsOrdinaryCommands, "stop request always closes ordinary writes")
                        }
                    }
                }
            }
        }
        var noImplicitGrant = TrainerStopGate()
        ftmsExpect(noImplicitGrant.requestStop(connected: true, hasControl: false, pending: true,
            pendingIsStop: false) == .adviseManualStop, "default never assumes future control")

        // A terminal request during Request Control waits for the real ACK. The
        // adapter supplies the resulting control state, never the earlier hope.
        for connectedAtACK in [false, true] {
            for hasControlAtACK in [false, true] {
                for succeeded in [false, true] {
                    var acquiringControl = TrainerStopGate()
                    ftmsExpect(acquiringControl.requestStop(connected: true, hasControl: false,
                        pending: true, pendingIsStop: false, pendingMayGrantControl: true) == .none,
                        "request-control stop waits without sending")
                    ftmsExpect(acquiringControl.state == .waitingForPrevious,
                        "request-control token remains pending")
                    ftmsExpect(acquiringControl.requestStop(connected: true, hasControl: true,
                        pending: true, pendingIsStop: false) == .none,
                        "repeated stop does not bypass the pending ACK")
                    let action = acquiringControl.procedureCompleted(wasStop: false, succeeded: succeeded,
                        connected: connectedAtACK, hasControl: hasControlAtACK)
                    let canStop = connectedAtACK && hasControlAtACK
                    ftmsExpect(action == (canStop ? .sendStop : .adviseManualStop),
                        "matching ACK requires actual connected control")
                    ftmsExpect(acquiringControl.state == (canStop ? .waitingForStop : .manualRequired),
                        "rejected or lost control cannot send Stop")
                    ftmsExpect(!acquiringControl.permitsOrdinaryCommands,
                        "control ACK never resumes ordinary writes")
                    if canStop {
                        ftmsExpect(acquiringControl.procedureCompleted(wasStop: true, succeeded: true,
                            connected: true, hasControl: true) == .none,
                            "only the subsequent Stop response completes the drain")
                        ftmsExpect(acquiringControl.state == .confirmed,
                            "drained Request Control plus Stop is confirmed")
                        ftmsExpect(!acquiringControl.permitsOrdinaryCommands,
                            "confirmed Stop still requires a new explicit session")
                    }
                }
            }
        }
        var acquiringTimeout = TrainerStopGate()
        _ = acquiringTimeout.requestStop(connected: true, hasControl: false, pending: true,
            pendingIsStop: false, pendingMayGrantControl: true)
        ftmsExpect(acquiringTimeout.transportUncertain() == .adviseManualStop,
            "request-control timeout remains manual")
        ftmsExpect(acquiringTimeout.procedureCompleted(wasStop: false, succeeded: true,
            connected: true, hasControl: true) == .none && acquiringTimeout.state == .manualRequired,
            "late control ACK cannot revive a timed-out stop")
        let a = NSObject(), b = NSObject()
        let A = ObjectIdentifier(a), B = ObjectIdentifier(b)
        var gate = FTMSIndicationGate()
        func ready(_ token: ObjectIdentifier, _ w: Bool = true, _ i: Bool = true, _ n: Bool = true) -> Bool {
            gate.ready(token, writable: w, indicatable: i, notifying: n)
        }
        ftmsExpect(!ready(A), "no discovery")
        gate.install(A)
        ftmsExpect(!ready(A), "discovery not subscription")
        ftmsExpect(gate.receive(A, subscribed: true), "current callback")
        ftmsExpect(ready(A), "confirmed subscription")
        ftmsExpect(!ready(A, false), "no write")
        ftmsExpect(!ready(A, true, false), "no indicate")
        ftmsExpect(!ready(A, true, true, false), "not notifying")
        gate.install(A)
        ftmsExpect(ready(A), "repeat discovery same object")
        gate.install(B)
        ftmsExpect(!ready(B), "replacement invalidates")
        ftmsExpect(!gate.receive(A, subscribed: true) && !ready(B), "old success ignored")
        ftmsExpect(gate.receive(B, subscribed: true) && ready(B), "replacement confirmed")
        ftmsExpect(!gate.receive(A, subscribed: false) && ready(B), "old failure ignored")
        ftmsExpect(gate.receive(B, subscribed: false) && !ready(B), "current loss")
        gate.install(nil)
        ftmsExpect(!gate.receive(B, subscribed: true) && !ready(B), "disconnect")
        gate.install(B)
        ftmsExpect(!ready(B), "fresh discovery requires confirmation")

        let trainerA = UUID(), trainerB = UUID()
        var recovery = TrainerRecoveryGate()
        ftmsExpect(recovery.permitsSelection(trainerA) && recovery.permitsSelection(trainerB), "normal selection")
        recovery.record(trainerA)
        ftmsExpect(recovery.owner == trainerA, "fault owner")
        recovery.record(trainerB)
        ftmsExpect(recovery.owner == trainerA, "fault owner not replaced")
        ftmsExpect(recovery.permitsSelection(trainerA) && !recovery.permitsSelection(trainerB), "block foreign selection")
        ftmsExpect(!recovery.permitsReconnect(trainerB, quarantined: true, connected: true, assigned: true, pending: false), "wrong trainer")
        ftmsExpect(!recovery.permitsReconnect(trainerA, quarantined: false, connected: true, assigned: true, pending: false), "not quarantined")
        ftmsExpect(!recovery.permitsReconnect(trainerA, quarantined: true, connected: false, assigned: true, pending: false), "disconnected")
        ftmsExpect(!recovery.permitsReconnect(trainerA, quarantined: true, connected: true, assigned: false, pending: false), "unassigned")
        ftmsExpect(!recovery.permitsReconnect(trainerA, quarantined: true, connected: true, assigned: true, pending: true), "pending")
        ftmsExpect(recovery.permitsReconnect(trainerA, quarantined: true, connected: true, assigned: true, pending: false), "explicit reconnect available")
        ftmsExpect(!recovery.acknowledge(trainerB, transportReady: true), "wrong acknowledgment")
        ftmsExpect(!recovery.acknowledge(trainerA, transportReady: false), "not ready")
        ftmsExpect(recovery.owner == trainerA, "fault persists")
        ftmsExpect(recovery.acknowledge(trainerA, transportReady: true), "owner acknowledgment")
        ftmsExpect(recovery.owner == nil && recovery.permitsSelection(trainerB), "selection unlocked")

        // A workout's view may disappear before the pending ERG response.
        var ownership = WorkoutTrainerOwnership()
        let session = UUID(), otherSession = UUID(), write = UUID(), wrongWrite = UUID()
        let target = WorkoutTrainerOwnership.Target(step: 0, watts: 255)
        ftmsExpect(ownership.requestTerminalStop(session: session) == nil, "passive workout owns nothing")
        ftmsExpect(ownership.permitsTarget(session: session, trainer: trainerA, target: target), "initial target")
        ftmsExpect(ownership.accepted(session: session, trainer: trainerA, target: target, token: write), "bind accepted write")
        ftmsExpect(ownership.confirmed == nil, "write is not confirmation")
        ftmsExpect(!ownership.complete(trainer: trainerB, token: write, succeeded: true), "foreign trainer")
        ftmsExpect(!ownership.complete(trainer: trainerA, token: wrongWrite, succeeded: true), "wrong token")
        ftmsExpect(!ownership.permitsTarget(session: otherSession, trainer: trainerA, target: target), "foreign workout")
        ftmsExpect(ownership.requestTerminalStop(session: otherSession) == nil, "foreign stop")
        ftmsExpect(ownership.requestTerminalStop(session: session) == trainerA, "terminal stop owner")
        ftmsExpect(ownership.requestTerminalStop(session: session) == nil, "one-shot stop")
        ftmsExpect(!ownership.release(trainer: trainerA, stopConfirmed: true), "pending ERG prevents release")
        ftmsExpect(ownership.complete(trainer: trainerA, token: write, succeeded: true), "pending response received")
        ftmsExpect(ownership.confirmed == nil, "terminal response never reactivates target")
        ftmsExpect(!ownership.permitsTarget(session: session, trainer: trainerA, target: target), "no new ERG after terminal")
        ftmsExpect(!ownership.release(trainer: trainerB, stopConfirmed: true), "foreign stop confirmation")
        ftmsExpect(!ownership.release(trainer: trainerA, stopConfirmed: false), "unconfirmed stop")
        ftmsExpect(ownership.release(trainer: trainerA, stopConfirmed: true), "confirmed stop releases")
        ftmsExpect(ownership.accepted(session: session, trainer: trainerA, target: target, token: write), "new accepted target")
        ftmsExpect(ownership.complete(trainer: trainerA, token: write, succeeded: true), "confirmed ERG")
        ftmsExpect(ownership.confirmed == target, "actual quantized target")
        ftmsExpect(!ownership.permitsTarget(session: session, trainer: trainerA, target: target), "no duplicate target")
        ownership.transportLost(trainer: trainerB)
        ftmsExpect(!ownership.terminalRequested, "foreign loss ignored")
        ownership.transportLost(trainer: trainerA)
        ftmsExpect(ownership.terminalRequested && ownership.confirmed == nil, "transport loss latches stop")
        ftmsExpect(!ownership.permitsTarget(session: otherSession, trainer: trainerB, target: target), "foreign trainer blocked")
        ftmsExpect(ownership.release(trainer: trainerA, stopConfirmed: true), "explicit physical stop releases")
        let oldGeneration = UUID(), newGeneration = UUID()
        let authorization = WorkoutTrainerAuthorization(trainer: trainerA, generation: oldGeneration)
        ftmsExpect(authorization.permits(trainer: trainerA, generation: oldGeneration, ready: true), "authorized trainer")
        ftmsExpect(!authorization.permits(trainer: trainerB, generation: oldGeneration, ready: true), "different trainer")
        ftmsExpect(!authorization.permits(trainer: trainerA, generation: newGeneration, ready: true), "same trainer after reconnection")
        ftmsExpect(!authorization.permits(trainer: nil, generation: oldGeneration, ready: true), "no trainer")
        ftmsExpect(!authorization.permits(trainer: trainerA, generation: oldGeneration, ready: false), "radio or control unavailable")
        ftmsExpect(!authorization.permits(trainer: trainerB, generation: newGeneration, ready: true), "new trainer and connection")
        ftmsExpect(!authorization.permits(trainer: trainerA, generation: newGeneration, ready: false), "old authorization after fault")
        ftmsExpect(authorization != WorkoutTrainerAuthorization(trainer: trainerB, generation: oldGeneration), "snapshot differs by trainer")
        ftmsExpect(authorization != WorkoutTrainerAuthorization(trainer: trainerA, generation: newGeneration), "snapshot differs by generation")
        ftmsExpect(authorization == WorkoutTrainerAuthorization(trainer: trainerA, generation: oldGeneration), "same snapshot")
        ftmsExpect(FTMSStatusSafetyPolicy.selection(isCurrent: true, running: true) == .unchanged, "keep running selection")
        ftmsExpect(FTMSStatusSafetyPolicy.selection(isCurrent: true, running: false) == .unchanged, "keep idle selection")
        ftmsExpect(FTMSStatusSafetyPolicy.selection(isCurrent: false, running: true) == .blocked, "block switching running trainer")
        ftmsExpect(FTMSStatusSafetyPolicy.selection(isCurrent: false, running: false) == .select, "allow stopped selection")
        let commands: [FTMSControlCommand?] = [nil, .requestControl, .startOrResume, .stop, .pause, .setResistance(1), .setPower(50), .setInclination(1), .setSimulationGrade(1)]
        let statuses: [FTMSMachineStatus] = [.reset, .safetyStop, .stopped, .paused, .started, .controlPermissionLost, .other(0)]
        for (i, pendingCommand) in commands.enumerated() {
            for (j, status) in statuses.enumerated() {
                let expected = i != 0 && j < 2
                ftmsExpect(FTMSStatusSafetyPolicy.invalidatesPending(pendingCommand, on: status) == expected, "terminal status policy")
            }
        }
        let targetCommands: [FTMSControlCommand] = [.requestControl, .startOrResume, .stop, .pause,
            .setResistance(1.5), .setPower(75), .setInclination(-1.5), .setSimulationGrade(2.5)]
        let expectedTargets: [FTMSConfirmedTargets] = [.init(), .init(), .init(), .init(),
            .init(resistance: 1.5), .init(power: 75), .init(grade: -1.5), .init(grade: 2.5)]
        for i in targetCommands.indices {
            for j in targetCommands.indices {
                var target = FTMSConfirmedTargets.accepting(targetCommands[i])
                ftmsExpect(target == expectedTargets[i], "initial acknowledged mode")
                target = FTMSConfirmedTargets.accepting(targetCommands[j])
                ftmsExpect(target == expectedTargets[j], "previous target must not survive next accepted mode")
                ftmsExpect([target.resistance != nil, target.power != nil, target.grade != nil].filter { $0 }.count <= 1,
                    "no stale cross-mode target")
            }
        }
        print("FTMS control self-test passed")
    }
}
