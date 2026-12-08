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


/// A distance-weighted robust slope estimate. Uniform spatial samples avoid
/// overweighting dense GPS points; median pairwise slopes reject isolated
/// altitude spikes. No interpolation across an unobserved gap over 60 m.
enum IndoorGradeProfile {
    struct Sample {
        let meters: Double
        let elevation: Double
    }

    struct Observation {
        let meters: Double
        let elevation: Double?
    }

    /// Explicitly absent heights separate observed sections, even when
    /// the remaining points would be close enough for interpolation.
    static func grade(at position: Double, observations: [Observation]) -> Double? {
        guard position.isFinite else { return nil }
        var sections: [[Sample]] = []
        var current: [Sample] = []
        var previousDistance = -Double.infinity
        for observation in observations {
            let distance = observation.meters
            guard distance.isFinite, distance >= previousDistance else { return nil }
            previousDistance = distance
            guard let elevation = observation.elevation, elevation.isFinite,
                  (-1000...10000).contains(elevation) else {
                if distance == position { return nil }
                if !current.isEmpty { sections.append(current); current = [] }
                continue
            }
            if let last = current.last {
                if distance == last.meters {
                    guard elevation == last.elevation else { return nil }
                    continue
                }
                if distance - last.meters > 60 {
                    sections.append(current); current = []
                }
            }
            current.append(Sample(meters: distance, elevation: elevation))
        }
        if !current.isEmpty { sections.append(current) }
        let candidates = sections.filter { section in
            guard let first = section.first, let last = section.last else { return false }
            return position >= first.meters && position <= last.meters
        }
        guard candidates.count == 1 else { return nil }
        return grade(at: position, samples: candidates[0])
    }

    static func grade(at position: Double, samples: [Sample],
                      windowMeters: Double = 60) -> Double? {
        guard position.isFinite, windowMeters.isFinite, windowMeters >= 20,
              windowMeters <= 200 else { return nil }
        let sorted = samples.filter {
            $0.meters.isFinite && $0.elevation.isFinite && (-1000...10000).contains($0.elevation)
        }.sorted { $0.meters < $1.meters }
        var unique: [Sample] = []
        for sample in sorted {
            if let last = unique.last, sample.meters - last.meters < 0.01 { continue }
            unique.append(sample)
        }
        guard let first = unique.first, let last = unique.last,
              position >= first.meters, position <= last.meters else { return nil }
        // Restrict to the contiguous observed section containing the rider.
        var lower = first.meters, upper = last.meters
        for (a, b) in zip(unique, unique.dropFirst()) where b.meters - a.meters > 60 {
            if position > a.meters && position < b.meters { return nil }
            if b.meters <= position { lower = max(lower, b.meters) }
            if a.meters >= position { upper = min(upper, a.meters) }
        }
        let left = max(lower, position - windowMeters / 2)
        let right = min(upper, position + windowMeters / 2)
        guard right - left >= 20 else { return nil }

        func height(at x: Double) -> Double? {
            guard let i = unique.firstIndex(where: { $0.meters >= x }) else { return nil }
            let b = unique[i]
            if abs(b.meters - x) < 1e-8 { return b.elevation }
            guard i > 0 else { return nil }
            let a = unique[i - 1]
            let span = b.meters - a.meters
            guard span > 0, span <= 60 else { return nil }
            return a.elevation + (b.elevation - a.elevation) * (x - a.meters) / span
        }
        let count = max(4, Int(ceil((right - left) / 5)))
        var uniform: [Sample] = []
        for i in 0...count {
            let x = i == count ? right : left + (right - left) * Double(i) / Double(count)
            guard let z = height(at: x) else { return nil }
            uniform.append(Sample(meters: x, elevation: z))
        }
        var slopes: [Double] = []
        for i in uniform.indices {
            for j in uniform.indices where j > i {
                let dx = uniform[j].meters - uniform[i].meters
                if dx >= 10 {
                    slopes.append((uniform[j].elevation - uniform[i].elevation) / dx)
                }
            }
        }
        guard !slopes.isEmpty else { return nil }
        slopes.sort()
        let mid = slopes.count / 2
        let value = slopes.count.isMultiple(of: 2) ?
            (slopes[mid - 1] + slopes[mid]) / 2 : slopes[mid]
        return value.isFinite && abs(value) <= 0.30 ? value : nil
    }
}
