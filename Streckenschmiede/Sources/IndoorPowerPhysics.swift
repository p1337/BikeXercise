import Foundation

/// SI model: kinetic energy, drivetrain efficiency, gravity, rolling
/// resistance and aerodynamic drag. Defaults are explicitly assumptions,
/// not a measured rider or a claim about a particular trainer.
struct IndoorPowerPhysics {
    var metersPerSecond: Double = 0
    var massKg: Double = 90
    var rollingCoefficient: Double = 0.006
    var dragArea: Double = 0.40
    var efficiency: Double = 0.96
    var airDensity: Double = 1.225
    static let maximumSpeed = 100.0 / 3.6

    mutating func step(watts: Double, grade: Double, seconds: Double) {
        guard watts.isFinite, grade.isFinite, seconds.isFinite, seconds > 0 else { return }
        let m = min(250, max(35, massKg))
        let angle = atan(min(0.30, max(-0.30, grade)))
        let gravity = m * 9.80665 * sin(angle)
        let rolling = m * 9.80665 * max(0, rollingCoefficient) * cos(angle)
        let power = max(0, min(2500, watts)) * min(1, max(0.5, efficiency))
        var v = min(Self.maximumSpeed, max(0, metersPerSecond.isFinite ? metersPerSecond : 0))
        var remaining = min(0.25, seconds)
        while remaining > 0 {
            let dt = min(remaining, 0.02)
            // Bound launch torque rather than divide power by zero.
            let drive = min(350, power / max(0.7, v))
            let drag = 0.5 * max(0, airDensity) * max(0, dragArea) * v * v
            let acceleration = (drive - gravity - rolling - drag) / m
            v = min(Self.maximumSpeed, max(0, v + acceleration * dt))
            remaining -= dt
            if remaining < 1e-9 { break }
        }
        metersPerSecond = v
    }

    var kmh: Double { metersPerSecond * 3.6 }
    mutating func reset() { metersPerSecond = 0 }
}
