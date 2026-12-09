import Foundation

private func gearExpect(_ condition: @autoclosure () throws -> Bool, _ message: String) {
    do {
        if try condition() { return }
    } catch {
        FileHandle.standardError.write(Data("Indoor gear test threw: \(error)\n".utf8))
    }
    FileHandle.standardError.write(Data("Indoor gear test failed: \(message)\n".utf8))
    exit(1)
}

private func gearExpectThrows<T>(_ message: String, _ operation: () throws -> T) {
    do {
        _ = try operation()
    } catch { return }
    gearExpect(false, message)
}

@main
enum IndoorGearControlSelfTest {
    private static let gravelRatios = [48, 40, 34, 28, 24, 21, 18, 15, 13, 11].map { 40.0 / Double($0) }

    static func main() throws {
        try testProfileAndBoundaries()
        try testInitialHoldAndNoCatchUp()
        try testSourceScopedReleaseAndOpposition()
        try testReversalAndFeedback()
        try testCancellationClockAndWatchdog()
        try testSoftwareEvidenceAndTrainerIsolation()
        print("Indoor gear control self-test passed")
    }

    private static func testProfileAndBoundaries() throws {
        var control = try IndoorGearControl(ratios: gravelRatios, selectedGear: 1)
        gearExpect(control.count == 10 && control.selectedGear == 1, "real cassette count and initial gear")
        gearExpect(abs(control.ratio - 40.0 / 48) < 1e-12, "lowest real ratio")
        gearExpect(control.handle(source: "touch", direction: .down, at: 0) == nil, "no lower-bound wrap")
        gearExpect(control.poll(at: 0.6) == nil, "boundary hold is not a successful step")
        control.cancelAll()
        for gear in 2...10 {
            let now = Double(gear)
            let step = control.handle(source: "touch", direction: .up, at: now)
            gearExpect(step?.fromGear == gear - 1 && step?.toGear == gear, "one real gear per activation")
            gearExpect(step?.ratio == gravelRatios[gear - 1], "preserve tooth-derived ratios")
            _ = control.handle(source: "touch", direction: nil, at: now + 0.1)
        }
        gearExpect(control.handle(source: "touch", direction: .up, at: 11) == nil, "no upper-bound wrap")
        gearExpect(control.selectedGear == 10 && abs(control.ratio - 40.0 / 11) < 1e-12, "highest real ratio")
        gearExpectThrows("reject duplicate ratios") { try IndoorGearControl(ratios: [1, 1]) }
        gearExpectThrows("reject nonfinite ratios") { try IndoorGearControl(ratios: [1, .nan]) }
        gearExpectThrows("reject invalid selected gear") { try IndoorGearControl(ratios: gravelRatios, selectedGear: 11) }
        gearExpectThrows("reject repeats faster than requirement") {
            try IndoorGearControl(ratios: gravelRatios, repeatInterval: 0.1)
        }
    }

    private static func testInitialHoldAndNoCatchUp() throws {
        var control = try IndoorGearControl(ratios: gravelRatios, selectedGear: 3)
        gearExpect(control.handle(source: "click:A:plus", direction: .up, at: 0)?.toGear == 4, "initial down immediately selects once")
        gearExpect(control.handle(source: "click:A:plus", direction: .up, at: 0.2) == nil, "duplicate down does not select")
        gearExpect(control.poll(at: 0.599) == nil, "hold delay")
        gearExpect(control.poll(at: 0.6)?.toGear == 5, "first repeat at delay")
        gearExpect(control.poll(at: 0.6) == nil, "same timestamp cannot repeat twice")
        gearExpect(control.poll(at: 0.899) == nil, "minimum repeat interval")
        gearExpect(control.poll(at: 2.4)?.toGear == 6, "late frame selects one, not missed repetitions")
        gearExpect(control.poll(at: 2.4) == nil, "no catch-up queue")
        gearExpect(control.poll(at: 2.699) == nil, "next repeat is relative to actual step")
        _ = control.handle(source: "click:A:plus", direction: nil, at: 2.7)
        gearExpect(control.poll(at: 3.5) == nil && control.selectedGear == 6, "release discards repetition")
    }

    private static func testSourceScopedReleaseAndOpposition() throws {
        var control = try IndoorGearControl(ratios: gravelRatios, selectedGear: 4)
        gearExpect(control.handle(source: "click:A:plus", direction: .up, at: 0)?.toGear == 5, "first controller")
        gearExpect(control.handle(source: "click:B:plus", direction: .up, at: 0.1) == nil, "same-direction sources do not double step")
        gearExpect(control.handle(source: "old-session:plus", direction: nil, at: 0.2) == nil, "unrelated release is harmless")
        _ = control.handle(source: "click:A:plus", direction: nil, at: 0.3)
        gearExpect(control.poll(at: 0.6)?.toGear == 6, "other controller remains held")
        gearExpect(control.handle(source: "touch", direction: .down, at: 0.7) == nil, "opposing sources neutralize")
        gearExpect(control.poll(at: 1.5) == nil && control.selectedGear == 6, "opposition suppresses all repeats")
        gearExpect(control.handle(source: "touch", direction: nil, at: 1.6) == nil, "release is never a step")
        gearExpect(control.poll(at: 2.199) == nil, "remaining hold gets fresh delay")
        gearExpect(control.poll(at: 2.21)?.toGear == 7, "remaining source can repeat after delay")
        _ = control.handle(source: "click:B:plus", direction: nil, at: 2.3)
        gearExpect(control.poll(at: 3) == nil, "final release neutralizes")
    }

    private static func testReversalAndFeedback() throws {
        var control = try IndoorGearControl(ratios: gravelRatios, selectedGear: 5)
        gearExpect(control.handle(source: "touch", direction: .up, at: 0)?.sequenceSteps == 1, "feedback first step")
        gearExpect(control.handle(source: "touch", direction: .up, at: 0.1) == nil, "drag distance is not extra steps")
        let reversed = control.handle(source: "touch", direction: .down, at: 0.2)
        gearExpect(reversed?.toGear == 5 && reversed?.sequenceSteps == 1, "direction reversal is one new activation")
        gearExpect(control.poll(at: 0.799) == nil, "reversal resets hold delay")
        let repeated = control.poll(at: 0.81)
        gearExpect(repeated?.toGear == 4 && repeated?.sequenceSteps == 2, "feedback counts accepted repeat")
        _ = control.handle(source: "touch", direction: nil, at: 0.82)
        gearExpect(control.handle(source: "touch", direction: .down, at: 0.9)?.sequenceSteps == 3, "short same-direction taps form one feedback sequence")
        _ = control.handle(source: "touch", direction: nil, at: 0.91)
        gearExpect(control.handle(source: "touch", direction: .down, at: 2)?.sequenceSteps == 1, "old feedback sequence expires")
    }

    private static func testCancellationClockAndWatchdog() throws {
        var control = try IndoorGearControl(ratios: gravelRatios, selectedGear: 4)
        _ = control.handle(source: "click:A:plus", direction: .up, at: 1)
        control.cancelAll()
        gearExpect(control.poll(at: 5) == nil && control.selectedGear == 5, "pause/background/disconnect cancel all holds without losing selection")
        _ = control.handle(source: "touch", direction: .down, at: 6)
        gearExpect(control.poll(at: .nan) == nil, "nonfinite time cancels")
        gearExpect(control.poll(at: 7) == nil, "nonfinite clock leaves no latent hold")
        _ = control.handle(source: "touch", direction: .up, at: 8)
        gearExpect(control.poll(at: 7.5) == nil, "backward clock cancels")
        gearExpect(control.poll(at: 9) == nil, "clock correction does not replay inputs")
        let beforeWatchdog = control.selectedGear
        _ = control.handle(source: "click:A:plus", direction: .up, at: 10)
        gearExpect(control.handle(source: "click:A:plus", direction: .up, at: 19.9) == nil, "duplicate cannot extend watchdog")
        gearExpect(control.poll(at: 20) == nil, "lost release times out even without intermediate polling")
        gearExpect(control.handle(source: "click:A:plus", direction: .up, at: 21) == nil, "expired input requires neutral before rearming")
        gearExpect(control.poll(at: 100) == nil, "no endless repeat after lost release")
        gearExpect(control.selectedGear == beforeWatchdog + 1, "watchdog does not add catch-up steps")
        _ = control.handle(source: "click:A:plus", direction: nil, at: 101)
        gearExpect(control.handle(source: "click:A:plus", direction: .up, at: 102)?.toGear == beforeWatchdog + 2, "fresh press after release works")
    }

    private static func testSoftwareEvidenceAndTrainerIsolation() throws {
        var configuration = ClickGearConfiguration.standard
        configuration.ratios = gravelRatios
        configuration.startGear = 5
        var engine = try ClickGearEngine(configuration: configuration)
        let selection = try engine.selectSoftwareGear(.up, at: 0)
        gearExpect(selection.gear == 6 && engine.acceptedGear == 6, "reuse existing gear engine for local selection")
        gearExpect(engine.acceptedEvidence == .softwareSelection && engine.pending == nil, "selection is not a fabricated trainer acknowledgement")
        gearExpectThrows("software selection does not grant trainer ownership") {
            try engine.request(.up, at: 1, trainerOwnerAvailable: false)
        }
        let trainerIntent = try engine.request(.up, at: 1, trainerOwnerAvailable: true)
        gearExpectThrows("software selection cannot overtake pending trainer command") {
            try engine.selectSoftwareGear(.down, at: 2)
        }
        gearExpect(engine.acceptedGear == 6 && engine.pending == trainerIntent, "pending trainer command remains isolated")
        gearExpectThrows("software evidence cannot acknowledge a physical command") {
            try engine.acknowledge(trainerIntent, evidence: .softwareSelection, at: 2)
        }
        gearExpect(engine.acceptedGear == 6 && engine.pending == trainerIntent, "wrong evidence preserves pending command")
        try engine.acknowledge(trainerIntent, evidence: .trainerCoreAccepted, at: 2)
        gearExpect(engine.acceptedEvidence == .trainerCoreAccepted && engine.acceptedGear == 7, "only actual acknowledgement has trainer evidence")
    }
}
