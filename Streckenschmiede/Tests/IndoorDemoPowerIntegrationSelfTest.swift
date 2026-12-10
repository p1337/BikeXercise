import Foundation

@main struct IndoorDemoPowerIntegrationSelfTest {
    static func main() {
        var n = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition,why); n += 1 }
        let easy = IndoorDemoDrivetrain(wheelCircumferenceMeters: 2.199, ratio: 40.0/48)
        let hard = IndoorDemoDrivetrain(wheelCircumferenceMeters: 2.199, ratio: 40.0/11)
        let dt = 0.02
        var p = IndoorPowerPhysics()
        p.step(watts:250,grade:0,seconds:dt,demoDrivetrain:easy)
        check(p.metersPerSecond > 0 && p.metersPerSecond < 1,"finite launch")
        for _ in 0..<6000 {
            p.step(watts:250,grade:0,seconds:dt,demoDrivetrain:easy)
            check(p.kmh.isFinite && p.lastTravelMeters >= 0,"stable")
        }
        check(p.lastDemoDrivetrainOutput != nil,"model output")
        check(p.lastDemoDrivetrainOutput!.requiredCadenceRPM <= 160,"powered flat equilibrium below cutoff")
        var coast = IndoorPowerPhysics(metersPerSecond:12)
        let start = coast.metersPerSecond
        for _ in 0..<1500 {
            coast.step(watts:0,grade:-0.12,seconds:dt,demoDrivetrain:easy)
            check(coast.lastDemoDrivetrainOutput?.driveForceNewtons == 0,"zero power")
        }
        check(coast.metersPerSecond > start,"coast accelerates")
        check(coast.lastDemoDrivetrainOutput!.requiredCadenceRPM > 160,"not speed capped")
        var highSpeed = IndoorPowerPhysics(metersPerSecond:60/3.6)
        highSpeed.step(watts:250,grade:0,seconds:dt,demoDrivetrain:easy)
        check(highSpeed.lastDemoDrivetrainOutput?.driveForceNewtons == 0,"easy gear freewheel")
        let preShift = highSpeed.metersPerSecond
        highSpeed.step(watts:250,grade:0,seconds:dt,demoDrivetrain:hard)
        check(abs(highSpeed.metersPerSecond-preShift)<0.2,"shift does not jump speed")
        check(highSpeed.lastDemoDrivetrainOutput!.driveForceNewtons>0,"hard gear re-engages")
        highSpeed.step(watts:250,grade:0,seconds:dt)
        check(highSpeed.lastDemoDrivetrainOutput == nil,"real/unmodeled path no demo cadence")
        highSpeed.reset()
        check(highSpeed.lastDemoDrivetrainOutput == nil && highSpeed.metersPerSecond == 0,"reset")
        print("\(n) app integrator fixture assertions passed")
    }
}
