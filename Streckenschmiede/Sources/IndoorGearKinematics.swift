import Foundation

/// Theoretical crank cadence for a coupled virtual drivetrain. Never a sensor
/// measurement or a trainer command; during coasting or without a bike's wheel
/// circumference the model has no crank-cadence evidence.
enum IndoorGearKinematics {
    static func coupledCadenceRPM(speedKph: Double, wheelCircumferenceMeters: Double?,
                                  ratio: Double, demoPowerWatts: Double) -> Double? {
        guard speedKph.isFinite, speedKph >= 0,
              let wheel = wheelCircumferenceMeters, wheel.isFinite, wheel > 0,
              ratio.isFinite, ratio > 0,
              demoPowerWatts.isFinite, demoPowerWatts > 0 else { return nil }
        let rpm = (speedKph / 3.6) / wheel / ratio * 60
        return rpm.isFinite ? rpm : nil
    }
}
