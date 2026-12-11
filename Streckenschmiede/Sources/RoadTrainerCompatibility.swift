import Foundation

enum RoadTrainerMode: String, CaseIterable, Hashable {
    case simulation
    case resistance
    case power
}

/// A mode is eligible only when its advertised capabilities and target range
/// support commands the adapter can actually encode. This never selects a
/// different peripheral or authorizes a new control session.
enum RoadTrainerModePolicy {
    static func candidates(capabilities: FTMSTargetCapabilities,
                           resistanceRange: FTMSValueRange?,
                           powerRange: FTMSValueRange?) -> [RoadTrainerMode] {
        var result: [RoadTrainerMode] = []
        if capabilities.indoorBikeSimulation { result.append(.simulation) }
        if capabilities.resistance, let resistanceRange,
           RoadTrainerResistanceRamp(range: resistanceRange) != nil {
            result.append(.resistance)
        }
        if capabilities.power, let powerRange,
           RoadTrainerPowerRamp(range: powerRange) != nil {
            result.append(.power)
        }
        return result
    }

    static func nextCandidate(from candidates: [RoadTrainerMode],
                              attempted: Set<RoadTrainerMode>) -> RoadTrainerMode? {
        candidates.first { !attempted.contains($0) }
    }

    static func permitsFallback(result: FTMSControlResult, command: FTMSControlCommand,
                                mode: RoadTrainerMode) -> Bool {
        guard result == .opcodeNotSupported || result == .invalidParameter else { return false }
        switch (mode, command) {
        case (.simulation, .setSimulationGrade), (.resistance, .setResistance), (.power, .setPower):
            return true
        default:
            return false
        }
    }
}

/// Relative, uncalibrated resistance in the trainer's own FTMS units; never
/// interpreted as watts or a measured brake torque. Only acknowledged targets
/// on the advertised 0.1-resolution wire grid advance the upward command ramp.
struct RoadTrainerResistanceRamp {
    let initialValue: Double
    private let lowerUnits: Int
    private let upperUnits: Int
    private let incrementUnits: Int
    private(set) var confirmedValue: Double?
    private var confirmedUnits: Int?
    private var confirmedAt: TimeInterval?

    init?(range: FTMSValueRange) {
        guard let lower = Self.wireUnits(range.minimum, maximum: Int(Int16.max)),
              let maximum = Self.wireUnits(range.maximum, maximum: Int(Int16.max)),
              let advertisedIncrement = Self.wireUnits(range.increment, maximum: Int(UInt16.max)),
              maximum > lower else { return nil }
        let increment = max(1, advertisedIncrement)
        let steps = (maximum - lower) / increment
        guard steps > 0 else { return nil }
        lowerUnits = lower
        upperUnits = lower + steps * increment
        incrementUnits = increment
        initialValue = Double(lower) / 10
    }

    /// Call only after write completion and the matching FTMS success response.
    @discardableResult
    mutating func confirm(value: Double, at now: TimeInterval) -> Bool {
        guard let units = Self.wireUnits(value, maximum: Int(Int16.max)),
              units >= lowerUnits, units <= upperUnits,
              (units - lowerUnits) % incrementUnits == 0,
              now.isFinite, now >= 0,
              confirmedAt.map({ now >= $0 }) ?? true else { return false }
        confirmedUnits = units
        confirmedValue = Double(units) / 10
        confirmedAt = now
        return true
    }

    func next(requestedFraction: Double, at now: TimeInterval) -> Double? {
        guard let desired = quantizedUnits(fraction: requestedFraction),
              let previous = confirmedUnits, let confirmedAt,
              now.isFinite, now >= confirmedAt, now - confirmedAt >= 0.25 else { return nil }
        let age = now - confirmedAt
        // A reduction can use the whole advertised range after the minimum
        // interval; it never waits for the upward ramp, even with a stale ACK.
        if desired < previous { return Double(desired) / 10 }
        // A delayed frame/ACK does not accumulate permission for a larger rise.
        if age > 2 { return Double(previous) / 10 }
        if desired > previous {
            let span = upperUnits - lowerUnits
            let maximumRise = max(incrementUnits, Int(floor(Double(span) * 0.02)))
            let budget = Double(maximumRise) * (min(age, 0.5) / 0.5)
            let steps = Int(floor(budget / Double(incrementUnits) + 1e-9))
            let candidate = min(desired, previous + steps * incrementUnits)
            if candidate > previous { return Double(candidate) / 10 }
        }
        return age >= 1 ? Double(previous) / 10 : nil
    }

    func quantizedTarget(fraction: Double) -> Double? {
        guard let units = quantizedUnits(fraction: fraction) else { return nil }
        return Double(units) / 10
    }

    private func quantizedUnits(fraction: Double) -> Int? {
        guard fraction.isFinite, (0...1).contains(fraction) else { return nil }
        let count = (upperUnits - lowerUnits) / incrementUnits
        let steps = min(count, max(0, Int(floor(fraction * Double(count) + 1e-9))))
        return lowerUnits + steps * incrementUnits
    }

    private static func wireUnits(_ value: Double, maximum: Int) -> Int? {
        guard value.isFinite, value >= 0 else { return nil }
        let scaled = value * 10
        guard scaled.isFinite, scaled <= Double(maximum) else { return nil }
        let integral = scaled.rounded()
        guard abs(scaled - integral) <= 1e-8 else { return nil }
        return Int(integral)
    }
}
