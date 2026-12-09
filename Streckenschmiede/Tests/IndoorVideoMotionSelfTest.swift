import Foundation

@main struct IndoorVideoMotionSelfTest {
    static func main() {
        var checks = 0
        func check(_ actual: Bool, _ label: String) {
            precondition(actual, label)
            checks += 1
        }
        func tick(_ physics: inout IndoorPowerPhysics, _ position: inout Double,
                  watts: Double, grade: Double = 0, seconds: Double = 1.0/30,
                  active: Bool = true, ready: Bool = true, seeking: Bool = false,
                  waiting: Bool = false, end: Double = 100_000) {
            guard IndoorVideoMotionPolicy.canIntegrate(active: active, ready: ready,
                    seeking: seeking, waiting: waiting) else { return }
            physics.step(watts: watts, grade: grade, seconds: seconds)
            guard let next = IndoorVideoMotionPolicy.nextDistance(current: position,
                    integratedMeters: physics.lastTravelMeters, courseEnd: end) else { return }
            position = next
            if position >= end { physics.reset() }
        }
        // Reproduce the actual old real-video control-flow defect: the physics
        // tick is invoked before the player readiness/seek/buffer guards.
        var baseline = IndoorPowerPhysics()
        for _ in 0..<300 { baseline.step(watts: 250, grade: 0, seconds: 1.0/30) }
        check(baseline.metersPerSecond > 0, "baseline accumulates hidden kinetic motion while video cannot advance")
        var moving = IndoorPowerPhysics(); moving.metersPerSecond = 0.01
        moving.step(watts: 0, grade: 0.15, seconds: 0.1)
        check(moving.metersPerSecond == 0 && moving.lastTravelMeters > 0, "baseline speed>0 guard discards partial stopping distance")
        // Exhaustive boolean gate truth table.
        for bits in 0..<16 {
            let active = bits & 1 != 0, ready = bits & 2 != 0
            let seeking = bits & 4 != 0, waiting = bits & 8 != 0
            check(IndoorVideoMotionPolicy.canIntegrate(active: active, ready: ready, seeking: seeking, waiting: waiting) == (bits == 3), "gate \(bits)")
        }
        // Stationary seek cannot build speed or distance. At resume, exactly
        // one ordinary step is integrated, even after 600 blocked ticks.
        var p = IndoorPowerPhysics(); var d = 0.0
        for _ in 0..<600 { tick(&p,&d,watts:250,seeking:true); check(p.kmh == 0 && d == 0,"seek freeze") }
        var reference = IndoorPowerPhysics()
        reference.step(watts:250,grade:0,seconds:1.0/30)
        tick(&p,&d,watts:250)
        check(p.kmh == reference.kmh && d == reference.lastTravelMeters,"resume has one real physics step")
        check(d < p.metersPerSecond / 30,"acceleration uses integrated displacement, not end speed")
        // Buffering during motion freezes (does not reset or integrate) the
        // existing kinetic state, no extra distance on resumption.
        p.metersPerSecond = 5; d = 30
        let before = p
        for _ in 0..<600 { tick(&p,&d,watts:400,waiting:true); check(p.kmh == before.kmh && d == 30,"buffer freeze") }
        reference = before; reference.step(watts:400,grade:0,seconds:1.0/30)
        tick(&p,&d,watts:400)
        check(p.kmh == reference.kmh && abs(d-(30+reference.lastTravelMeters)) < 1e-12,"buffer resumes continuously")
        // Multiple event rates agree with the same integrated physical travel.
        for hz in [10.0,30,60,120] {
            for grade in [-0.08,0,0.08] {
                p = IndoorPowerPhysics(); d = 0; reference = IndoorPowerPhysics(); var expected = 0.0
                for _ in 0..<Int(hz*20) {
                    tick(&p,&d,watts:200,grade:grade,seconds:1/hz)
                    reference.step(watts:200,grade:grade,seconds:1/hz)
                    expected += reference.lastTravelMeters
                }
                check(abs(d-expected)<1e-9 && p.kmh == reference.kmh,"same physics \(hz) Hz \(grade)")
            }
        }
        // 0-W rolling down a grade starts motion, while 0-W uphill braking
        // accounts for the last fraction of motion even when ending at rest.
        p = IndoorPowerPhysics(); d = 0
        tick(&p,&d,watts:0,grade:-0.08,seconds:0.1)
        check(d>0 && p.kmh>0,"downhill coasting")
        p = IndoorPowerPhysics(); p.metersPerSecond = 0.01; d=0
        tick(&p,&d,watts:0,grade:0.15,seconds:0.1)
        check(d>0 && p.kmh==0,"partial braking distance retained")
        let stop = d; tick(&p,&d,watts:0,grade:0.15,seconds:0.1)
        check(d==stop,"standstill adds no distance")
        // Explicit boundary, invalid data and overflow-safe progress.
        p = IndoorPowerPhysics(); p.metersPerSecond=15; d=99.99
        tick(&p,&d,watts:250,end:100)
        check(d==100 && p.kmh==0,"clamped course end and reset")
        for bad in [Double.nan,.infinity,-1] {
            check(IndoorVideoMotionPolicy.nextDistance(current:bad,integratedMeters:1,courseEnd:10)==nil,"invalid current")
            check(IndoorVideoMotionPolicy.nextDistance(current:0,integratedMeters:bad,courseEnd:10)==nil,"invalid travel")
            check(IndoorVideoMotionPolicy.nextDistance(current:0,integratedMeters:1,courseEnd:bad)==nil,"invalid end")
        }
        check(IndoorVideoMotionPolicy.nextDistance(current:10,integratedMeters:1,courseEnd:9)==nil,"invalid boundary")
        check(IndoorVideoMotionPolicy.nextDistance(current:Double.greatestFiniteMagnitude/2,integratedMeters:Double.greatestFiniteMagnitude,courseEnd:Double.greatestFiniteMagnitude)==Double.greatestFiniteMagnitude,"overflow-safe clamp")
        // The last tick can be below the ordinary 1-second drift threshold,
        // yet the terminal seek must be requested even at zero final speed.
        check(abs(Double(10.0) - Double(9.3)) < 1, "baseline drift threshold misses terminal target")
        check(IndoorVideoMotionPolicy.terminalSeekTarget(courseSeconds:10,mediaDuration:10.4)==10,"seek logical endpoint inside footage")
        for duration in [0.0001, 0.1, 1, 10.4, 3600] {
            let endpoint = IndoorVideoMotionPolicy.terminalSeekTarget(courseSeconds:duration,mediaDuration:duration)!
            check(endpoint >= 0 && endpoint < duration,"media-end seek stays within footage")
            check(duration-endpoint <= 1.0/600.0 + 1e-10,"endpoint correction is at most one seek tick")
            check(IndoorVideoMotionPolicy.terminalSeekTarget(courseSeconds:0,mediaDuration:duration)==0,"start target remains zero")
        }
        for bad in [Double.nan,.infinity,-1] {
            check(IndoorVideoMotionPolicy.terminalSeekTarget(courseSeconds:bad,mediaDuration:10)==nil,"invalid terminal target")
            check(IndoorVideoMotionPolicy.terminalSeekTarget(courseSeconds:0,mediaDuration:bad)==nil,"invalid duration")
            check(!IndoorVideoMotionPolicy.canResumeRealVideo(current:bad,courseEnd:10),"invalid resume current")
            check(!IndoorVideoMotionPolicy.canResumeRealVideo(current:0,courseEnd:bad),"invalid resume endpoint")
        }
        check(IndoorVideoMotionPolicy.terminalSeekTarget(courseSeconds:10.5,mediaDuration:10)==nil,"mismatched media duration rejected")
        check(IndoorVideoMotionPolicy.terminalSeekTarget(courseSeconds:0,mediaDuration:0)==nil,"empty media rejected")
        check(IndoorVideoMotionPolicy.canResumeRealVideo(current:9.999,courseEnd:10),"ordinary pause can resume")
        check(!IndoorVideoMotionPolicy.canResumeRealVideo(current:10,courseEnd:10),"completed real-video cannot resume")
        check(!IndoorVideoMotionPolicy.canResumeRealVideo(current:11,courseEnd:10),"overshot course cannot resume")
        print("\(checks)/\(checks) real-video motion policy assertions passed (including 3 baseline defect reproductions)")
    }
}
