import Foundation

@main struct IndoorDemoDrivetrainSelfTest {
    static func main() {
        var n = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); n += 1 }
        func close(_ a: Double, _ b: Double) -> Bool { abs(a-b) <= max(1e-8, max(abs(a),abs(b))*1e-10) }
        let wheel = 2.199
        let light = IndoorDemoDrivetrain(wheelCircumferenceMeters: wheel, ratio: 40.0/48)
        let heavy = IndoorDemoDrivetrain(wheelCircumferenceMeters: wheel, ratio: 40.0/11)
        for model in [light,heavy] {
            for rpm in stride(from: 0.0, through: 650.0, by: 1) {
                let v = rpm * wheel * model.ratio / 60
                for demand in [0.0,25,100,250,500,1000] {
                    let o = model.output(speedMetersPerSecond:v,requestedWatts:demand,efficiency:0.96)!
                    check(close(o.requiredCadenceRPM,rpm),"cadence")
                    check(o.deliveredCrankPowerWatts <= demand + 1e-8,"power demand")
                    check(o.crankTorqueNm <= model.stallTorqueNm + 1e-8,"torque limit")
                    check(close(o.driveForceNewtons*v,o.deliveredCrankPowerWatts*0.96),"energy consistency")
                    if demand == 0 || rpm > model.maximumModelCadenceRPM {
                        check(o.driveForceNewtons == 0 && o.coupledCadenceRPM == nil,"freewheel")
                    }
                }
            }
        }
        let launch = light.output(speedMetersPerSecond:0,requestedWatts:250,efficiency:0.96)!
        check(launch.driveForceNewtons > 0 && launch.deliveredCrankPowerWatts == 0,"finite launch")
        let fast = light.output(speedMetersPerSecond:60/3.6,requestedWatts:250,efficiency:0.96)!
        check(abs(fast.requiredCadenceRPM - 545.7) < 1,"60 kph first gear")
        check(fast.driveForceNewtons == 0 && fast.coupledCadenceRPM == nil,"no positive drive above cadence")
        let shifted = heavy.output(speedMetersPerSecond:60/3.6,requestedWatts:250,efficiency:0.96)!
        check(shifted.driveForceNewtons > 0 && shifted.requiredCadenceRPM < 160,"shift restores drive without changing speed")
        for model in [IndoorDemoDrivetrain(wheelCircumferenceMeters:0,ratio:1),
                      IndoorDemoDrivetrain(wheelCircumferenceMeters:2,ratio:0),
                      IndoorDemoDrivetrain(wheelCircumferenceMeters:2,ratio:1,stallTorqueNm:.nan),
                      IndoorDemoDrivetrain(wheelCircumferenceMeters:2,ratio:1,maximumModelCadenceRPM:0)] {
            check(model.output(speedMetersPerSecond:4,requestedWatts:100,efficiency:0.96) == nil,"invalid model")
        }
        check(light.output(speedMetersPerSecond:.nan,requestedWatts:100,efficiency:0.96) == nil,"invalid speed")
        check(light.output(speedMetersPerSecond:4,requestedWatts:-1,efficiency:0.96) == nil,"invalid watts")
        // An independent longitudinal integration: downhill freewheeling is
        // permitted past the cadence boundary; no speed cap is imposed.
        var v = 12.0
        let initial = v
        let dt = 0.01, mass = 90.0, grade = -0.12
        for _ in 0..<1000 {
            let o = light.output(speedMetersPerSecond:v,requestedWatts:0,efficiency:0.96)!
            let angle = atan(grade)
            let f = o.driveForceNewtons - mass*9.80665*sin(angle) - mass*9.80665*0.006*cos(angle) - 0.5*1.225*0.4*v*v
            v += f/mass*dt
            check(v.isFinite && v >= 0,"integration stable")
        }
        check(v > initial,"downhill coasting accelerates")
        check(light.output(speedMetersPerSecond:v,requestedWatts:250,efficiency:0.96)!.driveForceNewtons == 0,"no gear speed clamp")
        print("\(n) drivetrain assertions passed")
    }
}
