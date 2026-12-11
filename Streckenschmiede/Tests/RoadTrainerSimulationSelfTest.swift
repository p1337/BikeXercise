import Foundation

@main
enum RoadTrainerSimulationSelfTest {
    static var checks = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
        checks += 1
    }

    static func close(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool {
        abs(a - b) <= tolerance
    }

    static func load(_ ratio: Double, grade: Double? = nil,
                     minimum: Double = 1, maximum: Double = 4) throws -> RoadTrainerSimulationLoad.Output {
        try RoadTrainerSimulationLoad.output(grade: grade, gearRatio: ratio,
                                              minimumRatio: minimum, maximumRatio: maximum)
    }

    static func rejects(grade: Double? = 0, ratio: Double = 2,
                        minimum: Double = 1, maximum: Double = 4,
                        _ expected: RoadTrainerSimulationLoad.Failure) {
        do {
            _ = try load(ratio, grade: grade, minimum: minimum, maximum: maximum)
            expect(false, "malformed input must be rejected")
        } catch let failure as RoadTrainerSimulationLoad.Failure {
            expect(failure == expected, "specific validation failure")
        } catch {
            expect(false, "unexpected failure type")
        }
    }

    static func main() throws {
        try gearAndGradeModel()
        invalidInputs()
        rampOwnershipAndTiming()
        rampSequence()
        print("\(checks)/\(checks) road trainer simulation assertions passed")
    }

    static func gearAndGradeModel() throws {
        let low = try load(1), middle = try load(2), high = try load(4)
        expect(low.requestedGradePercent == 0, "easiest gear uses native zero-grade baseline")
        expect(close(middle.requestedGradePercent, 1.5), "geometric midpoint is half the software corridor")
        expect(high.requestedGradePercent == 3, "hardest gear uses bounded three-point offset")
        expect(!middle.gradeKnown && !middle.gradeLimited, "unknown elevation preserves gear load honestly")
        let level = try load(2, grade: 0)
        expect(level.gradeKnown && close(level.requestedGradePercent, middle.requestedGradePercent),
               "known level and unknown height share baseline but retain distinct evidence")
        let climb = try load(2, grade: 0.02)
        expect(close(climb.requestedGradePercent, 3.5), "fractional route grade becomes percentage points")
        let descent = try load(2, grade: -0.01)
        expect(close(descent.requestedGradePercent, 0.5), "descent reduces gear load")
        let deepDescent = try load(4, grade: -0.06)
        expect(deepDescent.requestedGradePercent == 0 && deepDescent.gradeLimited,
               "downhill offset clamps to native zero grade, never active negative assistance")
        let steep = try load(4, grade: 0.10)
        expect(steep.requestedGradePercent == 6 && steep.gradeLimited, "D100 six-percent ceiling")
        let exactMaximum = try load(4, grade: 0.03)
        expect(exactMaximum.requestedGradePercent == 6 && !exactMaximum.gradeLimited,
               "exact ceiling is not reported as truncation")
        let singleton = try load(2, minimum: 2, maximum: 2)
        expect(singleton.requestedGradePercent == 0, "single ratio has no invented gear offset")

        // Equal multiplicative tooth-ratio steps have equal model offsets;
        // nonuniform cassette steps must not become equal button-number steps.
        let teeth = [48.0, 40, 34, 28, 24, 21, 18, 15, 13, 11]
        let ratios = teeth.map { 40 / $0 }
        var targets: [Double] = []
        for ratio in ratios {
            targets.append(try load(ratio, minimum: ratios.first!, maximum: ratios.last!).requestedGradePercent)
        }
        for index in 1..<targets.count {
            expect(targets[index] > targets[index - 1], "each actual gear increase raises native grade")
        }
        expect(!close(targets[1] - targets[0], targets[2] - targets[1]),
               "real nonuniform tooth counts produce nonuniform shifts")
        for ratio in ratios {
            for grade in [-0.30, -0.06, 0, 0.03, 0.06, 0.30] {
                let output = try load(ratio, grade: grade, minimum: ratios.first!, maximum: ratios.last!)
                expect(output.requestedGradePercent.isFinite && (0...6).contains(output.requestedGradePercent),
                       "every grade/gear combination stays in physical command corridor")
            }
        }
        let hugeSpan = try load(1, minimum: Double.leastNormalMagnitude, maximum: Double.greatestFiniteMagnitude)
        expect(hugeSpan.requestedGradePercent.isFinite && (0...3).contains(hugeSpan.requestedGradePercent),
               "finite extreme ratios do not overflow normalization")
    }

    static func invalidInputs() {
        for value in [Double.nan, .infinity, -.infinity] {
            rejects(grade: value, .invalidGrade)
            rejects(ratio: value, .invalidGearRatios)
            rejects(minimum: value, .invalidGearRatios)
            rejects(maximum: value, .invalidGearRatios)
        }
        rejects(ratio: 0, .invalidGearRatios)
        rejects(ratio: -1, .invalidGearRatios)
        rejects(ratio: 0.5, .invalidGearRatios)
        rejects(ratio: 4.1, .invalidGearRatios)
        rejects(minimum: 0, .invalidGearRatios)
        rejects(minimum: -1, .invalidGearRatios)
        rejects(minimum: 4, maximum: 1, .invalidGearRatios)
        rejects(grade: .greatestFiniteMagnitude, .arithmeticOverflow)
    }

    static func rampOwnershipAndTiming() {
        var ramp = RoadTrainerSimulationRamp()
        expect(ramp.next(requestedPercent: 3, at: 1) == nil, "no target before acknowledged baseline")
        expect(ramp.confirm(percent: 0, at: 10), "exact zero baseline accepted")
        expect(ramp.next(requestedPercent: 3, at: 10.249) == nil, "at most four commands per second")
        expect(ramp.next(requestedPercent: 3, at: 10.25) == 0.12, "upward half-percent/second floors to wire grid")
        expect(ramp.next(requestedPercent: 3, at: 10.5) == 0.25, "quarter-point maximum per command")
        expect(ramp.confirmedPercent == 0, "planning never invents a confirmation")
        expect(ramp.next(requestedPercent: 3, at: 10.5) == 0.25, "repeated planning does not accumulate ramp credit")
        expect(ramp.next(requestedPercent: 3, at: 12) == 0.25, "delayed frame has no large catch-up step")
        expect(ramp.next(requestedPercent: 3, at: 12.001) == 0, "stale ACK can only refresh old upward baseline")
        expect(ramp.confirm(percent: 0.25, at: 12.5), "late valid ACK starts a fresh ramp interval")
        expect(ramp.next(requestedPercent: 3, at: 12.6) == nil, "late ACK receives no historical ramp credit")
        expect(ramp.next(requestedPercent: 3, at: 12.75) == 0.37, "new ACK establishes current interval")
        expect(!ramp.confirm(percent: 0.5, at: 12.4), "out-of-order ACK rejected")
        expect(!ramp.confirm(percent: 0.255, at: 13), "off-grid confirmation rejected")
        expect(ramp.confirmedPercent == 0.25, "invalid ACK preserves confirmed target")
        expect(ramp.next(requestedPercent: 0, at: 12.75) == 0, "reduction is immediate at next legal command time")
        expect(ramp.next(requestedPercent: 0, at: 30) == 0, "stale baseline may always reduce")
        expect(ramp.next(requestedPercent: 0.25, at: 13) == nil, "unchanged command suppressed before refresh")
        expect(ramp.next(requestedPercent: 0.25, at: 13.5) == 0.25, "one-second refresh requests actual ACK")
        expect(ramp.next(requestedPercent: 3, at: 12) == nil, "backward clock cannot send")
        for invalid in [-1.0, Double.nan, .infinity, -.infinity] {
            expect(ramp.next(requestedPercent: invalid, at: 13) == nil, "invalid request rejected")
            expect(ramp.quantizedTarget(invalid) == nil, "invalid quantization rejected")
            expect(!ramp.confirm(percent: invalid, at: 13), "invalid confirmed value rejected")
            expect(ramp.next(requestedPercent: 3, at: invalid) == nil, "invalid time rejected")
            expect(!ramp.confirm(percent: 0.25, at: invalid), "invalid ACK time rejected")
        }
        expect(!ramp.confirm(percent: 6.01, at: 13), "out-of-corridor ACK rejected")
        expect(ramp.quantizedTarget(1.159) == 1.15, "request quantizes downward")
        expect(ramp.quantizedTarget(1.15) == 1.15, "binary representation preserves exact wire value")
        expect(ramp.quantizedTarget(0.009) == 0, "sub-grid request never rounds upward")
        expect(ramp.quantizedTarget(100) == 6, "requests respect D100 maximum")
    }

    static func rampSequence() {
        var ramp = RoadTrainerSimulationRamp()
        expect(ramp.confirm(percent: 0, at: 0), "sequence begins with acknowledged zero")
        var previous = 0.0
        for step in 1...24 {
            let now = Double(step) * 0.5
            guard let next = ramp.next(requestedPercent: 8, at: now) else {
                preconditionFailure("expected legal ramp step")
            }
            expect(next > previous && next - previous <= 0.25 + 1e-9 && next <= 6,
                   "every command has bounded positive delta and absolute target")
            expect(close(next * 100, (next * 100).rounded()), "every target lies on wire grid")
            expect(ramp.confirm(percent: next, at: now), "each success response advances baseline")
            previous = next
        }
        expect(ramp.confirmedPercent == 6, "full corridor reachable without overshoot")
        expect(ramp.next(requestedPercent: 0, at: 12.25) == 0, "large downward change is not upward-ramp limited")
    }
}
