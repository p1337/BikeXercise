import Foundation

@main
enum IndoorTrainerLoadModelSelfTest {
    static var checks = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
        checks += 1
    }

    static func close(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool {
        abs(a - b) <= tolerance
    }

    static func rejects(_ input: IndoorTrainerLoadModel.Input,
                        _ expected: IndoorTrainerLoadModel.Failure, _ message: String) {
        do {
            _ = try IndoorTrainerLoadModel.output(input)
            expect(false, message)
        } catch let failure as IndoorTrainerLoadModel.Failure {
            expect(failure == expected, message)
        } catch {
            expect(false, message)
        }
    }

    static var reference: IndoorTrainerLoadModel.Input {
        .init(totalMassKg: 90, virtualSpeedMetersPerSecond: 25 / 3.6,
            grade: 0, wheelCircumferenceMeters: 2.2, gearRatio: 40.0 / 21,
            cadenceRPM: 90, cadenceAge: 0.1)
    }

    static func main() throws {
        try testIndependentForceAndEnergyRelations()
        try testRealGearAndCadenceDependence()
        try testPassiveBrakeAndHardwareLimits()
        try testValidationAndFreshness()
        print("\(checks)/\(checks) indoor trainer-load model assertions passed")
    }

    static func testIndependentForceAndEnergyRelations() throws {
        // Analytical special cases isolate each force; no repetition of the
        // production equation as the only oracle.
        var input = reference
        input.grade = 0
        input.dragArea = 0
        input.rollingCoefficient = 0
        let frictionless = try IndoorTrainerLoadModel.output(input)
        expect(frictionless.requestedWatts == 0 && frictionless.roadForceNewtons == 0,
               "frictionless level road needs no braking power")

        input.rollingCoefficient = 0.01
        input.totalMassKg = 100
        input.efficiency = 1
        input.gearRatio = 2
        input.wheelCircumferenceMeters = 2
        input.cadenceRPM = 60
        let rolling = try IndoorTrainerLoadModel.output(input)
        // One turn/second and 4 metres/turn; work is 9.80665 N * 4 m/s.
        expect(close(rolling.roadForceNewtons, 9.80665), "rolling force analytical value")
        expect(close(rolling.requestedWatts, 39.2266), "work per crank turn")

        input.rollingCoefficient = 0
        input.dragArea = 0.4
        input.airDensity = 1.25
        input.virtualSpeedMetersPerSecond = 10
        let air = try IndoorTrainerLoadModel.output(input)
        expect(close(air.roadForceNewtons, 25), "aerodynamic analytical value")
        expect(close(air.requestedWatts, 100), "aerodynamic work per crank turn")
        input.virtualSpeedMetersPerSecond = 20
        let faster = try IndoorTrainerLoadModel.output(input)
        expect(close(faster.roadForceNewtons, 4 * air.roadForceNewtons), "drag increases with speed squared")

        input.dragArea = 0
        input.grade = 0.06
        let hill = try IndoorTrainerLoadModel.output(input)
        // Elevation gained per second of engaged crank travel is 4*sin(theta).
        let elevationRate = 4 * 0.06 / hypot(1, 0.06)
        expect(close(hill.requestedWatts, 100 * 9.80665 * elevationRate),
               "mechanical potential energy per second")

        input.efficiency = 0.8
        let losses = try IndoorTrainerLoadModel.output(input)
        expect(close(losses.rawWatts * 0.8, hill.rawWatts), "crank efficiency convention")
        expect(input.virtualSpeedMetersPerSecond == 20 && input.grade == 0.06,
               "pure load request does not replace virtual state")
    }

    static func testRealGearAndCadenceDependence() throws {
        var input = reference
        let medium = try IndoorTrainerLoadModel.output(input)
        input.gearRatio = 40.0 / 24
        let easy = try IndoorTrainerLoadModel.output(input)
        input.gearRatio = 40.0 / 18
        let hard = try IndoorTrainerLoadModel.output(input)
        expect(easy.requestedWatts < medium.requestedWatts && medium.requestedWatts < hard.requestedWatts,
               "real tooth ratios make one shift lighter/heavier")
        expect(close(hard.rawWatts / medium.rawWatts, 21.0 / 18), "actual teeth determine gear step")
        expect(close(medium.rawWatts / easy.rawWatts, 24.0 / 21), "nonuniform teeth preserve nonuniform steps")

        input = reference
        input.cadenceRPM = 60
        let slow = try IndoorTrainerLoadModel.output(input)
        expect(close(slow.rawWatts / medium.rawWatts, 2.0 / 3), "falling cadence reduces target watts")
        expect(close(slow.crankTorqueNm, medium.crankTorqueNm), "no constant-ERG torque increase at lower cadence")
        input.cadenceRPM = 0
        expect(tryOutput(input).requestedWatts == 0, "stopped crank requests zero power")

        input = reference
        input.grade = 0.03
        let uphill = try IndoorTrainerLoadModel.output(input)
        expect(uphill.requestedWatts > medium.requestedWatts, "same cadence and gear feel heavier uphill")
        input.totalMassKg *= 1.5
        let heavier = try IndoorTrainerLoadModel.output(input)
        expect(heavier.requestedWatts > uphill.requestedWatts, "total rider plus bicycle mass affects uphill load")
        input.virtualSpeedMetersPerSecond = 0
        let starting = try IndoorTrainerLoadModel.output(input)
        expect(starting.requestedWatts.isFinite && starting.requestedWatts > 0,
               "finite hill load at zero virtual speed, no division by speed")
    }

    static func testPassiveBrakeAndHardwareLimits() throws {
        var input = reference
        input.grade = -0.06
        let descent = try IndoorTrainerLoadModel.output(input)
        expect(descent.roadForceNewtons < 0 && descent.requestedWatts == 0 && descent.crankTorqueNm == 0,
               "passive trainer never requests motor power downhill")
        expect(descent.effectiveGrade == -0.06 && !descent.gradeLimited,
               "downhill grade remains signed in road force")
        input.virtualSpeedMetersPerSecond = 20
        let fastDescent = try IndoorTrainerLoadModel.output(input)
        expect(fastDescent.roadForceNewtons > 0 && fastDescent.requestedWatts > 0,
               "aero drag can exceed downhill assistance without a speed cap")

        input = reference
        input.grade = 0.06
        let maxGrade = try IndoorTrainerLoadModel.output(input)
        input.grade = 0.20
        let steep = try IndoorTrainerLoadModel.output(input)
        expect(steep.gradeLimited && steep.effectiveGrade == 0.06,
               "D100 physical climb limited to published six percent")
        expect(steep.requestedWatts == maxGrade.requestedWatts && input.grade == 0.20,
               "physical grade saturation does not modify original route grade")

        input = reference
        input.virtualSpeedMetersPerSecond = 50
        let capped = try IndoorTrainerLoadModel.output(input)
        expect(capped.requestedWatts == 600 && capped.rawWatts > 600 && capped.powerLimited,
               "published 600 W ceiling explicitly reported")
        expect(input.virtualSpeedMetersPerSecond == 50, "no virtual speed ceiling")
        input.cadenceRPM = 0
        let stopped = try IndoorTrainerLoadModel.output(input)
        expect(stopped.requestedWatts == 0 && !stopped.powerLimited,
               "power ceiling never becomes a positive minimum")

        for grade in [-0.3, -0.06, 0, 0.03, 0.06, 0.3] {
            for cadence in [0.0, 30, 60, 90, 150, 255] {
                for ratio in [40.0 / 48, 40.0 / 28, 40.0 / 11] {
                    input = reference
                    input.grade = grade
                    input.cadenceRPM = cadence
                    input.gearRatio = ratio
                    let result = try IndoorTrainerLoadModel.output(input)
                    expect(result.requestedWatts.isFinite && (0...600).contains(result.requestedWatts),
                           "bounded passive request over route/gear/cadence combinations")
                }
            }
        }
    }

    static func testValidationAndFreshness() throws {
        var input = reference
        input.grade = nil
        rejects(input, .unknownGrade, "unknown elevation is not silently a flat physical road")
        for age in [-0.001, 2.001, Double.nan, Double.infinity] {
            input = reference
            input.cadenceAge = age
            rejects(input, .staleCadence, "old/future/nonfinite cadence rejected")
        }
        for age in [0.0, 2] {
            input = reference
            input.cadenceAge = age
            expect(tryOutput(input).requestedWatts > 0, "freshness inclusive endpoints")
        }
        let mutations: [(inout IndoorTrainerLoadModel.Input) -> Void] = [
            { $0.totalMassKg = 0 }, { $0.totalMassKg = .nan },
            { $0.virtualSpeedMetersPerSecond = -1 }, { $0.virtualSpeedMetersPerSecond = .infinity },
            { $0.grade = .nan }, { $0.grade = 0.31 }, { $0.grade = -0.31 },
            { $0.wheelCircumferenceMeters = 0 }, { $0.wheelCircumferenceMeters = .infinity },
            { $0.gearRatio = 0 }, { $0.gearRatio = .nan },
            { $0.cadenceRPM = -1 }, { $0.cadenceRPM = 256 }, { $0.cadenceRPM = .nan },
            { $0.rollingCoefficient = -1 }, { $0.dragArea = -1 }, { $0.airDensity = -1 },
            { $0.efficiency = 0 }, { $0.efficiency = 1.01 }, { $0.efficiency = .nan }
        ]
        for mutate in mutations {
            input = reference
            mutate(&input)
            rejects(input, .invalidInput, "malformed physical input rejected")
        }
        input = reference
        input.virtualSpeedMetersPerSecond = Double.greatestFiniteMagnitude
        rejects(input, .arithmeticOverflow, "finite input overflow cannot become a capped positive command")
    }

    private static func tryOutput(_ input: IndoorTrainerLoadModel.Input) -> IndoorTrainerLoadModel.Output {
        do { return try IndoorTrainerLoadModel.output(input) }
        catch { preconditionFailure("Unexpected model error: \(error)") }
    }
}
