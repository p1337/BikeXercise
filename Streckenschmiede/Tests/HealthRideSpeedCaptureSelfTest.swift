import Foundation

@main struct HealthRideSpeedCaptureSelfTest {
    static func main() throws {
        var n = 0
        func check(_ actual: Bool, _ label: String) { precondition(actual, label); n += 1 }
        func evidence(_ speedKmh: Double, _ accuracyKmh: Double?, horizontal: Double = 5, simulation: Bool? = nil) -> HealthRideSpeedCapture {
            var value = HealthRideSpeedCapture()
            value.record(speedMetersPerSecond: speedKmh/3.6, speedAccuracyMetersPerSecond: accuracyKmh.map { $0/3.6 }, horizontalAccuracyMeters: horizontal, softwareSimulated: simulation)
            return value
        }
        check(HealthRideSpeedCapture().assessment == .incompleteOrUncertain, "no samples")
        check(evidence(69.9,0).assessment == .belowLimitWithMeasuredEvidence, "69.9 confirmed")
        check(evidence(69.9,0.05).assessment == .belowLimitWithMeasuredEvidence, "below threshold interval")
        check(evidence(69.9,0.1).assessment == .incompleteOrUncertain, "touches 70")
        check(evidence(70,0).assessment == .atOrAboveLimit, "exactly 70")
        check(evidence(70.1,0).assessment == .atOrAboveLimit, "70.1 confirmed")
        check(evidence(72,3).assessment == .incompleteOrUncertain, "uncertain isolated 72")
        check(evidence(72,1).assessment == .atOrAboveLimit, "above 70 even lower estimate")
        check(evidence(72,nil).assessment == .incompleteOrUncertain, "unknown accuracy")
        check(evidence(30,-1).assessment == .incompleteOrUncertain, "invalid accuracy")
        check(evidence(30,0,horizontal:40).assessment == .incompleteOrUncertain, "existing raw quality cutoff")
        check(evidence(30,0,simulation:true).assessment == .simulated, "software simulated")
        check(evidence(-1,nil,simulation:true).assessment == .simulated, "simulation even invalid speed")
        for invalid in [Double.nan, .infinity, -.infinity, -1] {
            check(evidence(invalid,0).assessment == .incompleteOrUncertain, "invalid raw speed")
            check(evidence(30,invalid).assessment == .incompleteOrUncertain, "invalid accuracy")
            check(evidence(30,0,horizontal:invalid).assessment == .incompleteOrUncertain, "invalid horizontal quality")
        }
        var value = evidence(21.6,0.1)
        // This raw 130 km/h fix might be rejected by the existing GPX filter.
        // Capture runs before that filter, so it cannot hide from export safety.
        value.record(speedMetersPerSecond:130/3.6,speedAccuracyMetersPerSecond:0.1,horizontalAccuracyMeters:5,softwareSimulated:false)
        check(value.assessment == .atOrAboveLimit,"rejected route point still counted")
        check(value.rawObservationCount == 2,"raw count")
        check(abs((value.maximumReportedKmh ?? 0)-130) < 1e-7,"raw max preserved")
        value.record(speedMetersPerSecond:21.6/3.6,speedAccuracyMetersPerSecond:0.1,horizontalAccuracyMeters:5,softwareSimulated:false)
        check(value.assessment == .atOrAboveLimit,"later lower speed does not erase maximum")
        var gap = evidence(20,0)
        gap.markCoverageGap()
        check(gap.assessment == .incompleteOrUncertain,"recovered missing coverage")
        for item in [value,gap,evidence(69.9,0),evidence(72,3),evidence(20,0,simulation:true)] {
            let recovered = try JSONDecoder().decode(HealthRideSpeedCapture.self, from: JSONEncoder().encode(item))
            check(recovered == item,"roundtrip")
            check(recovered.assessment == item.assessment,"recovery assessment")
        }
        struct OptionalEnvelope: Codable { var healthSpeedEvidence: HealthRideSpeedCapture? = nil }
        let old = try JSONDecoder().decode(OptionalEnvelope.self, from: Data("{}".utf8))
        check(old.healthSpeedEvidence == nil,"missing old field remains unknown")
        // Sweep across speed and accuracy combinations. Only an entirely
        // below-cutoff measured interval may have the below-limit label.
        for tenths in 0...1000 {
            let speed = Double(tenths)/10
            for accuracy in [0.0,0.05,0.1,0.5,1.0,3.0,nil] as [Double?] {
                let item = evidence(speed,accuracy)
                if let accuracy {
                    let upper = speed+accuracy
                    let lower = max(0,speed-accuracy)
                    let expected: HealthRideSpeedCapture.Assessment = lower >= 70-1e-9 ? .atOrAboveLimit : upper >= 70-1e-9 ? .incompleteOrUncertain : .belowLimitWithMeasuredEvidence
                    check(item.assessment == expected,"threshold sweep")
                } else { check(item.assessment == .incompleteOrUncertain,"unknown accuracy sweep") }
            }
        }
        print("\(n)/\(n) Health ride speed capture assertions passed")
    }
}
