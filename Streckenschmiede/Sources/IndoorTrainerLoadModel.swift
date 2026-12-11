import Foundation

/// Quasi-static crank load for the D100 adapter. This is a road-load model,
/// not a lookup table of watts per gear and not a measurement of trainer torque.
///
/// A real, freshly received cadence drives P = torque * angular velocity.
/// The virtual bicycle's continuous speed state supplies aerodynamic drag;
/// this model never changes that state or the measured power stream. Trainer
/// flywheel inertia, actuator delay and a mechanical freewheel's exact clutch
/// transition are not reproduced by this quasi-static approximation.
///
/// D100's published limits are 600 W and 6% uphill simulation. Those bounds
/// affect the physical request only; the virtual route keeps its actual grade.
/// A passive brake cannot provide negative power on descents. Runtime FTMS
/// capabilities, supported ranges, ramping, control ownership and ACKs must
/// still be enforced by the transport adapter after this calculation.
/// Sources: Decathlon product 8883242 and Bluetooth FTMS 1.0, section 4.16.2.6.
enum IndoorTrainerLoadModel {
    static let maximumPowerWatts = 600.0
    static let maximumUphillGrade = 0.06
    // Software freshness policy, not a manufacturer sampling-rate promise.
    static let maximumCadenceAge: TimeInterval = 2

    struct Input: Equatable {
        var totalMassKg: Double
        var virtualSpeedMetersPerSecond: Double
        var grade: Double?
        var wheelCircumferenceMeters: Double
        var gearRatio: Double
        var cadenceRPM: Double
        var cadenceAge: TimeInterval
        var rollingCoefficient: Double = 0.006
        var dragArea: Double = 0.40
        var airDensity: Double = 1.225
        var efficiency: Double = 0.96
    }

    struct Output: Equatable {
        /// Nonnegative, D100-limited desired FTMS power. The adapter must
        /// quantize downward and also enforce the actual device's range.
        let requestedWatts: Double
        /// Desired power before the 600 W device ceiling.
        let rawWatts: Double
        /// Road-load crank torque before the power ceiling, in newton metres.
        /// At zero cadence this does not authorize applying a static load.
        let crankTorqueNm: Double
        /// Signed net road resistance; can be negative on a descent.
        let roadForceNewtons: Double
        let effectiveGrade: Double
        let gradeLimited: Bool
        let powerLimited: Bool
    }

    enum Failure: LocalizedError, Equatable {
        case unknownGrade
        case staleCadence
        case invalidInput
        case arithmeticOverflow

        var errorDescription: String? {
            switch self {
            case .unknownGrade:
                return "Für diesen Streckenabschnitt fehlt eine bestätigte Steigung."
            case .staleCadence:
                return "Für die Trainerlast fehlt eine aktuelle Trittfrequenz vom Sensor."
            case .invalidInput:
                return "Fahrrad-, Strecken- oder Sensordaten für die Trainerlast sind ungültig."
            case .arithmeticOverflow:
                return "Die Trainerlast lässt sich mit diesen Werten nicht sicher berechnen."
            }
        }
    }

    static func output(_ input: Input) throws -> Output {
        guard let routeGrade = input.grade else { throw Failure.unknownGrade }
        guard input.cadenceAge.isFinite,
              (0...maximumCadenceAge).contains(input.cadenceAge) else {
            throw Failure.staleCadence
        }
        guard routeGrade.isFinite, (-0.30...0.30).contains(routeGrade),
              input.totalMassKg.isFinite, input.totalMassKg > 0,
              input.virtualSpeedMetersPerSecond.isFinite, input.virtualSpeedMetersPerSecond >= 0,
              input.wheelCircumferenceMeters.isFinite, (0.5...4).contains(input.wheelCircumferenceMeters),
              input.gearRatio.isFinite, input.gearRatio > 0,
              input.cadenceRPM.isFinite, (0...255).contains(input.cadenceRPM),
              input.rollingCoefficient.isFinite, input.rollingCoefficient >= 0,
              input.dragArea.isFinite, input.dragArea >= 0,
              input.airDensity.isFinite, input.airDensity >= 0,
              input.efficiency.isFinite, input.efficiency > 0, input.efficiency <= 1 else {
            throw Failure.invalidInput
        }

        let grade = min(routeGrade, maximumUphillGrade)
        let angle = atan(grade)
        let gravity = input.totalMassKg * 9.80665 * sin(angle)
        let rolling = input.totalMassKg * 9.80665 * input.rollingCoefficient * cos(angle)
        let drag = 0.5 * input.airDensity * input.dragArea *
            input.virtualSpeedMetersPerSecond * input.virtualSpeedMetersPerSecond
        let roadForce = gravity + rolling + drag
        let radius = input.wheelCircumferenceMeters / (2 * Double.pi)
        let torque = max(0, roadForce) * radius * input.gearRatio / input.efficiency
        let angularVelocity = input.cadenceRPM * 2 * Double.pi / 60
        let rawPower = torque * angularVelocity
        guard gravity.isFinite, rolling.isFinite, drag.isFinite,
              roadForce.isFinite, torque.isFinite, rawPower.isFinite else {
            throw Failure.arithmeticOverflow
        }
        return Output(requestedWatts: min(rawPower, maximumPowerWatts),
            rawWatts: rawPower, crankTorqueNm: torque, roadForceNewtons: roadForce,
            effectiveGrade: grade, gradeLimited: grade != routeGrade,
            powerLimited: rawPower > maximumPowerWatts)
    }
}
