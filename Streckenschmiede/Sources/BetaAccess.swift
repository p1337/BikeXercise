import Foundation

// BX-015 draft. The caller must pass the signed, CI-verified distribution marker.
// This is not a purchase, device identity, or independently verified receipt.
enum BetaAccessState: String, Equatable {
    case demo, eligibleDemo, betaPremium

    static let optInKey = "bikexercise.betaPremium.optIn.v1"

    static func resolve(verifiedAdHocChannel: Bool, optedIn: Bool) -> Self {
        guard verifiedAdHocChannel else { return .demo }
        return optedIn ? .betaPremium : .eligibleDemo
    }

    var accountStatus: String {
        switch self {
        case .demo: return "Demo aktiv"
        case .eligibleDemo: return "Kostenlos aktivierbar"
        case .betaPremium: return "Pro aktiv · kostenlos"
        }
    }
}

@MainActor
final class BetaAccess {
    private let defaults: UserDefaults
    private let key = BetaAccessState.optInKey
    private let verifiedAdHocChannel: Bool

    init(defaults: UserDefaults = .standard, verifiedAdHocChannel: Bool) {
        self.defaults = defaults
        self.verifiedAdHocChannel = verifiedAdHocChannel
        // Prevent a production launch from retaining beta entitlement.
        if !verifiedAdHocChannel { defaults.removeObject(forKey: key) }
    }

    var state: BetaAccessState {
        BetaAccessState.resolve(verifiedAdHocChannel: verifiedAdHocChannel, optedIn: defaults.bool(forKey: key))
    }

    @discardableResult
    func activateFreeBeta() -> Bool {
        guard verifiedAdHocChannel else { return false }
        defaults.set(true, forKey: key)
        return true
    }

    func returnToDemo() {
        defaults.removeObject(forKey: key)
    }
}
