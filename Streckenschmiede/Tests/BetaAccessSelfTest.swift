import Foundation

@main
struct BetaAccessSelfTest {
    @MainActor static func main() {
        let name = "BikeXercise.BetaAccessSelfTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var count = 0
        func check(_ actual: Bool, _ label: String) {
            precondition(actual, label)
            count += 1
            print("PASS \(label)")
        }
        defaults.set("existing-data", forKey: "ride-test-sentinel")
        let beta = BetaAccess(defaults: defaults, verifiedAdHocChannel: true)
        check(beta.state == .eligibleDemo, "fresh beta starts demo")
        check(beta.activateFreeBeta(), "free activation accepted")
        check(beta.state == .betaPremium, "premium state")
        check(beta.activateFreeBeta() && beta.state == .betaPremium, "idempotent activation")
        let relaunch = BetaAccess(defaults: defaults, verifiedAdHocChannel: true)
        check(relaunch.state == .betaPremium, "local persistence across instance recreation")
        relaunch.returnToDemo()
        check(relaunch.state == .eligibleDemo, "return to demo")
        check(BetaAccess(defaults: defaults, verifiedAdHocChannel: true).state == .eligibleDemo, "demo choice persists")
        check(beta.activateFreeBeta(), "reactivation")
        let production = BetaAccess(defaults: defaults, verifiedAdHocChannel: false)
        check(production.state == .demo, "production rejects previous beta activation")
        check(!production.activateFreeBeta() && production.state == .demo, "production cannot activate beta")
        check(BetaAccess(defaults: defaults, verifiedAdHocChannel: true).state == .eligibleDemo, "channel transition cleared stale opt-in")
        check(defaults.string(forKey: "ride-test-sentinel") == "existing-data", "unrelated stored data preserved")
        print("\(count) assertions passed; no StoreKit, network, or payment calls in this standalone model.")
    }
}
