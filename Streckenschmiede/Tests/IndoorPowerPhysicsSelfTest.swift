import Foundation

@main
struct IndoorPowerPhysicsSelfTest {
    static func run(_ watts: Double, grade: Double = 0, seconds: Int = 120) -> IndoorPowerPhysics {
        var physics = IndoorPowerPhysics()
        for _ in 0..<(seconds * 30) { physics.step(watts: watts, grade: grade, seconds: 1.0 / 30) }
        return physics
    }
    static func main() {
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
        precondition(run(2500, grade: -0.30).kmh <= 100.0001)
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
