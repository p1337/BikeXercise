import Foundation
@main struct GPSEvidenceAutoPauseSelfTest {
    static func main() {
        let base = Date(timeIntervalSince1970: 2_000_000_000)
        let c = AutoPauseConfiguration(enabled: true, pauseBelowKmh: 2.5, pauseDelaySeconds: 10)
        let off = AutoPauseConfiguration(enabled: false, pauseBelowKmh: 2.5, pauseDelaySeconds: 10)
        let a = GPSEvidenceAutoPause(); var n = 0
        func check(_ actual: AutoPauseAction, _ expected: AutoPauseAction, _ name: String) {
            precondition(actual == expected, "\(name): \(actual) != \(expected)"); n += 1; print("PASS \(name)")
        }
        func fix(_ t: Double, speed: Double = 0.1, error: Double = 0.2, accuracy: Double = 5, north: Double = 0) -> AutoPauseFix {
            AutoPauseFix(latitude: 48 + north / 111195, longitude: 9, horizontalAccuracy: accuracy,
                         speedMetersPerSecond: speed, speedAccuracyMetersPerSecond: error, timestamp: base.addingTimeInterval(t))
        }
        func run(_ t: Double, speed: Double = 0.1, error: Double = 0.2, accuracy: Double = 5, north: Double = 0, age: Double = 0) -> AutoPauseAction {
            a.evaluate(fix: fix(t, speed: speed, error: error, accuracy: accuracy, north: north), now: base.addingTimeInterval(t+age), configuration: c)
        }
        for t in [0.0,2,4,6,8,9.9] { check(run(t,north:t.truncatingRemainder(dividingBy: 4)),.none,"still before 10s \(t)") }
        check(run(10),.pause,"10s exact"); check(run(10.1),.none,"no duplicate pause")
        check(run(11,speed:5),.none,"single moving spike")
        check(run(12),.none,"still after spike")
        check(run(13,speed:4),.none,"first moving fix")
        check(run(14,speed:4),.resume,"second moving fix")
        a.reset(); check(run(0),.none,"start gap test"); check(run(12),.none,"GPS gap cannot establish stillness")
        check(run(13,accuracy:50),.none,"bad horizontal accuracy")
        check(run(14,speed:-1),.none,"unknown speed")
        check(run(15,error:-1),.none,"unknown speed accuracy")
        check(run(16,age:10),.none,"stale fix")
        check(run(17,age:-10),.none,"future fix")
        check(run(18,speed:Double.nan),.none,"nonfinite speed")
        check(run(19),.none,"restart fresh")
        check(run(19),.none,"duplicate fix resets")
        check(run(18),.none,"out of order fix")
        a.reset(); for t in [0.0,2,4,6,8] { check(run(t),.none,"drift setup \(t)") }
        check(run(10,north:30),.none,"movement beyond uncertainty rejects stillness")
        a.reset(); for t in [0.0,2,4,6,8] { check(run(t),.none,"temporary setup \(t)") }
        check(run(10),.pause,"automatic pause")
        check(a.setTemporarilyDisabled(true,at:base.addingTimeInterval(11),configuration:c),.resume,"disable resumes immediately")
        for t in [12.0,14,16,18,20,22] { check(run(t),.none,"temporary disable \(t)") }
        a.reset(); precondition(!a.temporarilyDisabled); n += 1; print("PASS new ride clears temporary override")
        a.manualPause(); check(run(1,speed:10),.none,"manual pause first movement")
        check(run(2,speed:10),.none,"manual pause second movement")
        check(a.configurationChanged(at:base.addingTimeInterval(3),configuration:off),.none,"disable does not override manual pause")
        a.manualResume(); for t in [4.0,6,8,10,12] { check(run(t),.none,"resumed timer \(t)") }
        check(run(14.1),.pause,"10.1 seconds with continuous fixes")
        check(a.configurationChanged(at:base.addingTimeInterval(15),configuration:off),.resume,"persistent disable releases automatic pause")
        print("\(n) checks passed")
    }
}
