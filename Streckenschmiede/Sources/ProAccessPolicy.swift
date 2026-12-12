import Foundation

/// Local Ad Hoc testing and actual verified Store rights remain distinct.
enum ProAccessState: Equatable {
    case free
    case trial(endsAt: Date)
    case betaPro
    case store(StoreAccessGrant)

    var hasPro: Bool {
        switch self {
        case .free: return false
        case .trial, .betaPro, .store: return true
        }
    }

    var accountStatus: String {
        switch self {
        case .free: return "Free aktiv"
        case .trial: return "Pro-Test aktiv"
        case .betaPro: return "Pro aktiv · kostenlos"
        case .store(let grant):
            if grant.environment != .production { return "Pro · StoreKit-Test" }
            switch grant.kind {
            case .lifetime: return "Pro · Einmalkauf"
            case .autoRenewable: return "Pro · Abonnement"
            case .trial72Hours: return "Pro-Test · App Store"
            }
        }
    }
}

enum ProFeature: String, CaseIterable {
    case indoorTraining, routeReplay, realVideo, workouts

    var title: String {
        switch self {
        case .indoorTraining: return "Indoor mit Sensoren und Trainer"
        case .routeReplay: return "Indoor-Strecke nachfahren"
        case .realVideo: return "Real-Video-Fahrt"
        case .workouts: return "Indoor-Training mit Trainer"
        }
    }

    var lockedHint: String { "Diese Funktion ist nur für Pro." }
}

struct ProAccessClockSample {
    let wallDate: Date
    let uptime: TimeInterval

    var isValid: Bool {
        wallDate.timeIntervalSince1970.isFinite &&
            wallDate.timeIntervalSince1970 >= 0 && uptime.isFinite && uptime >= 0
    }
}

/// The first start never changes. The high-water mark cannot move backwards.
/// Uptime hardens a running process and same-boot relaunch against wall-clock
/// rollback. It is not a trusted server clock or an identity across devices.
struct ProTrialRecord: Codable, Equatable {
    static let duration: TimeInterval = 72 * 60 * 60
    let version: Int
    let startedAt: Date
    private(set) var highWaterDate: Date
    private(set) var lastUptime: TimeInterval
    private(set) var ended: Bool

    static func begin(at sample: ProAccessClockSample) -> Self? {
        guard sample.isValid else { return nil }
        return Self(version: 1, startedAt: sample.wallDate,
                    highWaterDate: sample.wallDate, lastUptime: sample.uptime, ended: false)
    }

    var endsAt: Date { startedAt.addingTimeInterval(Self.duration) }
    var isValid: Bool {
        version == 1 && startedAt.timeIntervalSince1970.isFinite &&
            startedAt.timeIntervalSince1970 >= 0 && endsAt.timeIntervalSince1970.isFinite &&
            highWaterDate.timeIntervalSince1970.isFinite && highWaterDate >= startedAt &&
            lastUptime.isFinite && lastUptime >= 0
    }
    var hasEnded: Bool { ended || !isValid || highWaterDate >= endsAt }
    var remaining: TimeInterval { hasEnded ? 0 : max(0, endsAt.timeIntervalSince(highWaterDate)) }

    @discardableResult
    mutating func advance(to sample: ProAccessClockSample) -> Bool {
        guard isValid, sample.isValid else { return false }
        guard !hasEnded else { ended = true; return true }
        // A lower uptime indicates a reboot/reset. Wall time still advances the
        // deadline, and the persisted high-water mark never goes backwards.
        let elapsed = sample.uptime >= lastUptime ? sample.uptime - lastUptime : 0
        let monotonicDate = highWaterDate.addingTimeInterval(elapsed)
        guard monotonicDate.timeIntervalSince1970.isFinite else {
            ended = true
            return true
        }
        highWaterDate = max(highWaterDate, max(sample.wallDate, monotonicDate))
        lastUptime = sample.uptime
        ended = highWaterDate >= endsAt
        return true
    }
}

enum ProAccessPolicy {
    /// Full imported-route/video replay remains Pro even when its motion is
    /// simulated. Free can run only the freely explored Indoor demo. Callers
    /// refresh the observable access store before each start/resume or tick.
    static func canRunIndoor(freeRide: Bool, demo: Bool, state: ProAccessState) -> Bool {
        state.hasPro || (freeRide && demo)
    }

    static func usesIndoorDemo(requestedDemo: Bool, state: ProAccessState,
                               trainerConnected: Bool) -> Bool {
        guard state.hasPro else { return true }
        return trainerConnected ? false : requestedDemo
    }

    static func resolve(trial: ProTrialRecord?, trialStorageAvailable: Bool,
                        verifiedBetaPro: Bool, prefersFree: Bool,
                        currentStoreGrant: StoreAccessGrant? = nil) -> ProAccessState {
        guard !prefersFree else { return .free }
        if verifiedBetaPro { return .betaPro }
        // The provider rechecks the verified Store snapshot and its secure
        // deadline synchronously before this resolver is called.
        if let currentStoreGrant { return .store(currentStoreGrant) }
        guard trialStorageAvailable, let trial, trial.isValid, !trial.hasEnded else { return .free }
        return .trial(endsAt: trial.endsAt)
    }

    static func allows(_ feature: ProFeature, state: ProAccessState) -> Bool {
        // All approved real Indoor modes share this boundary. Demo, sensor
        // readings, Outdoor recording and access to owned files are not here.
        switch feature {
        case .indoorTraining, .routeReplay, .realVideo, .workouts: return state.hasPro
        }
    }
}
