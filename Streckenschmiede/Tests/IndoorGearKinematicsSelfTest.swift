import Foundation

@main
struct IndoorGearKinematicsSelfTest {
    static func main() {
        var assertions = 0
        func check(_ condition: @autoclosure () -> Bool, _ label: String) {
            assertions += 1
            guard condition() else { fatalError(label) }
        }
        let calc = IndoorGearKinematics.coupledCadenceRPM
        let wheel = 2.1
        let ratios = [48, 40, 34, 28, 24, 21, 18, 15, 13, 11].map { 40.0 / Double($0) }
        // Independent expected crank revolutions over one minute.
        for speed in [0.0, 5, 15, 25, 40, 70, 120] {
            for circumference in [0.8, 1.5, 2.1, 2.8] {
                for watts in [1.0, 25, 150, 1000] {
                    var previous = Double.infinity
                    for (index, teeth) in [48, 40, 34, 28, 24, 21, 18, 15, 13, 11].enumerated() {
                        let expected = speed * 1000 / 60 / circumference * Double(teeth) / 40
                        let rpm = calc(speed, circumference, ratios[index], watts)
                        check(rpm != nil, "valid inputs")
                        check(abs((rpm ?? -.infinity) - expected) < 1e-9, "wheel/tooth conversion")
                        check((rpm ?? .infinity) <= previous, "higher gear lowers coupled cadence at fixed speed")
                        previous = rpm ?? .infinity
                    }
                }
            }
        }
        check(abs((calc(36, 2, 2, 200) ?? 0) - 150) < 1e-12, "known SI example")
        check(calc(0, wheel, 2, 100) == 0, "at rest")
        check(calc(25, nil, 2, 100) == nil, "no invented wheel")
        for x in [-Double.infinity, -1, 0, Double.nan, Double.infinity] {
            check(calc(25, wheel, 2, x) == nil, "coasting or invalid power")
            check(calc(25, x, 2, 100) == nil, "invalid wheel")
            check(calc(25, wheel, x, 100) == nil, "invalid ratio")
            if x != 0 { check(calc(x, wheel, 2, 100) == nil, "invalid speed") }
        }
        check(calc(Double.greatestFiniteMagnitude, Double.leastNonzeroMagnitude, 1, 100) == nil, "overflow cannot be displayed")
        print("Indoor gear kinematics: \(assertions)/\(assertions) assertions passed")
    }
}
