import Foundation

@MainActor
private final class TrialClock {
    var wallDate = Date(timeIntervalSince1970: 1_800_000_000)
    var uptime: TimeInterval = 10_000
    var sample: ProAccessClockSample { ProAccessClockSample(wallDate: wallDate, uptime: uptime) }
    func advance(_ seconds: TimeInterval) {
        wallDate.addTimeInterval(seconds)
        uptime += seconds
    }
}

@MainActor
private final class MemoryTrialKeychain: ProTrialSecureStorage {
    enum Failure: Error { case unavailable }
    var data: Data?
    var failRead = false
    var failWrite = false
    var writes = 0
    func read() throws -> Data? {
        if failRead { throw Failure.unavailable }
        return data
    }
    func write(_ data: Data) throws {
        if failWrite { throw Failure.unavailable }
        self.data = data
        writes += 1
    }
}

@main
struct ProAccessSelfTest {
    @MainActor static func main() throws {
        var assertions = 0
        var suites: [String] = []
        defer { for suite in suites { UserDefaults().removePersistentDomain(forName: suite) } }
        func check(_ actual: Bool, _ label: String) {
            precondition(actual, label)
            assertions += 1
            print("PASS \(label)")
        }
        @MainActor func defaults() -> UserDefaults {
            let suite = "BikeXercise.ProAccessSelfTest.\(UUID().uuidString)"
            suites.append(suite)
            return UserDefaults(suiteName: suite)!
        }
        @MainActor func store(_ preferences: UserDefaults, _ secure: MemoryTrialKeychain,
                   _ clock: TrialClock, beta: Bool = false) -> ProAccessStore {
            ProAccessStore(defaults: preferences, verifiedAdHocChannel: beta,
                persistence: ProTrialJournal(defaults: preferences, secure: secure),
                clock: { clock.sample })
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            preferences.set("existing-ride", forKey: "ride-sentinel")
            let access = store(preferences, secure, clock)
            let deadline = clock.wallDate.addingTimeInterval(ProTrialRecord.duration)
            check(access.state == .trial(endsAt: deadline), "first start automatically grants exactly 72 hours")
            check(secure.data != nil && preferences.bool(forKey: ProTrialJournal.claimedKey),
                  "trial is persisted before permission is granted")
            check(ProFeature.allCases.allSatisfy { access.allows($0) }, "all approved real Indoor features share the trial gate")
            clock.advance(ProTrialRecord.duration - 1)
            check(access.allows(.indoorTraining), "real start allowed one second before expiry")
            clock.advance(1)
            check(!access.allows(.indoorTraining) && access.state == .free, "exact expiry denies a fresh real start without a cached lease")
            check(ProFeature.allCases.allSatisfy { !access.allows($0) }, "expiry closes every approved feature gate")
            clock.wallDate.addTimeInterval(-7 * 24 * 60 * 60)
            check(store(preferences, secure, clock).state == .free, "expired claim survives relaunch and clock rollback")
            check(preferences.string(forKey: "ride-sentinel") == "existing-ride", "trial and expiry preserve owned data")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            let access = store(preferences, secure, clock)
            let deadline = access.trialEndsAt
            clock.advance(60)
            access.refresh()
            clock.wallDate.addTimeInterval(-24 * 60 * 60)
            clock.uptime += 3_600
            access.refresh()
            let record = try JSONDecoder().decode(ProTrialRecord.self, from: secure.data!)
            check(record.remaining == ProTrialRecord.duration - 3_660, "monotonic elapsed time advances during wall-clock rollback")
            clock.uptime += 3_600
            let relaunched = store(preferences, secure, clock)
            let relaunchedRecord = try JSONDecoder().decode(ProTrialRecord.self, from: secure.data!)
            check(relaunchedRecord.remaining == ProTrialRecord.duration - 7_260 && relaunched.trialEndsAt == deadline,
                  "same-boot relaunch cannot reset elapsed time or the original deadline")
            clock.uptime = 5
            relaunched.refresh()
            let rebootRecord = try JSONDecoder().decode(ProTrialRecord.self, from: secure.data!)
            check(rebootRecord.lastUptime == 5 && relaunched.trialMinutesRemaining <= Int(ceil(relaunchedRecord.remaining / 60)) &&
                  rebootRecord.startedAt == relaunchedRecord.startedAt,
                  "uptime reset never extends the original trial")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            let access = store(preferences, secure, clock)
            let deadline = access.trialEndsAt
            access.returnToDemo()
            check(access.state == .free && !access.allows(.routeReplay), "explicit Demo choice removes real Indoor access immediately")
            clock.advance(24 * 60 * 60)
            let relaunched = store(preferences, secure, clock)
            check(relaunched.state == .free && relaunched.canResumeTrial, "Demo preference persists without discarding remaining trial")
            check(relaunched.resumeTrial() && relaunched.trialEndsAt == deadline, "resuming uses only the unchanged original period")
            relaunched.returnToDemo()
            clock.advance(48 * 60 * 60)
            check(!relaunched.resumeTrial() && relaunched.state == .free, "Demo round-trip cannot renew an expired trial")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            preferences.set(true, forKey: BetaAccessState.optInKey)
            let access = store(preferences, secure, clock, beta: true)
            check(access.state == .betaPro, "existing verified beta opt-in migrates unchanged")
            clock.advance(4 * 24 * 60 * 60)
            check(access.allows(.workouts) && access.state == .betaPro, "beta remains separate from regular trial expiry")
            access.returnToDemo()
            check(!access.hasPro && access.activateFreeBeta(), "verified beta can return to Demo and reactivate voluntarily")
            let publicBuild = store(preferences, secure, clock, beta: false)
            check(publicBuild.state == .free && !publicBuild.activateFreeBeta(), "unverified channel cannot inherit or activate beta")
            check(!preferences.bool(forKey: BetaAccessState.optInKey), "channel change clears the legacy opt-in")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            secure.failWrite = true
            let firstAttempt = clock.wallDate
            let access = store(preferences, secure, clock)
            check(access.state == .free && secure.data == nil && access.storageNotice != nil,
                  "failed secure write cannot grant a preferences-only trial")
            clock.advance(120)
            secure.failWrite = false
            check(access.allows(.indoorTraining) && access.trialEndsAt == firstAttempt.addingTimeInterval(ProTrialRecord.duration),
                  "retry persists the same in-memory start instead of extending it")
            secure.failWrite = true
            clock.advance(60)
            check(!access.allows(.indoorTraining), "checkpoint failure closes new real starts")
            secure.failWrite = false
            check(access.allows(.indoorTraining), "successful checkpoint recovers the same remaining trial")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            secure.failRead = true
            let access = store(preferences, secure, clock)
            check(!access.hasPro && secure.writes == 0, "unavailable keychain is never treated as first installation")
            secure.failRead = false
            check(access.allows(.realVideo), "first successful secure read can initialize the trial")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            let access = store(preferences, secure, clock)
            let deadline = access.trialEndsAt
            clock.advance(24 * 60 * 60)
            access.refresh()
            secure.data = nil
            let recovered = store(preferences, secure, clock)
            check(recovered.trialEndsAt == deadline && recovered.trialMinutesRemaining == 48 * 60,
                  "lost secure item restores the existing mirror without new 72 hours")
            check(secure.data != nil, "mirror recovery must succeed in secure storage before granting access")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            preferences.set(true, forKey: ProTrialJournal.claimedKey)
            let access = store(preferences, secure, clock)
            check(access.state == .free && secure.writes == 0 && access.trialHasEnded,
                  "claimed but missing journal cannot create a fresh period")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            secure.data = Data("corrupt trial".utf8)
            let access = store(preferences, secure, clock)
            check(!access.hasPro && secure.writes == 0 && access.storageNotice != nil,
                  "corrupt secure record is preserved and fails closed")
            preferences.set(true, forKey: BetaAccessState.optInKey)
            let beta = store(preferences, secure, clock, beta: true)
            check(beta.state == .betaPro, "separate verified beta does not depend on a regular trial journal")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            let access = store(preferences, secure, clock)
            let deadline = access.trialEndsAt
            let laterClock = ProAccessClockSample(wallDate: clock.wallDate.addingTimeInterval(24 * 60 * 60), uptime: clock.uptime)
            let forgedMirror = ProTrialRecord.begin(at: laterClock)!
            preferences.set(try JSONEncoder().encode(forgedMirror), forKey: ProTrialJournal.mirrorKey)
            check(store(preferences, secure, clock).trialEndsAt == deadline,
                  "preferences cannot replace a valid secure start with a later date")
            var json = try JSONSerialization.jsonObject(with: secure.data!) as! [String: Any]
            json["version"] = 999
            secure.data = try JSONSerialization.data(withJSONObject: json)
            check(!store(preferences, secure, clock).hasPro, "unknown record version cannot silently reinitialize a trial")
        }

        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            clock.uptime = .nan
            let access = store(preferences, secure, clock)
            check(!access.hasPro && secure.writes == 0, "invalid clock sample cannot create an entitlement")
        }

        for freeRide in [false, true] {
            for demo in [false, true] {
                check(ProAccessPolicy.canRunIndoor(freeRide: freeRide, demo: demo, state: .free)
                    == (freeRide && demo),
                    "Free permits only free Indoor Demo; simulated imported routes remain gated")
                for state in [ProAccessState.trial(endsAt: .distantFuture), .betaPro] {
                    check(ProAccessPolicy.canRunIndoor(freeRide: freeRide, demo: demo, state: state),
                          "valid Pro can run free, GPX and video Indoor modes")
                }
            }
        }
        do {
            let preferences = defaults(), secure = MemoryTrialKeychain(), clock = TrialClock()
            let access = store(preferences, secure, clock)
            check(ProAccessPolicy.canRunIndoor(freeRide: false, demo: true, state: access.state),
                  "active trial can begin a simulated full route")
            clock.advance(ProTrialRecord.duration)
            access.refresh()
            check(!ProAccessPolicy.canRunIndoor(freeRide: false, demo: true, state: access.state),
                  "expiry also stops full replay when Demo was already selected")
            check(ProAccessPolicy.canRunIndoor(freeRide: true, demo: true, state: access.state),
                  "free Indoor Demo remains usable after trial expiry")
        }

        for requestedDemo in [false, true] {
            for connected in [false, true] {
                check(ProAccessPolicy.usesIndoorDemo(requestedDemo: requestedDemo,
                    state: .free, trainerConnected: connected),
                    "Free keeps Demo regardless of toggle or connected trainer")
                for state in [ProAccessState.trial(endsAt: .distantFuture), .betaPro] {
                    check(ProAccessPolicy.usesIndoorDemo(requestedDemo: requestedDemo,
                        state: state, trainerConnected: connected) == (connected ? false : requestedDemo),
                        "Pro uses real mode with trainer and preserves explicit mode otherwise")
                }
            }
        }

        print("\(assertions) Pro access assertions passed using production policy, journal and observable store; no real keychain, network or payment writes.")
    }
}
