import Foundation

@main enum AutoPauseMonotonicSelfTest {
    static func main() {
        let c = AutoPauseConfiguration(enabled: true, pauseBelowKmh: 2.5, pauseDelaySeconds: 10)
        let wall = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let start = 10_000.0
        var checks = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); checks += 1 }
        func fix(_ t: Double, speed: Double = 0, speedAccuracy: Double = 0.25, position: Double = 48,
                 wallOffset: Double = 0) -> AutoPauseFix {
            AutoPauseFix(latitude: position, longitude: 9, horizontalAccuracy: 3,
                         speedMetersPerSecond: speed, speedAccuracyMetersPerSecond: speedAccuracy,
                         timestamp: wall.addingTimeInterval(t + wallOffset))
        }
        func observe(_ a: GPSEvidenceAutoPause, _ t: Double, speed: Double = 0,
                     speedAccuracy: Double = 0.25, position: Double = 48, wallOffset: Double = 0) -> AutoPauseAction {
            a.evaluate(fix: fix(t, speed: speed, speedAccuracy: speedAccuracy, position: position, wallOffset: wallOffset),
                now: wall.addingTimeInterval(t + wallOffset), configuration: c, uptime: start + t)
        }
        let a = GPSEvidenceAutoPause()
        for t in stride(from: 0.0, through: 9.0, by: 1) { check(observe(a, t) == .none, "no early pause") }
        check(a.tick(uptime: start + 9.9, configuration: c) == .none, "before threshold")
        check(a.tick(uptime: start + 10, configuration: c) == .pause, "timer completes fresh proof")
        check(a.isAutomaticallyPaused, "automatic ownership")
        check(a.tick(uptime: start + 30, configuration: c) == .none, "no repeated pause or blind resume")
        check(observe(a, 31, speed: 5) == .none, "one movement fix not enough")
        check(observe(a, 32, speed: 5) == .resume, "two movement fixes")
        check(!a.isAutomaticallyPaused, "resumed")
        let loss = GPSEvidenceAutoPause()
        for t in 0...6 { check(observe(loss, Double(t)) == .none, "initial proof") }
        check(loss.tick(uptime: start + 10, configuration: c) == .none, "stale proof cannot pause")
        check(loss.diagnostic.reason == .staleFix, "diagnostic explains loss")
        for t in 11...20 { check(observe(loss, Double(t)) == .none, "fresh sequence after loss") }
        check(loss.tick(uptime: start + 21, configuration: c) == .pause, "new full duration")
        let uncertain = GPSEvidenceAutoPause()
        for t in 0...60 { check(observe(uncertain, Double(t), speedAccuracy: 0.8) == .none, "uncertain speed no blind pause") }
        check(uncertain.diagnostic.reason == .uncertainSpeed, "uncertainty diagnostic")
        check(uncertain.tick(uptime: start + 61, configuration: c) == .none, "uncertain timer")
        let moved = GPSEvidenceAutoPause()
        for t in 0...8 { check(observe(moved, Double(t)) == .none, "initial stationary") }
        check(observe(moved, 9, position: 48.001) == .none, "spatial contradiction")
        check(moved.tick(uptime: start + 10, configuration: c) == .none, "no pause following movement")
        let manual = GPSEvidenceAutoPause(); manual.manualPause()
        for t in 0...12 { check(observe(manual, Double(t)) == .none, "manual ownership") }
        check(manual.tick(uptime: start + 13, configuration: c) == .none, "manual timer does not own")
        let jump = GPSEvidenceAutoPause()
        for t in 0...8 { check(observe(jump, Double(t)) == .none, "before wall correction") }
        check(observe(jump, 9, wallOffset: 3_600) == .none, "forward wall correction")
        check(jump.tick(uptime: start + 10, configuration: c) == .none, "clock correction no false pause")
        let duplicate = GPSEvidenceAutoPause()
        for t in 0...8 { check(observe(duplicate, Double(t)) == .none, "before duplicate") }
        check(observe(duplicate, 8) == .none, "duplicate rejected")
        check(duplicate.tick(uptime: start + 10, configuration: c) == .none, "duplicate no timer pause")
        let disabled = GPSEvidenceAutoPause()
        for t in 0...9 { check(observe(disabled, Double(t)) == .none, "before disable") }
        check(disabled.setTemporarilyDisabled(true, at: wall, configuration: c) == .none, "disabled")
        check(disabled.tick(uptime: start + 10, configuration: c) == .none, "disabled timer")
        print("\(checks) monotonic auto-pause assertions passed")
    }
}
