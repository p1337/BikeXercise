import Foundation

/// Software command limits, not manufacturer limits or brake calibration.
/// Only integer targets on the trainer's advertised FTMS grid are sent. The
/// initial usable target is capped at 50 W and all targets at 600 W. Grids up
/// to 10 W retain the 20 W/s, at-most-10 W rise; coarser grids up to 25 W allow
/// exactly one step after step/20 seconds. Positive initial targets require
/// the adapter's real-cadence/coasting guard. Reductions are not delayed by an
/// upward ramp; a stale confirmation cannot accumulate credit.
struct RoadTrainerPowerRamp {
    let initialWatts: Int
    private let lower: Int
    private let upper: Int
    private let increment: Int
    private(set) var confirmedWatts: Int?
    private var confirmedAt: TimeInterval?

    init?(range: FTMSValueRange, maximumWatts: Int = 600) {
        guard let values = Self.usableGrid(range: range, maximumWatts: maximumWatts) else { return nil }
        initialWatts = values.lower
        lower = values.lower
        upper = values.upper
        increment = values.increment
    }

    static func supports(range: FTMSValueRange) -> Bool {
        usableGrid(range: range, maximumWatts: 600) != nil
    }

    private static func usableGrid(range: FTMSValueRange, maximumWatts: Int)
        -> (lower: Int, upper: Int, increment: Int)? {
        guard range.minimum.isFinite, range.maximum.isFinite, range.increment.isFinite,
              range.minimum >= Double(Int16.min), range.maximum <= Double(Int16.max),
              range.minimum < range.maximum, range.maximum > 0, maximumWatts > 0,
              range.minimum.rounded() == range.minimum,
              range.maximum.rounded() == range.maximum,
              range.increment.rounded() == range.increment,
              (0...25).contains(range.increment) else { return nil }
        let step = max(1, Int(range.increment))
        let advertisedMinimum = Int(range.minimum)
        let first = advertisedMinimum >= 0 ? advertisedMinimum
            : advertisedMinimum + ((-advertisedMinimum + step - 1) / step) * step
        let boundedMaximum = min(600, min(maximumWatts, Int(range.maximum)))
        guard first <= 50, boundedMaximum >= first else { return nil }
        let last = first + ((boundedMaximum - first) / step) * step
        guard last > first else { return nil }
        return (first, last, step)
    }

    /// Call only after both write completion and matching FTMS success response.
    @discardableResult
    mutating func confirm(watts: Int, at now: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0, watts >= lower, watts <= upper,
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
            if increment > 10 {
                // A 25 W grid cannot use the usual 10 W command. Wait for
                // its full 1.25 s budget instead; do not refresh at 1 s and
                // reset that budget before the first legal step can occur.
                guard age >= Double(increment) / 20 else { return nil }
                return min(desired, previous + increment)
            }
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
        let bounded = max(Double(lower), min(watts, Double(upper)))
        let steps = floor((bounded - Double(lower)) / Double(increment) + 1e-10)
        return min(upper, lower + Int(steps) * increment)
    }
}

/// DIS is a free-form manufacturer string, not an exhaustive model catalogue.
/// Unknown text is not proof of a different trainer. The explicit D100 action
/// supplies that missing identification for the selected connection only;
/// recognised conflicting trainer models still win over user confirmation.
/// This policy never acquires FTMS control or changes any load/ACK limits.
enum RoadTrainerModelEvidence {
    // 355194 is the D100 Zwift product-family model, also reported by DIS.
    // https://www.decathlon.de/p/rollentrainer-d100-interaktiv-mit-zwift-cog-und-click/355194/m8883242
    private static let references: Set<String> = ["355194", "8883242", "8830224", "8830223", "8830222", "8735158"]

    private static func tokens(_ model: String?) -> [String] {
        (model ?? "").uppercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func dSeriesModels(_ model: String?) -> Set<String> {
        let parts = tokens(model)
        var result = Set<String>()
        for (index, part) in parts.enumerated() {
            if part == "D", index + 1 < parts.count,
               !parts[index + 1].isEmpty, parts[index + 1].allSatisfy({ $0.isASCII && $0.isNumber }) {
                result.insert("D" + parts[index + 1])
            } else if part.first == "D", part.count > 1,
                      part.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) {
                result.insert(part)
            }
        }
        return result
    }

    static func hasConflictingModel(_ model: String?) -> Bool {
        if dSeriesModels(model).contains(where: { $0 != "D100" }) { return true }
        let parts = Set(tokens(model))
        // Concrete alternative retail models, not just manufacturer names.
        // https://support.wahoofitness.com/hc/en-us/articles/4407140982674
        // https://support.garmin.com/en-GB/?faq=OJDGFr90Zi3iO7tjrXJUFA
        // https://saris.com/pages/manuals
        let wahooParts: Set<String> = ["WFBKTR122", "WFBKTR120", "WFBKTR118", "WFBKTR117",
            "WFBKTR116", "WFBKTRNR11", "WFBKTR123", "WFBKTR125", "WFBKTR4", "WFBKTR3", "WFBKTR9B"]
        if parts.contains("KICKR") || !parts.isDisjoint(with: wahooParts) { return true }
        let tacxModels: Set<String> = ["NEO", "FLUX", "FLOW", "NERA", "NĒRA"]
        if parts.contains("TACX"), !parts.isDisjoint(with: tacxModels) { return true }
        if parts.contains("SARIS"), !parts.isDisjoint(with: Set(["H3", "H4"])) { return true }
        return false
    }

    static func isD100(_ model: String?) -> Bool {
        guard !hasConflictingModel(model) else { return false }
        // Regional D100 references documented by Decathlon:
        // https://support.decathlon.de/van-rysel-d100-1
        return dSeriesModels(model).contains("D100") || tokens(model).contains { references.contains($0) }
    }

    static func permits(model: String?, explicitlyConfirmedD100: Bool) -> Bool {
        guard !hasConflictingModel(model) else { return false }
        return isD100(model) || explicitlyConfirmedD100
    }

    static func issue(model: String?, explicitlyConfirmedD100: Bool) -> String? {
        if hasConflictingModel(model) {
            let reported = (model ?? "").components(separatedBy: .controlCharacters).joined(separator: " ")
            return "Trainer meldet ein anderes Modell: \(String(reported.prefix(80)))"
        }
        return permits(model: model, explicitlyConfirmedD100: explicitlyConfirmedD100)
            ? nil : "D100-Modell noch nicht bestätigt – Fahrt mit D100 ausdrücklich starten"
    }
}
