import Foundation

/// Deterministic integration of production gear input, physical load, ramp,
/// FTMS wire encoding and ownership/stop gates. This is not a BLE device test.
@main
enum IndoorTrainerIntegrationSelfTest {
    static var checks = 0
    static let capabilities = FTMSTargetCapabilities(power: true)
    static let range = FTMSValueRange(minimum: 0, maximum: 1000, increment: 1)

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
        checks += 1
    }

    static func main() throws {
        try gearToWireSequence()
        try terminalStopWhileTargetPending()
        try coarseGridAndDeviceCeiling()
        print("\(checks)/\(checks) indoor trainer integration assertions passed")
    }

    static func input(ratio: Double, cadence: Double = 90, grade: Double? = 0) -> IndoorTrainerLoadModel.Input {
        .init(totalMassKg: 90, virtualSpeedMetersPerSecond: 25 / 3.6,
              grade: grade, wheelCircumferenceMeters: 2.2, gearRatio: ratio,
              cadenceRPM: cadence, cadenceAge: 0.1)
    }

    static func wire(_ watts: Int, range: FTMSValueRange = IndoorTrainerIntegrationSelfTest.range) throws -> Data {
        let payload = try FTMSControlCodec.encode(.setPower(watts), capabilities: capabilities,
            resistanceRange: nil, inclinationRange: nil, powerRange: range)
        // Independent Bluetooth payload oracle: opcode, signed little-endian watts.
        expect(payload == Data([0x05, UInt8(watts & 0xff), UInt8((watts >> 8) & 0xff)]),
               "wire target is exactly the planned legal power")
        expect(tryWireCommand(payload, watts: watts) == .setPower(watts),
               "ACK interpretation refers to wire value")
        return payload
    }

    static func tryWireCommand(_ payload: Data, watts: Int) -> FTMSControlCommand {
        do { return try FTMSControlCodec.wireCommand(.setPower(watts), payload: payload) }
        catch { preconditionFailure("Unexpected wire parse failure: \(error)") }
    }

    static func gearToWireSequence() throws {
        let teeth = [48.0, 40, 34, 28, 24, 21, 18, 15, 13, 11]
        var gears = try IndoorGearControl(ratios: teeth.map { 40 / $0 }, selectedGear: 5)
        var ramp = RoadTrainerPowerRamp(range: range)!
        expect(ramp.confirm(watts: 0, at: 0), "start uses an acknowledged zero baseline")
        var now = 0.0
        var sequence = 0
        let session = UUID(), trainer = UUID()
        var owner = WorkoutTrainerOwnership()

        func apply(_ requested: Double) throws -> Int {
            now += 0.5
            guard let target = ramp.next(requestedWatts: requested, at: now) else {
                preconditionFailure("Expected legal target at \(now)")
            }
            let previous = ramp.confirmedWatts!
            expect(target <= previous || target - previous <= 10, "positive command delta bounded")
            expect(Double(target) <= requested, "request never rounded upward")
            _ = try wire(target)
            sequence += 1
            let token = UUID()
            let intent = WorkoutTrainerOwnership.Target(step: sequence, watts: target)
            expect(owner.accepted(session: session, trainer: trainer, target: intent, token: token),
                   "central owner accepts current target")
            expect(!owner.permitsTarget(session: session, trainer: trainer, target: intent),
                   "no second command while awaiting ACK")
            expect(!owner.complete(trainer: trainer, token: UUID(), succeeded: true),
                   "unrelated ACK cannot advance ramp")
            expect(owner.complete(trainer: trainer, token: token, succeeded: true),
                   "current target ACK accepted")
            expect(ramp.confirm(watts: owner.confirmed!.watts, at: now),
                   "only confirmed wire target advances baseline")
            return target
        }

        let easy = try IndoorTrainerLoadModel.output(input(ratio: gears.ratio))
        var target = 0
        for _ in 0..<20 {
            if target == Int(easy.requestedWatts.rounded(.down)) { break }
            target = try apply(easy.requestedWatts)
        }
        expect(target == Int(easy.requestedWatts.rounded(.down)), "initial gear reaches model request through ramp")

        let beforeRatio = gears.ratio
        let shift = gears.handle(source: "click-test", direction: .up, at: now + 0.1)
        expect(shift?.toGear == 6 && gears.ratio > beforeRatio, "Click plus selects next actual tooth ratio")
        _ = gears.handle(source: "click-test", direction: nil, at: now + 0.2)
        let harder = try IndoorTrainerLoadModel.output(input(ratio: gears.ratio))
        expect(harder.requestedWatts > easy.requestedWatts, "same real cadence creates higher crank load")
        let afterShift = try apply(harder.requestedWatts)
        expect(afterShift > target, "gear change reaches physical FTMS power request")

        for _ in 0..<10 {
            if ramp.confirmedWatts == Int(harder.requestedWatts.rounded(.down)) { break }
            _ = try apply(harder.requestedWatts)
        }
        let slower = try IndoorTrainerLoadModel.output(input(ratio: gears.ratio, cadence: 60))
        let reduced = try apply(slower.requestedWatts)
        expect(reduced < afterShift, "falling cadence reduces wire watts instead of increasing torque via fixed ERG")

        let downhill = try IndoorTrainerLoadModel.output(input(ratio: gears.ratio, grade: -0.06))
        expect(downhill.requestedWatts == 0, "downhill assistance is represented by passive zero load")
        expect(tryApplyZero(&ramp, at: now + 0.5) == 0, "coasting is an actual legal zero target")

        var stale = input(ratio: gears.ratio)
        stale.cadenceAge = 2.01
        do {
            _ = try IndoorTrainerLoadModel.output(stale)
            expect(false, "stale cadence cannot produce a target")
        } catch IndoorTrainerLoadModel.Failure.staleCadence {
            expect(true, "stale input rejected before wire request")
        }
        expect(owner.requestTerminalStop(session: session) == trainer, "missing input closes the owned session")
        expect(!owner.permitsTarget(session: session, trainer: trainer,
                                   target: .init(step: sequence + 1, watts: 0)),
               "terminal session rejects even a newly calculated target")
        gears.cancelAll()
        expect(gears.poll(at: now + 50) == nil, "stopped ride cannot replay held shifts")
    }

    static func tryApplyZero(_ ramp: inout RoadTrainerPowerRamp, at now: TimeInterval) -> Int? {
        let target = ramp.next(requestedWatts: 0, at: now)
        if let target {
            do { _ = try wire(target) }
            catch { preconditionFailure("Zero must remain wire-encodable: \(error)") }
        }
        return target
    }

    static func terminalStopWhileTargetPending() throws {
        let session = UUID(), trainer = UUID(), token = UUID()
        var owner = WorkoutTrainerOwnership()
        var stop = TrainerStopGate()
        let load = WorkoutTrainerOwnership.Target(step: 1, watts: 100)
        expect(owner.accepted(session: session, trainer: trainer, target: load, token: token),
               "synthetic in-flight load owns session")
        _ = try wire(load.watts)
        expect(owner.requestTerminalStop(session: session) == trainer, "pause binds stop to original trainer")
        expect(stop.requestStop(connected: true, hasControl: true, pending: true, pendingIsStop: false) == .none,
               "stop waits for current FTMS procedure")
        expect(!stop.permitsOrdinaryCommands, "no new load during stop")
        expect(owner.complete(trainer: trainer, token: token, succeeded: true), "in-flight response is consumed")
        expect(owner.confirmed == nil, "late successful load cannot revive terminal session")
        expect(stop.procedureCompleted(wasStop: false, succeeded: true, connected: true, hasControl: true) == .sendStop,
               "stop is next serialized command")
        let packet = try FTMSControlCodec.encode(.stop, capabilities: capabilities,
            resistanceRange: nil, inclinationRange: nil, powerRange: range)
        expect(packet == Data([0x08, 0x01]), "standard FTMS stop, no invented command")
        _ = stop.procedureCompleted(wasStop: true, succeeded: true, connected: true, hasControl: true)
        expect(stop.state == .confirmed, "stop ACK closes procedure")
        expect(owner.release(trainer: trainer, stopConfirmed: true), "ownership released only after confirmed stop")
        expect(!stop.beginNewSession(explicit: false, connected: true, noPending: true),
               "no automatic restart after stop")
    }

    static func coarseGridAndDeviceCeiling() throws {
        let coarse = FTMSValueRange(minimum: 0, maximum: 2000, increment: 7)
        var ramp = RoadTrainerPowerRamp(range: coarse)!
        expect(ramp.confirm(watts: 0, at: 0), "coarse supported grid starts at zero")
        let load = try IndoorTrainerLoadModel.output(input(ratio: 40.0 / 11, cadence: 150, grade: 0.20))
        expect(load.gradeLimited && load.powerLimited && load.requestedWatts == 600,
               "physical D100 grade/power limits apply before runtime raster")
        var latest = 0
        for index in 1...100 {
            let now = Double(index) * 0.5
            guard let target = ramp.next(requestedWatts: load.requestedWatts, at: now) else {
                preconditionFailure("Coarse grid cannot progress safely")
            }
            expect(target % 7 == 0 && target <= 600, "runtime grid and physical ceiling both enforced")
            expect(target - latest <= 10, "coarse raster cannot defeat command ramp")
            _ = try wire(target, range: coarse)
            expect(ramp.confirm(watts: target, at: now), "ACK baseline stays on exact raster")
            latest = target
            if latest == 595 { break }
        }
        expect(latest == 595, "600 W ceiling quantizes down to 595 W rather than above limit")
        let positiveMinimum = FTMSValueRange(minimum: 25, maximum: 600, increment: 1)
        expect(RoadTrainerPowerRamp.supports(range: positiveMinimum) &&
               RoadTrainerPowerRamp(range: positiveMinimum)?.initialWatts == 25,
               "positive minimum uses its actual baseline; the adapter separately stops when cadence cannot sustain it")
    }
}
