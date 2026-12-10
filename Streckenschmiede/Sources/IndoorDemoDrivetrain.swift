import Foundation

/// Demo-only model, never a measured cadence or trainer command. A linear
/// torque/cadence envelope is a configurable approximation, not an anatomical
/// limit. Speed is never clamped by the gear or cadence envelope.
struct IndoorDemoDrivetrain {
    var wheelCircumferenceMeters: Double
    var ratio: Double
    var stallTorqueNm: Double = 100
    var maximumModelCadenceRPM: Double = 160

    struct Output {
        let requiredCadenceRPM: Double
        let crankTorqueNm: Double
        let driveForceNewtons: Double
        let deliveredCrankPowerWatts: Double
        let coupledCadenceRPM: Double?
    }

    func output(speedMetersPerSecond v: Double, requestedWatts: Double,
                efficiency: Double) -> Output? {
        guard v.isFinite, v >= 0, requestedWatts.isFinite, requestedWatts >= 0,
              wheelCircumferenceMeters.isFinite, wheelCircumferenceMeters > 0,
              ratio.isFinite, ratio > 0,
              stallTorqueNm.isFinite, stallTorqueNm > 0,
              maximumModelCadenceRPM.isFinite, maximumModelCadenceRPM > 0,
              efficiency.isFinite, (0...1).contains(efficiency) else { return nil }
        let travelPerCrankRevolution = wheelCircumferenceMeters * ratio
        guard travelPerCrankRevolution.isFinite, travelPerCrankRevolution > 0 else { return nil }
        let rpm = v / travelPerCrankRevolution * 60
        guard rpm.isFinite else { return nil }
        let omega = rpm * (2 * Double.pi / 60)
        guard omega.isFinite else { return nil }
        let torqueLimit = stallTorqueNm * max(0, 1 - rpm / maximumModelCadenceRPM)
        let powerLimit = torqueLimit * omega
        guard torqueLimit.isFinite, powerLimit.isFinite else { return nil }
        // A power request is not a request for maximum torque at standstill.
        // Below a reference cadence, regularize P/omega with the reference
        // angular velocity (model assumption: 60 rpm, or half the configured
        // maximum if lower). This keeps launch finite and proportional to
        // requested watts, while preserving P/omega above the reference.
        let referenceOmega = min(60, maximumModelCadenceRPM / 2) * (2 * Double.pi / 60)
        guard referenceOmega.isFinite, referenceOmega > 0 else { return nil }
        let torque = efficiency == 0 ? 0 : min(torqueLimit, requestedWatts / max(omega, referenceOmega))
        let force = torque * (2 * Double.pi / travelPerCrankRevolution) * efficiency
        let delivered = torque * omega
        guard force.isFinite, delivered.isFinite, force >= 0, delivered >= 0 else { return nil }
        return Output(requiredCadenceRPM: rpm, crankTorqueNm: torque,
                      driveForceNewtons: force, deliveredCrankPowerWatts: delivered,
                      coupledCadenceRPM: torque > 0 && v > 0 ? rpm : nil)
    }
}
