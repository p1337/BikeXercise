import Foundation

/// A deliberately bounded gear-load approximation for native FTMS simulation.
/// The real tooth ratios are mapped logarithmically to a 0...3 percentage-point
/// grade offset. This is a software riding model, not an exact reproduction of
/// crank torque or a measured brake calibration. It requires no invented RPM.
///
/// A known route grade (fraction, e.g. 0.02 for 2%) is added to that offset;
/// missing elevation preserves gear load and is reported as unknown. The final
/// physical request is limited to 0...6% for the D100. At 0% the native trainer
/// can still apply rolling/wind resistance: zero grade does not promise zero
/// braking force. Runtime simulation capability, control ownership, serialized
/// acknowledgements and stop handling remain the transport adapter's duties.
enum RoadTrainerSimulationLoad {
    static let maximumGearOffsetPercent = 3.0
    static let maximumGradePercent = 6.0

    struct Output: Equatable {
        let requestedGradePercent: Double
        let gradeLimited: Bool
        let gradeKnown: Bool
    }

    enum Failure: LocalizedError, Equatable {
        case invalidGearRatios
        case invalidGrade
        case arithmeticOverflow

        var errorDescription: String? {
            switch self {
            case .invalidGearRatios:
                return "Die Übersetzungen für die Trainerlast sind ungültig."
            case .invalidGrade:
                return "Die Streckensteigung für die Trainerlast ist ungültig."
            case .arithmeticOverflow:
                return "Die Trainerlast lässt sich mit diesen Werten nicht berechnen."
            }
        }
    }

    static func output(grade: Double?, gearRatio: Double,
                       minimumRatio: Double, maximumRatio: Double) throws -> Output {
        guard gearRatio.isFinite, minimumRatio.isFinite, maximumRatio.isFinite,
              minimumRatio > 0, maximumRatio >= minimumRatio,
              gearRatio >= minimumRatio, gearRatio <= maximumRatio else {
            throw Failure.invalidGearRatios
        }
        if let grade {
            guard grade.isFinite else { throw Failure.invalidGrade }
        }

        let position: Double
        if minimumRatio == maximumRatio {
            position = 0
        } else if gearRatio == minimumRatio {
            position = 0
        } else if gearRatio == maximumRatio {
            position = 1
        } else {
            // Direct division preserves small adjacent ratio differences. The
            // log difference also handles finite ratios whose quotient overflows.
            func logRatio(_ numerator: Double, _ denominator: Double) -> Double {
                let quotient = numerator / denominator
                return quotient.isFinite ? log(quotient) : log(numerator) - log(denominator)
            }
            let span = logRatio(maximumRatio, minimumRatio)
            let offset = logRatio(gearRatio, minimumRatio)
            guard span.isFinite, span > 0, offset.isFinite else {
                throw Failure.arithmeticOverflow
            }
            position = min(1, max(0, offset / span))
        }

        let routePercent = (grade ?? 0) * 100
        let requested = routePercent + position * maximumGearOffsetPercent
        guard routePercent.isFinite, requested.isFinite else { throw Failure.arithmeticOverflow }
        let bounded = min(maximumGradePercent, max(0, requested))
        return Output(requestedGradePercent: bounded,
                      gradeLimited: bounded != requested, gradeKnown: grade != nil)
    }
}

/// An ACK-based software ramp on the FTMS 0.01%-grade wire grid. These are
/// conservative command limits, not a calibration of physical D100 resistance.
/// At most one command may be in flight; the transport enforces that rule and
/// calls confirm only after write completion plus the matching success response.
struct RoadTrainerSimulationRamp {
    private(set) var confirmedPercent: Double?
    private var confirmedUnits: Int?
    private var confirmedAt: TimeInterval?

    init() {}

    @discardableResult
    mutating func confirm(percent: Double, at now: TimeInterval) -> Bool {
        guard percent.isFinite, (0...6).contains(percent), now.isFinite, now >= 0,
              confirmedAt.map({ now >= $0 }) ?? true else { return false }
        let units = percent * 100
        let integral = units.rounded()
        guard abs(units - integral) <= 1e-8 else { return false }
        let wireUnits = Int(integral)
        confirmedUnits = wireUnits
        confirmedPercent = Double(wireUnits) / 100
        confirmedAt = now
        return true
    }

    func next(requestedPercent: Double, at now: TimeInterval) -> Double? {
        guard let desired = quantizedUnits(requestedPercent), now.isFinite,
              let previous = confirmedUnits, let confirmedAt,
              now >= confirmedAt, now - confirmedAt >= 0.25 else { return nil }
        let age = now - confirmedAt
        // Decreasing load never waits for the upward ramp, including stale ACKs.
        if desired < previous { return Double(desired) / 100 }
        // A delayed callback/frame cannot accumulate a large upward step.
        if age > 2 { return Double(previous) / 100 }
        if desired > previous {
            let riseUnits = Int(floor(min(25, 50 * min(age, 0.5)) + 1e-9))
            let candidate = min(desired, previous + riseUnits)
            if candidate > previous { return Double(candidate) / 100 }
        }
        return age >= 1 ? Double(previous) / 100 : nil
    }

    func quantizedTarget(_ percent: Double) -> Double? {
        guard let units = quantizedUnits(percent) else { return nil }
        return Double(units) / 100
    }

    private func quantizedUnits(_ percent: Double) -> Int? {
        guard percent.isFinite, percent >= 0 else { return nil }
        // The small tolerance avoids losing a wire unit solely to binary
        // representation, e.g. 1.15 * 100 becoming 114.99999999999999.
        return Int(floor(min(6, percent) * 100 + 1e-9))
    }
}
