import Foundation

/// Software command limits, not a calibration of the D100 brake. Only integer
/// targets on the trainer's advertised FTMS grid are sent. Reductions are not
/// delayed by an upward ramp; a stale confirmation cannot accumulate credit.
struct RoadTrainerPowerRamp {
    private let lower: Int
    private let upper: Int
    private let increment: Int
    private(set) var confirmedWatts: Int?
    private var confirmedAt: TimeInterval?

    init?(range: FTMSValueRange, maximumWatts: Int = 600) {
        guard Self.supports(range: range), maximumWatts > 0 else { return nil }
        lower = Int(range.minimum)
        increment = max(1, Int(range.increment))
        let bounded = min(Double(maximumWatts), range.maximum)
        let steps = floor((bounded - range.minimum) / Double(increment))
        upper = lower + Int(steps) * increment
        guard upper >= increment else { return nil }
    }

    static func supports(range: FTMSValueRange) -> Bool {
        guard range.minimum.isFinite, range.maximum.isFinite, range.increment.isFinite,
              range.minimum >= Double(Int16.min), range.maximum <= Double(Int16.max),
              range.minimum <= 0, range.maximum > 0,
              range.minimum.rounded() == range.minimum,
              range.maximum.rounded() == range.maximum,
              range.increment.rounded() == range.increment,
              (0...10).contains(range.increment) else { return false }
        let step = max(1, Int(range.increment))
        return (0 - Int(range.minimum)) % step == 0 && range.maximum >= Double(step)
    }

    /// Call only after both write completion and matching FTMS success response.
    @discardableResult
    mutating func confirm(watts: Int, at now: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0, watts >= 0, watts <= upper,
              (watts - lower) % increment == 0,
              confirmedAt.map({ now >= $0 }) ?? true else { return false }
        confirmedWatts = watts
        confirmedAt = now
        return true
    }

    func next(requestedWatts: Double, at now: TimeInterval) -> Int? {
        guard requestedWatts.isFinite, requestedWatts >= 0,
              now.isFinite, let previous = confirmedWatts, let confirmedAt,
              now >= confirmedAt, now - confirmedAt >= 0.25 else { return nil }
        let desired = floorTarget(min(requestedWatts, Double(upper)))
        if desired < previous { return desired }
        let age = now - confirmedAt
        // A refresh is an ordinary serialized command, never assumed confirmed.
        if age > 2 { return previous }
        if desired > previous {
            let rise = min(10, 20 * min(age, 0.5))
            let candidate = floorTarget(min(Double(desired), Double(previous) + rise))
            if candidate > previous { return candidate }
        }
        return age >= 1 ? previous : nil
    }

    func quantizedTarget(_ watts: Double) -> Int? {
        guard watts.isFinite, watts >= 0 else { return nil }
        return floorTarget(min(watts, Double(upper)))
    }

    private func floorTarget(_ watts: Double) -> Int {
        let steps = floor((watts - Double(lower)) / Double(increment) + 1e-10)
        return max(0, min(upper, lower + Int(steps) * increment))
    }
}

/// A device name can be changed and is not model evidence. The explicit D100
/// action may supply the model when DIS is absent or only names the generic
/// Van Rysel HT family; that family string alone never authorizes control.
enum RoadTrainerModelEvidence {
    static func isD100(_ model: String?) -> Bool {
        guard let model else { return false }
        let tokens = model.uppercased().split { !$0.isLetter && !$0.isNumber }
        // Regional D100 references documented by Decathlon:
        // https://support.decathlon.de/van-rysel-d100-1
        let references: Set<String> = ["8883242", "8830224", "8830223", "8830222", "8735158"]
        return tokens.contains("D100") || tokens.contains { references.contains(String($0)) }
    }

    static func permits(model: String?, explicitlyConfirmedD100: Bool) -> Bool {
        guard let value = model?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return explicitlyConfirmedD100
        }
        if isD100(value) { return true }
        // Some trainer descriptions expose the family rather than the retail
        // model. Require the explicit D100 action and still reject any concrete
        // conflicting model, including D500/D900/D1000. This is not a claim
        // about which DIS value a particular firmware transmits.
        let family = value.uppercased().filter { $0.isLetter || $0.isNumber }
        return explicitlyConfirmedD100 && family == "VANRYSELHT"
    }
}
