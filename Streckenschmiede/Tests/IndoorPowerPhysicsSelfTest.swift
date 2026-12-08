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
        print(String(format: "Indoor physics: 100 W %.2f km/h; 250 W %.2f km/h", low.kmh, high.kmh))
    }
}
