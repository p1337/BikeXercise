import Foundation

@main
enum RoadTrainerCompatibilitySelfTest {
    static var assertions = 0
    static let resistance = FTMSValueRange(minimum: 0, maximum: 100, increment: 0.1)
    static let power = FTMSValueRange(minimum: 0, maximum: 1_000, increment: 1)

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
        assertions += 1
    }

    static func close(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-9 } ?? false
    }

    static func main() throws {
        checkCapabilities()
        checkFallbackResults()
        checkRanges()
        checkAcknowledgedRamp()
        try checkWireEncoding()
        print("RoadTrainerCompatibilitySelfTest: \(assertions) assertions passed")
    }

    static func checkCapabilities() {
        // Inclination is independent and cannot pretend to be native SIM.
        for bits in 0..<16 {
            let capabilities = FTMSTargetCapabilities(inclination: bits & 1 != 0,
                resistance: bits & 2 != 0, power: bits & 4 != 0,
                indoorBikeSimulation: bits & 8 != 0)
            let modes = RoadTrainerModePolicy.candidates(capabilities: capabilities,
                resistanceRange: resistance, powerRange: power)
            var expected: [RoadTrainerMode] = []
            if bits & 8 != 0 { expected.append(.simulation) }
            if bits & 2 != 0 { expected.append(.resistance) }
            if bits & 4 != 0 { expected.append(.power) }
            expect(modes == expected, "only advertised usable capabilities appear in SIM/resistance/power order")
            expect(Set(modes).count == modes.count, "a capability never produces duplicate mode attempts")
            expect(RoadTrainerModePolicy.candidates(capabilities: capabilities,
                resistanceRange: nil, powerRange: nil) == (bits & 8 != 0 ? [.simulation] : []),
                "resistance and power require readable valid target ranges")
        }
        let all = FTMSTargetCapabilities(inclination: true, resistance: true, power: true, indoorBikeSimulation: true)
        let invalid = FTMSValueRange(minimum: 0, maximum: 0, increment: 0)
        expect(RoadTrainerModePolicy.candidates(capabilities: all, resistanceRange: invalid, powerRange: power)
               == [.simulation, .power], "invalid resistance range leaves only independently usable modes")
        expect(RoadTrainerModePolicy.candidates(capabilities: all, resistanceRange: resistance, powerRange: invalid)
               == [.simulation, .resistance], "invalid power range does not remove usable resistance")
        let order = RoadTrainerModePolicy.candidates(capabilities: all, resistanceRange: resistance, powerRange: power)
        var attempted = Set<RoadTrainerMode>()
        for expected in [RoadTrainerMode.simulation, .resistance, .power] {
            let next = RoadTrainerModePolicy.nextCandidate(from: order, attempted: attempted)
            expect(next == expected, "fallback proceeds to the next untried supported mode")
            attempted.insert(expected)
            expect(RoadTrainerModePolicy.nextCandidate(from: [expected], attempted: attempted) == nil,
                   "a rejected mode cannot be retried through a smaller candidate list")
        }
        expect(RoadTrainerModePolicy.nextCandidate(from: order, attempted: attempted) == nil,
               "exhausting modes terminates without a SIM/retry loop")
        expect(RoadTrainerModePolicy.nextCandidate(from: [], attempted: []) == nil,
               "no capability means no fabricated fallback")
        expect(RoadTrainerModePolicy.nextCandidate(from: [.simulation, .simulation, .power], attempted: [.simulation]) == .power,
               "an accidentally duplicated rejected entry still cannot cause a retry")
        for supported in [FTMSValueRange(minimum: 25, maximum: 1000, increment: 1),
                          .init(minimum: -2, maximum: 603, increment: 5),
                          .init(minimum: 0, maximum: 1000, increment: 25)] {
            expect(RoadTrainerModePolicy.candidates(capabilities: FTMSTargetCapabilities(power: true),
                resistanceRange: nil, powerRange: supported) == [.power],
                "positive-minimum, offset and bounded coarse power grids are genuine compatible fallbacks")
        }
        for unsupported in [FTMSValueRange(minimum: 51, maximum: 1000, increment: 1),
                            .init(minimum: 0, maximum: 1000, increment: 26)] {
            expect(RoadTrainerModePolicy.candidates(capabilities: all,
                resistanceRange: resistance, powerRange: unsupported) == [.simulation, .resistance],
                "app startup and coarse-step limits remove unsafe ERG fallback without removing other modes")
        }
    }

    static func checkFallbackResults() {
        let results: [FTMSControlResult] = [.success, .opcodeNotSupported, .invalidParameter,
                                          .operationFailed, .controlNotPermitted]
        let commands: [FTMSControlCommand] = [.requestControl, .startOrResume, .stop, .pause,
            .setSimulationGrade(0), .setResistance(0), .setPower(0), .setInclination(0)]
        for mode in RoadTrainerMode.allCases {
            for command in commands {
                for result in results {
                    let matching: Bool
                    switch (mode, command) {
                    case (.simulation, .setSimulationGrade), (.resistance, .setResistance), (.power, .setPower):
                        matching = true
                    default: matching = false
                    }
                    let expected = matching && (result == .opcodeNotSupported || result == .invalidParameter)
                    expect(RoadTrainerModePolicy.permitsFallback(result: result, command: command, mode: mode) == expected,
                           "only explicit 02/03 for the current target permits a mode change; lifecycle/control failures do not")
                }
            }
        }
    }

    static func checkRanges() {
        let invalid: [FTMSValueRange] = [
            .init(minimum: -.infinity, maximum: 10, increment: 1),
            .init(minimum: .nan, maximum: 10, increment: 1),
            .init(minimum: 0, maximum: .infinity, increment: 1),
            .init(minimum: 0, maximum: .nan, increment: 1),
            .init(minimum: 0, maximum: 10, increment: .nan),
            .init(minimum: 0, maximum: 10, increment: .infinity),
            .init(minimum: -0.1, maximum: 10, increment: 1),
            .init(minimum: 10, maximum: 1, increment: 1),
            .init(minimum: 0, maximum: 0, increment: 0),
            .init(minimum: 1, maximum: 1, increment: 1),
            .init(minimum: 0, maximum: 0.1, increment: 0.2),
            .init(minimum: 0.05, maximum: 10, increment: 1),
            .init(minimum: 0, maximum: 10.05, increment: 1),
            .init(minimum: 0, maximum: 10, increment: 0.05),
            .init(minimum: 0, maximum: 10, increment: -0.1),
            .init(minimum: 0, maximum: 3276.8, increment: 1),
            .init(minimum: 0, maximum: 3276.7, increment: 6553.6),
            .init(minimum: Double.greatestFiniteMagnitude, maximum: Double.greatestFiniteMagnitude, increment: 1)
        ]
        for range in invalid {
            expect(RoadTrainerResistanceRamp(range: range) == nil,
                   "invalid, unencodable or unusable advertised range is rejected")
            let capabilities = FTMSTargetCapabilities(resistance: true)
            expect(RoadTrainerModePolicy.candidates(capabilities: capabilities,
                resistanceRange: range, powerRange: nil).isEmpty,
                "an invalid range cannot admit resistance fallback")
        }
        let zeroStep = RoadTrainerResistanceRamp(range: .init(minimum: 0, maximum: 1, increment: 0))!
        expect(close(zeroStep.quantizedTarget(fraction: 0.55), 0.5), "unspecified increment uses the 0.1 wire grid and floors")
        let offset = RoadTrainerResistanceRamp(range: .init(minimum: 1.2, maximum: 3.1, increment: 0.3))!
        expect(close(offset.initialValue, 1.2), "nonzero minimum is the initial advertised resistance")
        expect(close(offset.quantizedTarget(fraction: 0), 1.2), "fraction zero maps to real minimum, not an invented zero")
        expect(close(offset.quantizedTarget(fraction: 1), 3.0), "non-grid maximum is floored to an actually supported level")
        expect(close(offset.quantizedTarget(fraction: 0.51), 2.1), "relative targets floor on the offset advertised grid")
        for fraction in [-0.1, 1.1, Double.nan, Double.infinity, -Double.infinity] {
            expect(offset.quantizedTarget(fraction: fraction) == nil, "out-of-domain relative targets are rejected")
        }
        let boundary = RoadTrainerResistanceRamp(range: .init(minimum: 0, maximum: 3276.7, increment: 0.1))!
        expect(close(boundary.quantizedTarget(fraction: 1), 3276.7), "largest nonnegative Int16 wire target is retained")
        let smallest = RoadTrainerResistanceRamp(range: .init(minimum: 0, maximum: 0.1, increment: 0))!
        expect(close(smallest.initialValue, 0) && close(smallest.quantizedTarget(fraction: 1), 0.1),
               "smallest genuinely adjustable wire range remains usable")
    }

    static func checkAcknowledgedRamp() {
        var ramp = RoadTrainerResistanceRamp(range: resistance)!
        expect(ramp.confirmedValue == nil && ramp.next(requestedFraction: 1, at: 100) == nil,
               "elapsed time alone cannot authorize an upward target before initial ACK")
        expect(ramp.confirm(value: ramp.initialValue, at: 10), "minimum target can be acknowledged")
        expect(ramp.next(requestedFraction: 1, at: 10.249) == nil, "commands respect the minimum 0.25 second interval")
        expect(close(ramp.next(requestedFraction: 1, at: 10.25), 1), "half-period rise is bounded to one percent of span")
        expect(close(ramp.next(requestedFraction: 1, at: 10.5), 2), "half-second rise is bounded to two percent of span")
        expect(close(ramp.next(requestedFraction: 1, at: 11.5), 2), "slow frames do not accumulate extra upward budget")
        expect(close(ramp.next(requestedFraction: 1, at: 12.001), 0), "stale ACK refreshes the previous value without a rise")
        expect(close(ramp.confirmedValue, 0), "computing targets does not forge successful acknowledgements")
        expect(ramp.confirm(value: 2, at: 10.5), "matching success advances the confirmed value")
        expect(close(ramp.next(requestedFraction: 1, at: 11), 4), "next rise starts at the most recently confirmed target")
        expect(close(ramp.next(requestedFraction: 0, at: 10.75), 0), "a reduction uses the full lower range without an upward ramp")
        expect(close(ramp.next(requestedFraction: 0, at: 100), 0), "stale timing never delays an eligible reduction")
        expect(ramp.next(requestedFraction: 1, at: 10.4) == nil, "reversed request timestamps do not create credit")
        for time in [-1, Double.nan, Double.infinity, 10.4] {
            expect(!ramp.confirm(value: 1, at: time), "invalid or reversed ACK timestamps are rejected")
            expect(close(ramp.confirmedValue, 2), "a rejected ACK preserves the last actual confirmation")
        }
        for value in [-0.1, 100.1, 2.01, Double.nan, Double.infinity] {
            expect(!ramp.confirm(value: value, at: 11), "ACK must name an exact in-range wire-grid target")
            expect(close(ramp.confirmedValue, 2), "invalid acknowledged targets cannot alter future ramping")
        }
        expect(ramp.next(requestedFraction: -0.1, at: 11) == nil
               && ramp.next(requestedFraction: 1.1, at: 11) == nil
               && ramp.next(requestedFraction: .nan, at: 11) == nil,
               "invalid relative demand cannot produce resistance commands")

        var coarse = RoadTrainerResistanceRamp(range: .init(minimum: 1, maximum: 5, increment: 1))!
        expect(coarse.confirm(value: 1, at: 0), "a coarse nonzero minimum is acknowledged")
        expect(coarse.next(requestedFraction: 1, at: 0.25) == nil, "a coarse full step is not sent before its half-second budget")
        expect(close(coarse.next(requestedFraction: 1, at: 0.5), 2), "at most one coarse advertised step is the minimum usable rise")
        expect(!coarse.confirm(value: 1.1, at: 0.5), "wire-grid correctness alone is insufficient off the advertised increment")
        expect(coarse.confirm(value: 5, at: 1), "a reported-grid upper target can be acknowledged")
        expect(coarse.next(requestedFraction: 1, at: 1.5) == nil, "identical target is not refreshed too frequently")
        expect(close(coarse.next(requestedFraction: 1, at: 2), 5), "confirmed target may be refreshed after one second")
        expect(close(coarse.next(requestedFraction: 0, at: 1.25), 1), "coarse-grid reduction goes directly to the advertised minimum")
    }

    static func checkWireEncoding() throws {
        for range: FTMSValueRange in [resistance,
            .init(minimum: 1.2, maximum: 3.1, increment: 0.3),
            .init(minimum: 0, maximum: 3276.7, increment: 0.1),
            .init(minimum: 0, maximum: 1, increment: 0)] {
            let ramp = RoadTrainerResistanceRamp(range: range)!
            var previous = -Double.infinity
            for index in 0...100 {
                let target = ramp.quantizedTarget(fraction: Double(index) / 100)!
                let command = FTMSControlCommand.setResistance(target)
                let payload = try FTMSControlCodec.encode(command,
                    capabilities: FTMSTargetCapabilities(resistance: true), resistanceRange: range,
                    inclinationRange: nil, powerRange: nil)
                let encoded = try FTMSControlCodec.wireCommand(command, payload: payload)
                expect(encoded == command, "every fractional target survives actual FTMS encoding without a different wire value")
                expect(target >= previous && target >= range.minimum && target <= range.maximum,
                       "relative mapping is monotonic and remains inside the advertised interval")
                previous = target
            }
        }
        for range: FTMSValueRange in [.init(minimum: 25, maximum: 1000, increment: 1),
            .init(minimum: -2, maximum: 603, increment: 5),
            .init(minimum: 0, maximum: 1000, increment: 11),
            .init(minimum: 1, maximum: 1000, increment: 25)] {
            let ramp = RoadTrainerPowerRamp(range: range)!
            for requested in [0.0, 0.1, 25, 50.9, 100, 599.9, 600, 1000] {
                let target = ramp.quantizedTarget(requested)!
                let command = FTMSControlCommand.setPower(target)
                let payload = try FTMSControlCodec.encode(command,
                    capabilities: FTMSTargetCapabilities(power: true), resistanceRange: nil,
                    inclinationRange: nil, powerRange: range)
                let encoded = try FTMSControlCodec.wireCommand(command, payload: payload)
                expect(encoded == command, "positive/offset/coarse ERG targets survive actual FTMS encoding unchanged")
                expect(target >= ramp.initialWatts && target <= 600,
                       "generic ERG target honors its actual minimum and the app power ceiling")
            }
        }
    }
}
