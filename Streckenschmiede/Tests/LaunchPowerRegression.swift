import Foundation

@main struct LaunchPowerRegression {
    static func main() {
        var count = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); count += 1 }
        func close(_ a: Double, _ b: Double) -> Bool { abs(a-b) <= max(1e-8, max(abs(a),abs(b))*1e-10) }
        let wheel = 2.199
        let cassette = [48.0,40,34,28,24,21,18,15,13,11]
        for rear in cassette {
            let m = IndoorDemoDrivetrain(wheelCircumferenceMeters: wheel, ratio: 40/rear)
            var previous = 0.0
            for power in stride(from: 0.0, through: 1000, by: 1) {
                let a = m.output(speedMetersPerSecond:0,requestedWatts:power,efficiency:0.96)!
                check(a.driveForceNewtons >= previous, "monotone launch")
                check(close(a.crankTorqueNm, min(100,power/(2*Double.pi))), "reference launch torque")
                check(a.deliveredCrankPowerWatts == 0 && a.coupledCadenceRPM == nil,"zero speed no mechanical power")
                previous = a.driveForceNewtons
            }
            for rpm in stride(from: 0.0, through: 220, by: 1) {
                let v = rpm*wheel*m.ratio/60
                for demand in [0.0,1,25,100,250,500,1000] {
                    let a = m.output(speedMetersPerSecond:v,requestedWatts:demand,efficiency:0.96)!
                    let limit = 100*max(0,1-rpm/160)
                    check(close(a.crankTorqueNm,min(limit,demand/max(2*Double.pi,rpm*2*Double.pi/60))),"torque equation")
                    check(a.deliveredCrankPowerWatts <= demand + 1e-8,"power budget")
                    check(close(a.driveForceNewtons*v,a.deliveredCrankPowerWatts*0.96),"energy consistency")
                    if rpm >= 161 || demand == 0 { check(a.driveForceNewtons == 0 && a.coupledCadenceRPM == nil,"freewheel") }
                }
            }
            let below = m.output(speedMetersPerSecond:59.9999*wheel*m.ratio/60,requestedWatts:250,efficiency:0.96)!
            let above = m.output(speedMetersPerSecond:60.0001*wheel*m.ratio/60,requestedWatts:250,efficiency:0.96)!
            check(abs(below.crankTorqueNm-above.crankTorqueNm)<0.001,"continuous transition")
            check(m.output(speedMetersPerSecond:0,requestedWatts:250,efficiency:0)!.driveForceNewtons == 0,"zero efficiency")
        }
        let easy = IndoorDemoDrivetrain(wheelCircumferenceMeters: wheel, ratio:40/48)
        let hard = IndoorDemoDrivetrain(wheelCircumferenceMeters: wheel, ratio:40/11)
        func fiveSeconds(_ model: IndoorDemoDrivetrain, _ power: Double, _ grade: Double) -> Double {
            var p = IndoorPowerPhysics(massKg:111)
            for _ in 0..<250 { p.step(watts:power,grade:grade,seconds:0.02,demoDrivetrain:model) }
            return p.kmh
        }
        for grade in [0.0,0.05,-0.05] {
            for model in [easy,hard] {
                check(fiveSeconds(model,250,grade) >= fiveSeconds(model,25,grade),"power dependent acceleration")
                print("grade \(grade), ratio \(model.ratio): 25 W \(fiveSeconds(model,25,grade)), 250 W \(fiveSeconds(model,250,grade)) km/h")
            }
        }
        check(fiveSeconds(easy,250,0.05)>fiveSeconds(hard,250,0.05),"easier gear uphill")
        var p = IndoorPowerPhysics(metersPerSecond:12,massKg:111)
        for _ in 0..<500 { p.step(watts:0,grade:-0.12,seconds:0.02,demoDrivetrain:easy) }
        check(p.metersPerSecond>12,"downhill coasting no speed cap")
        let before = p.metersPerSecond
        p.step(watts:250,grade:0,seconds:0.02,demoDrivetrain:hard)
        check(abs(before-p.metersPerSecond)<0.2,"shift continuity")
        print("\(count) launch power assertions passed")
    }
}
