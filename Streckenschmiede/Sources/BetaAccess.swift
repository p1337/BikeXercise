import Foundation

// BX-015 draft. The caller must pass the signed, CI-verified distribution marker.
// This is not a purchase, device identity, or independently verified receipt.
enum BetaAccessState: String, Equatable {
    case demo, eligibleDemo, betaPremium
}

@MainActor
final class BetaAccess {
    private let defaults: UserDefaults
    private let key = "bikexercise.betaPremium.optIn.v1"
    private let verifiedAdHocChannel: Bool

    init(defaults: UserDefaults = .standard, verifiedAdHocChannel: Bool) {
        self.defaults = defaults
        self.verifiedAdHocChannel = verifiedAdHocChannel
        // Prevent a production launch from retaining beta entitlement.
        if !verifiedAdHocChannel { defaults.removeObject(forKey: key) }
    }

    var state: BetaAccessState {
        guard verifiedAdHocChannel else { return .demo }
        return defaults.bool(forKey: key) ? .betaPremium : .eligibleDemo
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
