import Foundation

@main
enum SensorForgetPolicySelfTest {
    static var assertions = 0
    static let left = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let right = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let trainer = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let replacement = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static let pulse = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
        assertions += 1
    }

    static func main() throws {
        checkIndependentDevicesAndOldLists()
        checkExplicitTrainerSelection()
        try checkPersistence()
        print("SensorForgetPolicySelfTest: \(assertions) assertions passed")
    }

    static func checkIndependentDevicesAndOldLists() {
        var policy = SensorForgetPolicy()
        let historical: Set<UUID> = [left, right, trainer, pulse]
        expect(policy.eligible(historical) == historical && !policy.requiresExplicitTrainerSelection,
               "an existing installation initially keeps its known devices")

        policy.forget(left, trainer: false)
        policy.forget(pulse, trainer: false)
        expect(policy.forgottenIDs == [left, pulse], "forgetting multiple sensors preserves both exclusions")
        expect(policy.eligible(historical) == [right, trainer], "old reconnect lists cannot resurrect forgotten devices")
        expect(!policy.requiresExplicitTrainerSelection, "forgetting only sensors does not disturb trainer selection")
        let beforeRepeat = policy
        policy.forget(left, trainer: false)
        expect(policy == beforeRepeat, "repeated forgetting of a sensor is idempotent")

        let profileA: Set<UUID> = [left, trainer]
        let profileB: Set<UUID> = [left, right, pulse]
        expect(policy.eligible(profileA) == [trainer] && policy.eligible(profileB) == [right],
               "the same global exclusion applies to independently remembered bike lists")
        expect(profileA == [left, trainer] && profileB == [left, right, pulse],
               "filtering does not rewrite profiles or their old lists")
        expect(policy.eligible([]).isEmpty, "an empty reconnect list stays empty")

        policy.explicitlyConnect(left)
        expect(!policy.isForgotten(left) && policy.isForgotten(pulse),
               "explicit reconnection restores exactly the requested device")
        expect(policy.eligible(historical) == [left, right, trainer],
               "the restored device is eligible while an unrelated forgotten device remains excluded")
        let beforeExistingConnect = policy
        policy.explicitlyConnect(right)
        expect(policy == beforeExistingConnect, "connecting an already eligible device changes no exclusions")
    }

    static func checkExplicitTrainerSelection() {
        var policy = SensorForgetPolicy()
        policy.forget(trainer, trainer: true)
        expect(policy.requiresExplicitTrainerSelection && policy.isForgotten(trainer),
               "forgetting a trainer both excludes it and requires a deliberate new selection")
        let beforeRepeat = policy
        policy.forget(trainer, trainer: true)
        expect(policy == beforeRepeat, "repeated forgetting preserves the trainer selection barrier")
        expect(policy.eligible([trainer, replacement]) == [replacement]
               && policy.requiresExplicitTrainerSelection,
               "a sole remaining candidate does not grant automatic trainer selection")
        expect(!policy.explicitlySelectTrainer(trainer) && policy == beforeRepeat,
               "selecting a still-forgotten trainer is rejected without changing policy")

        policy.forget(left, trainer: false)
        policy.explicitlyConnect(left)
        policy.explicitlyConnect(trainer)
        expect(!policy.isForgotten(trainer) && policy.requiresExplicitTrainerSelection,
               "even deliberate reconnection of the trainer does not silently select it")
        policy.forget(pulse, trainer: false)
        expect(policy.requiresExplicitTrainerSelection, "unrelated sensor actions cannot clear the trainer barrier")
        expect(policy.explicitlySelectTrainer(trainer) && !policy.requiresExplicitTrainerSelection,
               "deliberate selection succeeds only after the trainer is eligible again")
        expect(policy.isForgotten(pulse), "trainer selection does not reactivate other forgotten devices")

        policy.forget(trainer, trainer: true)
        expect(policy.explicitlySelectTrainer(replacement) && !policy.requiresExplicitTrainerSelection,
               "the user may deliberately select a different eligible trainer")
        expect(policy.isForgotten(trainer), "choosing a replacement does not revive the forgotten trainer")
        let selected = policy
        expect(!policy.explicitlySelectTrainer(trainer) && policy == selected,
               "a forgotten trainer cannot override an already completed deliberate selection")

        var seeded = SensorForgetPolicy(forgottenIDs: [left], requiresExplicitTrainerSelection: true)
        expect(seeded.isForgotten(left) && seeded.requiresExplicitTrainerSelection,
               "explicit initial state preserves exclusions and the independent selection barrier")
        seeded.explicitlyConnect(left)
        expect(seeded.forgottenIDs.isEmpty && seeded.requiresExplicitTrainerSelection,
               "an empty exclusion set does not erase the still-required trainer choice")
    }

    static func checkPersistence() throws {
        let suite = "bikexercise.sensor-forget-selftest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        expect(SensorForgetStore.load(defaults: defaults) == SensorForgetPolicy(),
               "a fresh isolated defaults suite loads the initial policy")

        // These old lists deliberately still contain forgotten devices. The
        // new app-wide policy must filter them without mutating unrelated data.
        let history = [left, right, trainer, pulse].map(\.uuidString)
        let profileA = [left, trainer].map(\.uuidString)
        let profileB = [left, pulse, right, replacement].map(\.uuidString)
        let preservedRide = Data([0x42, 0x58, 0x01, 0x02])
        defaults.set(history, forKey: "sensorHistoryIDs")
        defaults.set(profileA, forKey: "test.profileA.deviceIDs")
        defaults.set(profileB, forKey: "test.profileB.deviceIDs")
        defaults.set(preservedRide, forKey: "test.existingRide")

        var policy = SensorForgetPolicy()
        policy.forget(left, trainer: false)
        policy.forget(trainer, trainer: true)
        SensorForgetStore.save(policy, defaults: defaults)
        expect(defaults.data(forKey: SensorForgetStore.defaultsKey) != nil,
               "the policy is stored under its own versioned defaults key")
        let encoded = try JSONEncoder().encode(policy)
        let decoded = try JSONDecoder().decode(SensorForgetPolicy.self, from: encoded)
        expect(decoded == policy,
               "Codable preserves both the device set and trainer selection requirement")

        // Recreate the store reader rather than reading a retained policy value.
        let reopened = UserDefaults(suiteName: suite)!
        var restored = SensorForgetStore.load(defaults: reopened)
        expect(restored == policy, "a new defaults reader restores all persisted exclusions and trainer intent")
        let oldHistory = Set((reopened.stringArray(forKey: "sensorHistoryIDs") ?? []).compactMap(UUID.init(uuidString:)))
        let oldA = Set((reopened.stringArray(forKey: "test.profileA.deviceIDs") ?? []).compactMap(UUID.init(uuidString:)))
        let oldB = Set((reopened.stringArray(forKey: "test.profileB.deviceIDs") ?? []).compactMap(UUID.init(uuidString:)))
        expect(restored.eligible(oldHistory) == [right, pulse], "persisted old history cannot reconnect forgotten devices")
        expect(restored.eligible(oldA).isEmpty && restored.eligible(oldB) == [pulse, right, replacement],
               "profile changes after reload cannot bypass global exclusions")
        expect(restored.requiresExplicitTrainerSelection && !restored.explicitlySelectTrainer(trainer),
               "the trainer guard survives a defaults round trip")
        expect(reopened.stringArray(forKey: "sensorHistoryIDs") == history
               && reopened.stringArray(forKey: "test.profileA.deviceIDs") == profileA
               && reopened.stringArray(forKey: "test.profileB.deviceIDs") == profileB
               && reopened.data(forKey: "test.existingRide") == preservedRide,
               "saving policy leaves old profiles, other devices and existing data untouched")

        restored.explicitlyConnect(left)
        SensorForgetStore.save(restored, defaults: reopened)
        let sensorRestored = SensorForgetStore.load(defaults: UserDefaults(suiteName: suite)!)
        expect(!sensorRestored.isForgotten(left) && sensorRestored.isForgotten(trainer)
               && sensorRestored.requiresExplicitTrainerSelection,
               "restarting the reader preserves one explicit reconnection without reviving the trainer")

        restored.explicitlyConnect(trainer)
        SensorForgetStore.save(restored, defaults: reopened)
        var trainerRestored = SensorForgetStore.load(defaults: UserDefaults(suiteName: suite)!)
        expect(trainerRestored.forgottenIDs.isEmpty && trainerRestored.requiresExplicitTrainerSelection,
               "an empty exclusion set still persists the pending deliberate trainer selection")
        expect(trainerRestored.explicitlySelectTrainer(trainer), "a restored eligible trainer accepts deliberate selection")
        SensorForgetStore.save(trainerRestored, defaults: reopened)
        expect(SensorForgetStore.load(defaults: defaults) == SensorForgetPolicy(),
               "completed reconnection and explicit selection persist without a stale barrier")

        defaults.set(Data("invalid policy".utf8), forKey: SensorForgetStore.defaultsKey)
        expect(SensorForgetStore.load(defaults: defaults) == SensorForgetPolicy(),
               "malformed stored data does not crash policy loading")
        expect(defaults.data(forKey: "test.existingRide") == preservedRide,
               "failed policy decoding does not alter unrelated data")
    }
}
