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

struct AutoPauseDiagnostic: Equatable {
    enum Reason: String {
        case reset, disabled, invalidFix, staleFix, duplicateOrOutOfOrder, gpsGap
        case uncertainSpeed, positionMoved, stationary, moving, paused, resumed
    }
    private(set) var reason: Reason
    var fixAge: TimeInterval? = nil
    var horizontalAccuracy: Double? = nil
    var speedAccuracy: Double? = nil
    var stationarySeconds: TimeInterval = 0
    mutating func reasonValue(_ value: Reason, seconds: TimeInterval = 0) {
        reason = value
        stationarySeconds = seconds
    }
}

final class GPSEvidenceAutoPause {
    private let controller = AutoPauseController()
    private var lastTimestamp: Date?
    private var anchor: AutoPauseFix?
    private var movingCount = 0
    private var lastFixUptime: TimeInterval?
    private var stationarySince: TimeInterval?
    private var lastStationaryUptime: TimeInterval?
    private var stationaryUpperKmh: Double?
    private var stationaryCount = 0
    private(set) var diagnostic = AutoPauseDiagnostic(reason: .reset)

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
    // The production caller supplies systemUptime; the Date fallback preserves
    // the deterministic existing test interface. Wall time is only for fix age.
    func evaluate(fix: AutoPauseFix?, now: Date,
                  configuration: AutoPauseConfiguration,
                  uptime: TimeInterval? = nil) -> AutoPauseAction {
        let config = effective(configuration)
        let clock = uptime ?? now.timeIntervalSinceReferenceDate
        guard clock.isFinite else { return unknown(at: now, config: config, reason: .invalidFix) }
        let clockDate = Date(timeIntervalSinceReferenceDate: clock)
        guard config.enabled else {
            resetEvidence()
            diagnostic.reasonValue(.disabled)
            return controller.evaluate(speedKmh: nil, at: clockDate, configuration: config)
        }
        guard let fix else { return unknown(at: clockDate, config: config, reason: .invalidFix) }
        let age = now.timeIntervalSince(fix.timestamp)
        diagnostic = AutoPauseDiagnostic(reason: .invalidFix, fixAge: age.isFinite ? age : nil,
            horizontalAccuracy: fix.horizontalAccuracy.isFinite ? fix.horizontalAccuracy : nil,
            speedAccuracy: fix.speedAccuracyMetersPerSecond.isFinite ? fix.speedAccuracyMetersPerSecond : nil)
        guard valid(fix, now: now) else {
            return unknown(at: clockDate, config: config, reason: age > 3 ? .staleFix : .invalidFix)
        }
        let fixClock = clock - max(0, age)
        let fixDate = Date(timeIntervalSinceReferenceDate: fixClock)
        if let prior = lastFixUptime, fixClock <= prior {
            return unknown(at: clockDate, config: config, reason: .duplicateOrOutOfOrder)
        }
        if let last = lastTimestamp {
            if fix.timestamp == last {
                return unknown(at: clockDate, config: config, reason: .duplicateOrOutOfOrder)
            }
            // A wall-clock correction must not extend stationary evidence.
            if fix.timestamp < last || fix.timestamp.timeIntervalSince(last) > 3 ||
               lastFixUptime.map({ fixClock - $0 > 3 }) == true {
                _ = unknown(at: clockDate, config: config, reason: .gpsGap)
            }
        }
        lastTimestamp = fix.timestamp
        lastFixUptime = fixClock
        let lower = max(0, fix.speedMetersPerSecond - fix.speedAccuracyMetersPerSecond) * 3.6
        let upper = (fix.speedMetersPerSecond + fix.speedAccuracyMetersPerSecond) * 3.6
        if lower >= config.resumeAboveKmh {
            clearStationary()
            movingCount += 1
            let action = controller.evaluate(speedKmh: movingCount >= 2 ? lower : nil,
                                             at: fixDate, configuration: config)
            diagnostic.reasonValue(action == .resume ? .resumed : .moving)
            return action
        }
        movingCount = 0
        guard upper <= config.pauseBelowKmh else {
            return unknown(at: fixDate, config: config, reason: .uncertainSpeed)
        }
        if let anchor {
            let tolerance = max(3, anchor.horizontalAccuracy + fix.horizontalAccuracy)
            if Self.distance(anchor, fix) > tolerance {
                let action = unknown(at: fixDate, config: config, reason: .positionMoved)
                self.anchor = fix
                return action
            }
        } else { anchor = fix }
        if stationarySince == nil { stationarySince = fixClock }
        lastStationaryUptime = fixClock
        stationaryUpperKmh = upper
        stationaryCount += 1
        diagnostic.reasonValue(.stationary, seconds: max(0, fixClock - (stationarySince ?? fixClock)))
        let action = controller.evaluate(speedKmh: upper, at: fixDate, configuration: config)
        if action == .pause { diagnostic.reasonValue(.paused, seconds: diagnostic.stationarySeconds) }
        return action
    }

    // Timer only completes a duration already supported by distinct recent
    // stationary fixes. It does not create movement evidence or extrapolate
    // through loss of location. Only a fresh GPS fix can resume an auto-pause.
    func tick(uptime: TimeInterval, configuration: AutoPauseConfiguration) -> AutoPauseAction {
        let config = effective(configuration)
        guard uptime.isFinite, config.enabled, !controller.isAutomaticallyPaused,
              let last = lastStationaryUptime, let since = stationarySince,
              let upper = stationaryUpperKmh else { return .none }
        let clockDate = Date(timeIntervalSinceReferenceDate: uptime)
        let age = uptime - last
        diagnostic.fixAge = age
        guard (0...3).contains(age) else {
            return unknown(at: clockDate, config: config, reason: .staleFix)
        }
        diagnostic.reasonValue(.stationary, seconds: max(0, uptime - since))
        guard stationaryCount >= 2, upper <= config.pauseBelowKmh else { return .none }
        let action = controller.evaluate(speedKmh: upper, at: clockDate, configuration: config)
        if action == .pause { diagnostic.reasonValue(.paused, seconds: diagnostic.stationarySeconds) }
        return action
    }
    private func effective(_ original: AutoPauseConfiguration) -> AutoPauseConfiguration {
        var c = original
        c.enabled = c.enabled && !temporarilyDisabled
        return c
    }
    private func clearStationary() {
        anchor = nil
        stationarySince = nil
        lastStationaryUptime = nil
        stationaryUpperKmh = nil
        stationaryCount = 0
    }
    private func resetEvidence() {
        lastTimestamp = nil; lastFixUptime = nil; movingCount = 0
        clearStationary()
        diagnostic = AutoPauseDiagnostic(reason: .reset)
    }
    private func unknown(at now: Date, config: AutoPauseConfiguration,
                         reason: AutoPauseDiagnostic.Reason) -> AutoPauseAction {
        clearStationary(); movingCount = 0
        diagnostic.reasonValue(reason)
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
