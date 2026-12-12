import Foundation

/// Intersect established model limits with the advertised FTMS wire grid.
/// Model evidence only restricts an existing capability; it never grants one.
/// The D100's published bounds are 600 W and 6% uphill simulation. Negative
/// load/grade is not enabled by those upper limits.
enum TrainerTargetLimitPolicy {
    enum Failure: Error { case noPermittedTarget }

    static func powerRange(_ advertised: FTMSValueRange?, isD100: Bool) -> FTMSValueRange? {
        guard let advertised else { return nil }
        guard isD100 else { return advertised }
        return intersection(advertised, lower: 0, upper: 600, resolution: 1)
    }

    static func inclinationRange(_ advertised: FTMSValueRange?, isD100: Bool) -> FTMSValueRange? {
        guard let advertised else { return nil }
        return intersection(advertised, lower: isD100 ? 0 : -10,
                            upper: isD100 ? 6 : 15, resolution: 0.1)
    }

    static func simulationRange(isD100: Bool) -> FTMSValueRange {
        FTMSValueRange(minimum: isD100 ? 0 : -10, maximum: isD100 ? 6 : 15, increment: 0.5)
    }

    /// Unknown models keep the existing codec/range behaviour. For an
    /// identified D100, normalize before encoding and before workout ownership
    /// records its target, so the pending target and eventual ACK agree.
    static func normalized(_ command: FTMSControlCommand, isD100: Bool,
                           powerRange: FTMSValueRange?, inclinationRange: FTMSValueRange?) throws -> FTMSControlCommand {
        guard isD100 else { return command }
        switch command {
        case .setPower(let watts):
            guard let powerRange else { throw FTMSControlError.rangeUnavailable }
            guard let allowed = self.powerRange(powerRange, isD100: true) else {
                throw Failure.noPermittedTarget
            }
            return .setPower(Int(try target(Double(watts), range: allowed).rounded()))
        case .setInclination(let percent):
            guard let inclinationRange else { throw FTMSControlError.rangeUnavailable }
            guard let allowed = self.inclinationRange(inclinationRange, isD100: true) else {
                throw Failure.noPermittedTarget
            }
            return .setInclination(try target(percent, range: allowed))
        case .setSimulationGrade(let percent):
            guard percent.isFinite else { throw FTMSControlError.outOfRange }
            // Simulation has its own 0.01% wire resolution, independent of the
            // optional inclination characteristic and the UI's 0.5% buttons.
            return .setSimulationGrade((min(6, max(0, percent)) * 100).rounded() / 100)
        default: return command
        }
    }

    /// Last check on the encoded value, after any codec rounding. This cannot
    /// turn an unsupported/missing capability into an authorized command.
    static func validateWire(_ command: FTMSControlCommand, isD100: Bool) throws {
        guard isD100 else { return }
        switch command {
        case .setPower(let watts):
            guard (0...600).contains(watts) else { throw FTMSControlError.outOfRange }
        case .setInclination(let percent), .setSimulationGrade(let percent):
            guard percent.isFinite, (0...6).contains(percent) else { throw FTMSControlError.outOfRange }
        default: break
        }
    }

    static func target(_ requested: Double, range: FTMSValueRange) throws -> Double {
        guard requested.isFinite else { throw FTMSControlError.outOfRange }
        return try range.quantized(min(range.maximum, max(range.minimum, requested)))
    }

    /// Work in integer wire units. Moving the first value by whole advertised
    /// steps preserves the grid's origin; clipping its minimum directly would
    /// create a different grid (for example 52 + n*13 W must end at 598 W).
    private static func intersection(_ range: FTMSValueRange, lower: Double, upper: Double,
                                     resolution: Double) -> FTMSValueRange? {
        guard let origin = wireUnits(range.minimum, resolution: resolution),
              let advertisedMaximum = wireUnits(range.maximum, resolution: resolution),
              let advertisedStep = wireUnits(range.increment, resolution: resolution),
              let allowedMinimum = wireUnits(lower, resolution: resolution),
              let allowedMaximum = wireUnits(upper, resolution: resolution),
              origin >= Int(Int16.min), advertisedMaximum <= Int(Int16.max),
              origin <= advertisedMaximum, (0...Int(UInt16.max)).contains(advertisedStep) else { return nil }
        let step = max(1, advertisedStep)
        let first = origin < allowedMinimum
            ? origin + ((allowedMinimum - origin + step - 1) / step) * step : origin
        let ceiling = min(advertisedMaximum, allowedMaximum)
        guard first <= ceiling else { return nil }
        let last = first + ((ceiling - first) / step) * step
        return FTMSValueRange(minimum: Double(first) * resolution,
                              maximum: Double(last) * resolution,
                              increment: Double(step) * resolution)
    }

    private static func wireUnits(_ value: Double, resolution: Double) -> Int? {
        let scaled = value / resolution
        guard scaled.isFinite, abs(scaled - scaled.rounded()) <= 0.000_001,
              scaled >= Double(Int32.min), scaled <= Double(Int32.max) else { return nil }
        return Int(scaled.rounded())
    }
}
