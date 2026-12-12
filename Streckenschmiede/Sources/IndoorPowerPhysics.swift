import Foundation

/// Shared, persisted model input. A strictly positive factor also keeps the
/// crank-side trainer-load conversion defined. This is not sensor calibration.
enum IndoorEfficiencySetting {
    static let defaultValue = 0.96
    static let range = 0.01...1.0

    static func isValid(_ value: Double) -> Bool {
        value.isFinite && range.contains(value)
    }

    static func resolved(_ value: Double) -> Double {
        isValid(value) ? value : defaultValue
    }
}

/// SI force model. Watts are crank-side power; efficiency is a model
/// assumption. Calm air, translational total mass, and a finite launch force
/// are explicit assumptions, not measurements of the rider or trainer.
struct IndoorPowerPhysics {
    var metersPerSecond: Double = 0
    private(set) var lastTravelMeters: Double = 0
    private(set) var lastDemoDrivetrainOutput: IndoorDemoDrivetrain.Output?
    var massKg: Double = 90
    var rollingCoefficient: Double = 0.006
    var dragArea: Double = 0.40
    var efficiency: Double = IndoorEfficiencySetting.defaultValue
    var airDensity: Double = 1.225

    /// Apply the saved setting at an explicit ride start. Return the same
    /// resolved value so an invalid preference can be repaired persistently.
    @discardableResult
    mutating func configureEfficiency(_ savedValue: Double) -> Double {
        efficiency = IndoorEfficiencySetting.resolved(savedValue)
        return efficiency
    }

    mutating func step(watts: Double, grade: Double, seconds: Double,
                       demoDrivetrain: IndoorDemoDrivetrain? = nil) {
        lastTravelMeters = 0
        lastDemoDrivetrainOutput = nil
        guard watts.isFinite, grade.isFinite, seconds.isFinite, seconds > 0,
              massKg.isFinite, massKg > 0,
              rollingCoefficient.isFinite, rollingCoefficient >= 0,
              dragArea.isFinite, dragArea >= 0,
              airDensity.isFinite, airDensity >= 0,
              efficiency.isFinite, (0...1).contains(efficiency) else { return }
        let angle = atan(grade) // grade = elevation change / horizontal distance
        let gravity = massKg * 9.80665 * sin(angle)
        let rolling = massKg * 9.80665 * rollingCoefficient * cos(angle)
        let power = max(0, watts) * efficiency
        let dragCoefficient = 0.5 * airDensity * dragArea
        var v = max(0, metersPerSecond.isFinite ? metersPerSecond : 0)
        var travel = 0.0
        // A suspended timer must not invent elapsed ride time.
        var remaining = min(0.25, seconds)
        while remaining > 1e-9 {
            let dt = min(remaining, 0.02)
            // Low-speed regularization and finite launch force (350 N model
            // assumption); no equilibrium-speed lookup or virtual speed cap.
            let drive: Double
            if let demoDrivetrain {
                guard let output = demoDrivetrain.output(speedMetersPerSecond: v,
                    requestedWatts: max(0, watts), efficiency: efficiency) else { return }
                drive = output.driveForceNewtons
            } else {
                // Preserve the existing measured-power and unmodeled paths.
                drive = min(350, power / max(0.7, v))
            }
            let acceleration = (drive - gravity - rolling) / massKg
            let rawVelocity = v + acceleration * dt
            let freeVelocity = max(0, rawVelocity)
            // Implicit quadratic drag: vNew + k*vNew^2 = freeVelocity.
            // This dissipates energy even for large drag or fast descents,
            // without a numerical sign reversal or arbitrary speed ceiling.
            let k = dragCoefficient / massKg * dt
            let discriminant = 1 + 4 * k * freeVelocity
            guard rawVelocity.isFinite, freeVelocity.isFinite, discriminant.isFinite, discriminant >= 1 else { return }
            let next = freeVelocity / ((1 + sqrt(discriminant)) * 0.5)
            guard next.isFinite else { return }
            // Integrate speed over the same bounded substeps. If the bike
            // stops during the substep, don't count the remaining standstill.
            let movingTime = rawVelocity < 0 && acceleration < 0 ? min(dt, v / -acceleration) : dt
            travel += (v + next) * 0.5 * movingTime
            guard travel.isFinite else { return }
            v = next
            remaining -= dt
        }
        metersPerSecond = v
        lastTravelMeters = travel
        lastDemoDrivetrainOutput = demoDrivetrain?.output(speedMetersPerSecond: v,
            requestedWatts: max(0, watts), efficiency: efficiency)
    }

    var kmh: Double { metersPerSecond * 3.6 }
    mutating func reset() { metersPerSecond = 0; lastTravelMeters = 0; lastDemoDrivetrainOutput = nil }

    /// A route/turn boundary is an actual virtual stop, not a speed limit.
    /// Keep the distance already traveled, but discard untraveled kinetic state.
    mutating func constrainTravel(grade: Double?, availableHorizontal: Double,
                                  holdHorizontal: Double? = nil) -> IndoorTravelStep {
        let progress = IndoorTravelStep.constrained(travelMeters: lastTravelMeters,
            grade: grade, availableHorizontal: availableHorizontal, holdHorizontal: holdHorizontal)
        guard availableHorizontal.isFinite, holdHorizontal.map({ $0.isFinite }) ?? true,
              grade.map({ $0.isFinite }) ?? true else {
            reset()
            return progress
        }
        let boundary = max(0, min(availableHorizontal, holdHorizontal ?? availableHorizontal))
        if progress.horizontalMeters >= boundary {
            reset()
        }
        return progress
    }
}

/// Grade is rise / horizontal distance. Virtual speed is along the road;
/// map geometry and turn distances remain horizontal. Nil grade is a neutral
/// simulation assumption, not a measured flat road. Video uses its own course.
struct IndoorTravelStep {
    let roadMeters: Double
    let horizontalMeters: Double

    static func constrained(travelMeters: Double, grade: Double?, availableHorizontal: Double,
                            holdHorizontal: Double? = nil) -> Self {
        guard travelMeters.isFinite, travelMeters > 0,
              availableHorizontal.isFinite, availableHorizontal > 0,
              grade.map({ $0.isFinite }) ?? true,
              holdHorizontal.map({ $0.isFinite }) ?? true else {
            return .init(roadMeters: 0, horizontalMeters: 0)
        }
        let factor = hypot(1, grade ?? 0)
        let desired = travelMeters / factor
        let available = min(availableHorizontal, max(0, holdHorizontal ?? availableHorizontal))
        let horizontal = min(desired, available)
        return .init(roadMeters: min(travelMeters, horizontal * factor), horizontalMeters: horizontal)
    }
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
