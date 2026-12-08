import Foundation

/// GPS evidence filter in front of the existing AutoPauseController. Does not
/// own session transitions. Thresholds are provisional engineering defaults.
struct AutoPauseFix {
    let latitude: Double
    let longitude: Double
    let horizontalAccuracy: Double
    let speedMetersPerSecond: Double
    let speedAccuracyMetersPerSecond: Double
    let timestamp: Date
}

final class GPSEvidenceAutoPause {
    private let controller = AutoPauseController()
    private var lastTimestamp: Date?
    private var anchor: AutoPauseFix?
    private var movingCount = 0
    private(set) var temporarilyDisabled = false
    var isAutomaticallyPaused: Bool { controller.isAutomaticallyPaused }

    func reset() {
        controller.reset()
        temporarilyDisabled = false
        resetEvidence()
    }
    func manualPause() { controller.manualPause(); resetEvidence() }
    func manualResume() { controller.manualResume(); resetEvidence() }

    func setTemporarilyDisabled(_ disabled: Bool, at now: Date,
                                configuration: AutoPauseConfiguration) -> AutoPauseAction {
        temporarilyDisabled = disabled
        return configurationChanged(at: now, configuration: configuration)
    }
    func configurationChanged(at now: Date, configuration: AutoPauseConfiguration) -> AutoPauseAction {
        resetEvidence()
        return controller.evaluate(speedKmh: nil, at: now, configuration: effective(configuration))
    }
    func evaluate(fix: AutoPauseFix?, now: Date,
                  configuration: AutoPauseConfiguration) -> AutoPauseAction {
        let config = effective(configuration)
        guard config.enabled else {
            resetEvidence()
            return controller.evaluate(speedKmh: nil, at: now, configuration: config)
        }
        guard let fix, valid(fix, now: now) else { return unknown(at: now, config: config) }
        if let last = lastTimestamp {
            guard fix.timestamp > last else { return unknown(at: now, config: config) }
            if fix.timestamp.timeIntervalSince(last) > 3 {
                _ = unknown(at: now, config: config)
            }
        }
        lastTimestamp = fix.timestamp
        let lower = max(0, fix.speedMetersPerSecond - fix.speedAccuracyMetersPerSecond) * 3.6
        let upper = (fix.speedMetersPerSecond + fix.speedAccuracyMetersPerSecond) * 3.6
        if lower >= config.resumeAboveKmh {
            anchor = nil
            movingCount += 1
            return controller.evaluate(speedKmh: movingCount >= 2 ? lower : nil,
                                       at: fix.timestamp, configuration: config)
        }
        movingCount = 0
        guard upper <= config.pauseBelowKmh else {
            anchor = nil
            return controller.evaluate(speedKmh: nil, at: fix.timestamp, configuration: config)
        }
        if let anchor {
            let tolerance = max(3, anchor.horizontalAccuracy + fix.horizontalAccuracy)
            if Self.distance(anchor, fix) > tolerance {
                self.anchor = fix
                return controller.evaluate(speedKmh: nil, at: fix.timestamp, configuration: config)
            }
        } else { anchor = fix }
        return controller.evaluate(speedKmh: upper, at: fix.timestamp, configuration: config)
    }
    private func effective(_ original: AutoPauseConfiguration) -> AutoPauseConfiguration {
        var c = original
        c.enabled = c.enabled && !temporarilyDisabled
        return c
    }
    private func resetEvidence() { lastTimestamp = nil; anchor = nil; movingCount = 0 }
    private func unknown(at now: Date, config: AutoPauseConfiguration) -> AutoPauseAction {
        anchor = nil; movingCount = 0
        return controller.evaluate(speedKmh: nil, at: now, configuration: config)
    }
    private func valid(_ fix: AutoPauseFix, now: Date) -> Bool {
        let age = now.timeIntervalSince(fix.timestamp)
        return fix.latitude.isFinite && (-90...90).contains(fix.latitude)
            && fix.longitude.isFinite && (-180...180).contains(fix.longitude)
            && fix.horizontalAccuracy.isFinite && (0...20).contains(fix.horizontalAccuracy)
            && fix.speedMetersPerSecond.isFinite && (0...35).contains(fix.speedMetersPerSecond)
            && fix.speedAccuracyMetersPerSecond.isFinite && (0...1).contains(fix.speedAccuracyMetersPerSecond)
            && age.isFinite && (-0.5...3).contains(age)
    }
    private static func distance(_ a: AutoPauseFix, _ b: AutoPauseFix) -> Double {
        let p1 = a.latitude * .pi / 180, p2 = b.latitude * .pi / 180
        let dlat = p2 - p1, dlon = (b.longitude - a.longitude) * .pi / 180
        let h = pow(sin(dlat / 2), 2) + cos(p1) * cos(p2) * pow(sin(dlon / 2), 2)
        return 2 * 6_371_000 * asin(sqrt(min(1, max(0, h))))
    }
}
