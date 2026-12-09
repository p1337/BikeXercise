import Foundation

@main struct BetaChannelSelfTest {
    @MainActor static func main() {
        var n = 0
        func check(_ actual: Bool, _ label: String) {
            precondition(actual, label); n += 1
        }
        let values: [Any?] = [nil, "", "none", "adhoc-v1", "ADHOC-V1", "adhoc-v1 ", true, 1, ["adhoc-v1"], "$(BIKEXERCISE_BETA_CHANNEL)"]
        for (i, marker) in values.enumerated() {
            for real in [false, true] {
                check(BetaChannelEvidencePolicy.isEligible(marker: marker, realIOSDevice: real) == (real && i == 3), "marker \(i) / real \(real)")
            }
        }
        #if !os(iOS) || targetEnvironment(simulator) || targetEnvironment(macCatalyst)
        check(!BetaChannelEvidencePolicy.verifiedCurrentBuild, "no eligibility off device")
        #endif
        for eligible in [false, true] {
            for optedIn in [false, true] {
                let state = BetaAccessState.resolve(verifiedAdHocChannel: eligible, optedIn: optedIn)
                let expected = eligible ? (optedIn ? "Pro aktiv · kostenlos" : "Kostenlos aktivierbar") : "Demo aktiv"
                check(state.accountStatus == expected, "account status from entitlement and opt-in")
                check((state == .betaPremium) == (eligible && optedIn), "only verified active access")
            }
        }
        let suite = "BikeXercise.BetaChannelSelfTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("unchanged", forKey:"ride-sentinel")
        let allowed = BetaChannelEvidencePolicy.isEligible(marker:"adhoc-v1",realIOSDevice:true)
        let beta = BetaAccess(defaults:defaults,verifiedAdHocChannel:allowed)
        check(beta.state == .eligibleDemo,"first start demo")
        check(beta.activateFreeBeta(),"free simulation")
        check(beta.state == .betaPremium,"premium")
        check(BetaAccess(defaults:defaults,verifiedAdHocChannel:allowed).state == .betaPremium,"persist")
        beta.returnToDemo()
        check(beta.state == .eligibleDemo,"return demo")
        check(beta.activateFreeBeta(),"reactivate")
        let unverified = BetaAccess(defaults:defaults,verifiedAdHocChannel:false)
        check(unverified.state == .demo,"fail closed")
        check(!unverified.activateFreeBeta(),"no activation on unverified channel")
        check(BetaAccess(defaults:defaults,verifiedAdHocChannel:allowed).state == .eligibleDemo,"production clears old opt-in")
        check(defaults.string(forKey:"ride-sentinel") == "unchanged","preserve unrelated data")
        print("\(n)/\(n) beta channel and state assertions passed")
    }
}
