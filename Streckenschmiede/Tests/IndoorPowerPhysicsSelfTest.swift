import Foundation

@main
struct IndoorPowerPhysicsSelfTest {
    static func testEfficiencySetting() {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message); checks += 1
        }
        let suite = "BikeXercise.IndoorEfficiencySelfTest." + UUID().uuidString
        guard let preferences = UserDefaults(suiteName: suite) else {
            preconditionFailure("isolated preference domain")
        }
        defer { preferences.removePersistentDomain(forName: suite) }
        let key = "indoorPhysicsEfficiency"
        preferences.register(defaults: [key: IndoorEfficiencySetting.defaultValue])
        var configured = IndoorPowerPhysics()
        expect(configured.configureEfficiency(preferences.double(forKey: key)) == 0.96,
               "missing preference retains the documented default")
        for value in [0.01, 0.50, 0.96, 1.0] {
            preferences.set(value, forKey: key)
            expect(configured.configureEfficiency(preferences.double(forKey: key)) == value,
                   "valid persisted efficiency reaches the actual physics state")
            configured.reset()
            expect(configured.efficiency == value, "motion reset preserves the configured factor")
        }
        for invalid in [-1.0, 0, 0.001, 1.01, 12] {
            preferences.set(invalid, forKey: key)
            let repaired = configured.configureEfficiency(preferences.double(forKey: key))
            preferences.set(repaired, forKey: key)
            expect(repaired == 0.96 && preferences.double(forKey: key) == 0.96,
                   "invalid persisted setting is repaired without disabling trainer conversion")
        }
        for invalid in [Double.nan, .infinity, -.infinity] {
            expect(configured.configureEfficiency(invalid) == 0.96,
                   "nonfinite efficiency uses the same documented fallback")
        }
        // Independent energy solution on level ground without drag/rolling:
        // 1/2 m (v²-v0²) = input watts * efficiency * time. Start above the
        // launch regularization so no assumed torque limit affects the result.
        let inputWatts = 250.0, initialSpeed = 5.0, duration = 10.0
        var speeds: [Double] = []
        for factor in [0.50, 0.96, 1.0] {
            var physics = IndoorPowerPhysics()
            physics.configureEfficiency(factor)
            physics.dragArea = 0; physics.rollingCoefficient = 0
            physics.metersPerSecond = initialSpeed
            for _ in 0..<1200 {
                physics.step(watts: inputWatts, grade: 0, seconds: duration / 1200)
            }
            let reference = sqrt(initialSpeed * initialSpeed +
                2 * inputWatts * factor * duration / physics.massKg)
            expect(abs(physics.metersPerSecond - reference) < 0.003,
                   "configured efficiency agrees with independent energy balance")
            speeds.append(physics.metersPerSecond)
        }
        expect(speeds[0] < speeds[1] && speeds[1] < speeds[2],
               "same input watts yield lower speed with greater modeled losses")
        let drivetrain = IndoorDemoDrivetrain(wheelCircumferenceMeters: 2.1, ratio: 3)
        guard let half = drivetrain.output(speedMetersPerSecond: 7, requestedWatts: inputWatts,
                                          efficiency: 0.5),
              let full = drivetrain.output(speedMetersPerSecond: 7, requestedWatts: inputWatts,
                                          efficiency: 1) else {
            preconditionFailure("valid demo drivetrain")
        }
        expect(half.deliveredCrankPowerWatts == full.deliveredCrankPowerWatts,
               "efficiency never rescales the input crank-power value")
        expect(abs(half.driveForceNewtons * 2 - full.driveForceNewtons) < 1e-9,
               "demo applies the same model factor only to drive force")
        print("\(checks)/\(checks) efficiency-setting assertions passed")
    }

    static func run(_ watts: Double, grade: Double = 0, seconds: Int = 120) -> IndoorPowerPhysics {
        var physics = IndoorPowerPhysics()
        for _ in 0..<(seconds * 30) { physics.step(watts: watts, grade: grade, seconds: 1.0 / 30) }
        return physics
    }
    static func testTravelStep() {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message); checks += 1
        }
        func close(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a-b) <= tolerance }
        var bike = IndoorPowerPhysics()
        bike.dragArea = 0; bike.rollingCoefficient = 0
        bike.metersPerSecond = 10
        bike.step(watts: 0, grade: 0, seconds: 0.25)
        expect(close(bike.lastTravelMeters, 2.5), "flat constant velocity")
        expect(close(bike.metersPerSecond, 10), "flat velocity")
        bike.step(watts: 0, grade: 0, seconds: 10)
        expect(close(bike.lastTravelMeters, 2.5), "suspended time cap")
        for g in [-0.30,-0.15,-0.08,-0.05,0,0.05,0.08,0.15,0.30] {
            let angle = atan(g)
            let acceleration = -9.80665*sin(angle)
            bike.metersPerSecond = 12
            var traveled = 0.0
            var horizontal = 0.0
            for _ in 0..<200 {
                bike.step(watts: 0, grade: g, seconds: 0.02)
                let step = IndoorTravelStep.constrained(travelMeters: bike.lastTravelMeters, grade: g, availableHorizontal: 10000)
                traveled += step.roadMeters; horizontal += step.horizontalMeters
            }
            expect(close(bike.metersPerSecond, 12 + acceleration*4, 1e-8), "analytic velocity \(g)")
            expect(close(traveled, 12*4 + 0.5*acceleration*16, 1e-8), "analytic distance \(g)")
            expect(close(horizontal, traveled*cos(angle), 1e-8), "horizontal projection \(g)")
            let deltaEnergy = 0.5*bike.massKg*(bike.metersPerSecond*bike.metersPerSecond-144)
            expect(close(deltaEnergy, -bike.massKg*9.80665*g*horizontal, 1e-6), "energy conservation \(g)")
        }
        for g in [-0.3,-0.1,0,0.1,0.3] {
            let s = IndoorTravelStep.constrained(travelMeters: 10, grade: g, availableHorizontal: 5, holdHorizontal: 2)
            expect(close(s.horizontalMeters, 2), "turn hold \(g)")
            expect(close(s.roadMeters, 2*hypot(1,g)), "only actual road distance \(g)")
            let end = IndoorTravelStep.constrained(travelMeters: 10, grade: g, availableHorizontal: 3)
            expect(close(end.horizontalMeters, 3) && close(end.roadMeters, 3*hypot(1,g)), "route end \(g)")
        }
        let missing = IndoorTravelStep.constrained(travelMeters: 10, grade: nil, availableHorizontal: 20)
        expect(missing.roadMeters == 10 && missing.horizontalMeters == 10, "unknown grade neutral projection")
        for s in [IndoorTravelStep.constrained(travelMeters: .nan, grade: 0, availableHorizontal: 20), IndoorTravelStep.constrained(travelMeters: 10, grade: .nan, availableHorizontal: 20), IndoorTravelStep.constrained(travelMeters: 10, grade: nil, availableHorizontal: 20, holdHorizontal: -5), IndoorTravelStep.constrained(travelMeters: 10, grade: 0, availableHorizontal: 0)] {
            expect(s.roadMeters == 0 && s.horizontalMeters == 0, "invalid or blocked no motion")
        }
        bike.metersPerSecond = 0.01
        bike.step(watts: 0, grade: 0.1, seconds: 0.02)
        expect(bike.metersPerSecond == 0, "stops during substep")
        expect(close(bike.lastTravelMeters, 0.5*0.01*0.01/(9.80665*sin(atan(0.1)))), "partial moving time")
        bike.step(watts: 0, grade: 0.1, seconds: 0.02)
        expect(bike.lastTravelMeters == 0, "no creeping uphill")
        bike.step(watts: 250, grade: 0, seconds: 0.02)
        expect(bike.lastTravelMeters > 0, "finite launch")
        bike.step(watts: .nan, grade: 0, seconds: 0.02)
        expect(bike.lastTravelMeters == 0, "invalid tick cannot reuse old distance")
        bike.reset()
        expect(bike.lastTravelMeters == 0 && bike.metersPerSecond == 0, "reset")
        print("\(checks)/\(checks) travel-step assertions passed")
    }

    static func testTravelBoundary() {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message); checks += 1
        }
        var bike = IndoorPowerPhysics()
        bike.metersPerSecond = 10
        bike.step(watts: 250, grade: 0.05, seconds: 0.25)
        let partial = bike.constrainTravel(grade: 0.05, availableHorizontal: 100, holdHorizontal: 1)
        expect(partial.horizontalMeters == 1, "hold position")
        expect(abs(partial.roadMeters - hypot(1, 0.05)) < 1e-9, "actual road distance")
        expect(bike.metersPerSecond == 0 && bike.lastTravelMeters == 0, "hold resets kinetic state")
        for _ in 0..<600 {
            bike.step(watts: 600, grade: -0.1, seconds: 0.1)
            let stopped = bike.constrainTravel(grade: -0.1, availableHorizontal: 100, holdHorizontal: 0)
            expect(stopped.horizontalMeters == 0 && stopped.roadMeters == 0 && bike.kmh == 0, "blocked tick")
        }
        bike.step(watts: 250, grade: 0, seconds: 0.1)
        let resumed = bike.constrainTravel(grade: 0, availableHorizontal: 100)
        expect(resumed.horizontalMeters > 0 && resumed.horizontalMeters < 0.1 && bike.kmh < 2, "launch from rest")
        bike.metersPerSecond = 10
        bike.step(watts: 250, grade: 0, seconds: 0.1)
        let exact = bike.lastTravelMeters
        let end = bike.constrainTravel(grade: 0, availableHorizontal: exact)
        expect(end.horizontalMeters == exact && bike.kmh == 0, "exact endpoint")
        bike.metersPerSecond = 10
        bike.step(watts: 250, grade: 0, seconds: 0.1)
        let moving = bike.metersPerSecond
        let open = bike.constrainTravel(grade: nil, availableHorizontal: 100)
        expect(open.roadMeters > 0 && bike.metersPerSecond == moving, "open road preserves speed")
        let invalid = bike.constrainTravel(grade: 0, availableHorizontal: .nan)
        expect(invalid.roadMeters == 0 && bike.kmh == 0, "invalid geometry fails closed")
        bike.metersPerSecond = 10
        bike.step(watts: 0, grade: -0.1, seconds: 0.1)
        let past = bike.constrainTravel(grade: -0.1, availableHorizontal: -1)
        expect(past.roadMeters == 0 && bike.kmh == 0, "past route end")
        print("\(checks)/\(checks) boundary assertions passed")
    }

    static func main() {
        testEfficiencySetting()
        testTravelBoundary()
        testTravelStep()
        let low = run(100), high = run(250)
        precondition(low.kmh > 15 && high.kmh > low.kmh + 5)
        precondition(run(0).kmh == 0)
        precondition(run(250, grade: 0.05).kmh < high.kmh)
        precondition(run(0, grade: -0.05).kmh > 5)
        var moving = low
        for _ in 0..<300 { moving.step(watts: 250, grade: 0, seconds: 1.0 / 30) }
        precondition(moving.kmh > low.kmh)
        let before = moving.kmh
        for _ in 0..<300 { moving.step(watts: 0, grade: 0, seconds: 1.0 / 30) }
        precondition(moving.kmh < before && moving.kmh >= 0)
        moving.reset()
        precondition(moving.kmh == 0)
        moving.step(watts: .nan, grade: 0, seconds: 1)
        precondition(moving.kmh == 0)
        // BX-025: independently solve force balance, not a stored speed.
        precondition(run(2500, grade: -0.30).kmh > 100)
        do {
            func equilibrium(watts: Double, grade: Double, mass: Double = 90) -> Double {
                let theta = atan(grade)
                let constant = mass * 9.80665 * (sin(theta) + 0.006 * cos(theta))
                var lo = 0.0001, hi = 100.0
                for _ in 0..<100 {
                    let v = (lo + hi) / 2
                    let force = watts * 0.96 / v - constant - 0.5 * 1.225 * 0.4 * v * v
                    if force > 0 { lo = v } else { hi = v }
                }
                return (lo + hi) / 2
            }
            for (w, g) in [(100.0, 0.0), (250, 0), (250, 0.05), (250, -0.05), (2500, -0.30)] {
                let p = run(w, grade: g, seconds: 300)
                precondition(abs(p.metersPerSecond - equilibrium(watts: w, grade: g)) < 0.03)
            }
            var dynamic = run(250)
            let level = dynamic.metersPerSecond
            dynamic.step(watts: 250, grade: 0.06, seconds: 0.02)
            precondition(dynamic.metersPerSecond < level && dynamic.metersPerSecond > level - 0.15)
            let uphill = dynamic.metersPerSecond
            dynamic.step(watts: 250, grade: -0.06, seconds: 0.02)
            precondition(dynamic.metersPerSecond > uphill && dynamic.metersPerSecond < uphill + 0.15)
            var noDrag = IndoorPowerPhysics()
            noDrag.dragArea = 0
            noDrag.rollingCoefficient = 0
            noDrag.metersPerSecond = 4
            let m = noDrag.massKg, v0 = noDrag.metersPerSecond, g = 0.08
            var distance = 0.0
            for _ in 0..<500 {
                let old = noDrag.metersPerSecond
                noDrag.step(watts: 0, grade: -g, seconds: 0.02)
                distance += (old + noDrag.metersPerSecond) / 2 * 0.02
            }
            let deltaEnergy = m / 2 * (pow(noDrag.metersPerSecond, 2) - pow(v0, 2))
            precondition(abs(deltaEnergy - m * 9.80665 * sin(atan(g)) * distance) < 0.000001)
            func transient(_ dt: Double, mass: Double = 90) -> Double {
                var p = IndoorPowerPhysics()
                p.massKg = mass
                for _ in 0..<Int(20 / dt) { p.step(watts: 250, grade: 0.05, seconds: dt) }
                return p.metersPerSecond
            }
            for dt in [0.01, 0.02, 1.0 / 30, 0.1] {
                precondition(abs(transient(dt) - transient(0.005)) < 0.1)
            }
            precondition(transient(0.02, mass: 120) < transient(0.02, mass: 80))
            precondition(transient(0.02, mass: 300) < transient(0.02, mass: 250))
            var fast = IndoorPowerPhysics()
            fast.metersPerSecond = 100
            fast.step(watts: 0, grade: -0.05, seconds: 0.25)
            precondition(fast.metersPerSecond > 0 && fast.metersPerSecond < 100)
            var launch = IndoorPowerPhysics()
            launch.step(watts: 2500, grade: 0, seconds: 0.02)
            precondition(launch.metersPerSecond <= 350.0 / 90 * 0.02 && launch.metersPerSecond > 0)
            let old = launch.metersPerSecond
            launch.massKg = .nan
            launch.step(watts: 250, grade: 0, seconds: 0.02)
            precondition(launch.metersPerSecond == old)
        }
        typealias Sample = IndoorGradeProfile.Sample
        let ramp = stride(from: 0.0, through: 200.0, by: 5.0).map {
            Sample(meters: $0, elevation: 400 + 0.06 * $0)
        }
        for x in stride(from: 30.0, through: 170.0, by: 2.5) {
            precondition(abs((IndoorGradeProfile.grade(at: x, samples: ramp) ?? -1) - 0.06) < 0.00001)
        }
        let noisy = ramp.enumerated().map { i, sample in
            Sample(meters: sample.meters, elevation: sample.elevation + (i.isMultiple(of: 2) ? 0.6 : -0.6))
        }
        for x in stride(from: 30.0, through: 170.0, by: 2.5) {
            precondition(abs((IndoorGradeProfile.grade(at: x, samples: noisy) ?? -1) - 0.06) < 0.035)
        }
        let spike = ramp.enumerated().map { i, sample in
            Sample(meters: sample.meters, elevation: sample.elevation + (i == 20 ? 35 : 0))
        }
        precondition(abs((IndoorGradeProfile.grade(at: 100, samples: spike) ?? -1) - 0.06) < 0.005)
        let uneven = [0.0, 3, 10, 25, 29, 48, 70, 95, 120, 150, 200].map {
            Sample(meters: $0, elevation: 500 + 0.06 * $0)
        }
        precondition(abs((IndoorGradeProfile.grade(at: 85, samples: uneven) ?? -1) - 0.06) < 0.00001)
        let gap = ramp.filter { $0.meters < 50 || $0.meters > 130 }
        precondition(IndoorGradeProfile.grade(at: 90, samples: gap) == nil)
        precondition(IndoorGradeProfile.grade(at: 100, samples: []) == nil)
        typealias O = IndoorGradeProfile.Observation
        let observations = [O(meters: 0, elevation: 100), O(meters: 30, elevation: 101.5), O(meters: 60, elevation: 103), O(meters: 90, elevation: nil), O(meters: 120, elevation: 106), O(meters: 150, elevation: 107.5)]
        for x in [15.0, 45, 135] {
            precondition(abs((IndoorGradeProfile.grade(at: x, observations: observations) ?? -1) - 0.05) < 0.000001)
        }
        for x in [75.0, 90, 105] {
            precondition(IndoorGradeProfile.grade(at: x, observations: observations) == nil)
        }
        precondition(IndoorGradeProfile.grade(at: 15, observations: []) == nil)
        precondition(IndoorGradeProfile.grade(at: .nan, observations: observations) == nil)
        precondition(IndoorGradeProfile.grade(at: 15, observations: Array(observations.reversed())) == nil)
        precondition(IndoorGradeProfile.grade(at: 30, observations: [O(meters: 0, elevation: 100), O(meters: 30, elevation: 101), O(meters: 30, elevation: 200), O(meters: 60, elevation: 103)]) == nil)
        precondition(IndoorGradeProfile.grade(at: 30, observations: [O(meters: 0, elevation: 100), O(meters: 30, elevation: .nan), O(meters: 60, elevation: 103)]) == nil)
        precondition(IndoorGradeProfile.grade(at: 35, observations: [O(meters: 0, elevation: 100), O(meters: 70, elevation: 103)]) == nil)
        precondition(IndoorGradeProfile.grade(at: 30, observations: [O(meters: 0, elevation: 100), O(meters: 30, elevation: nil), O(meters: 30, elevation: 101.5), O(meters: 60, elevation: 103)]) == nil)
        print("13/13 explicit elevation-gap assertions passed")
        let hill = ramp.map { s in
            Sample(meters: s.meters, elevation: 400 + max(0, min(80, s.meters - 40)) * 0.08 - max(0, s.meters - 120) * 0.05)
        }
        precondition(abs(IndoorGradeProfile.grade(at: 5, samples: hill) ?? -1) < 0.001)
        precondition(abs((IndoorGradeProfile.grade(at: 80, samples: hill) ?? -1) - 0.08) < 0.001)
        precondition(abs((IndoorGradeProfile.grade(at: 170, samples: hill) ?? -1) + 0.05) < 0.001)
        let steep = ramp.map { Sample(meters: $0.meters, elevation: 400 + $0.meters * 0.25) }
        precondition(abs((IndoorGradeProfile.grade(at: 100, samples: steep) ?? -1) - 0.25) < 0.001)
        precondition(run(250, grade: 0.25).kmh < run(250, grade: 0.06).kmh)
        // Equilibrium is not a hard 46 km/h cap: stronger watts must
        // drive higher speeds with the same model assumptions.
        let w500 = run(500), w750 = run(750), w1000 = run(1000)
        precondition(w500.kmh > 40 && w500.kmh < 46)
        precondition(w750.kmh > 46 && w750.kmh > w500.kmh)
        precondition(w1000.kmh > 50 && w1000.kmh > w750.kmh)
        precondition(run(0, grade: -0.15).kmh > 46)
        print(String(format: "High-power equilibrium: 500 W %.2f, 750 W %.2f, 1000 W %.2f km/h", w500.kmh, w750.kmh, w1000.kmh))
        print("Spatial grade regression assertions passed")
        print(String(format: "Indoor physics: 100 W %.2f km/h; 250 W %.2f km/h", low.kmh, high.kmh))
    }
}
