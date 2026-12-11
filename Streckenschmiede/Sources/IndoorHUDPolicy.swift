import Foundation

/// Presentation only. Never substitutes demo targets for measured telemetry.
enum IndoorHUDPolicy {
    static func measuredPower(_ watts: Int?) -> String {
        guard let watts, (0...5000).contains(watts) else { return "– W" }
        return "\(watts) W"
    }

    static func demoPower(_ watts: Double) -> String {
        guard watts.isFinite, (0...1000).contains(watts) else { return "– W" }
        return "\(Int(watts.rounded())) W"
    }

    static func grade(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite, (fraction * 100).isFinite else { return "– %" }
        return String(format: "%+.1f %%", fraction * 100)
    }

    static func confirmedTrainerGrade(_ percent: Double?, activeControl: Bool) -> String {
        guard activeControl, let percent, percent.isFinite else { return "– %" }
        return String(format: "%+.1f %%", percent)
    }

    static func pulse(_ bpm: Int?) -> String {
        guard let bpm, (20...250).contains(bpm) else { return "– bpm" }
        return "\(bpm) bpm"
    }

    static func cadence(_ rpm: Int?) -> String {
        guard let rpm, (0...255).contains(rpm) else { return "– rpm" }
        return "\(rpm) rpm"
    }
}
