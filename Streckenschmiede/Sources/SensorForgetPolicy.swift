import Foundation

/// App-wide exclusions survive remembered lists, profile switches and relaunch.
/// Only an explicit connection request may make a forgotten device eligible
/// again; restoring a connection must not automatically choose another trainer.
struct SensorForgetPolicy: Codable, Equatable {
    private(set) var forgottenIDs: Set<UUID>
    private(set) var requiresExplicitTrainerSelection: Bool

    init(forgottenIDs: Set<UUID> = [], requiresExplicitTrainerSelection: Bool = false) {
        self.forgottenIDs = forgottenIDs
        self.requiresExplicitTrainerSelection = requiresExplicitTrainerSelection
    }

    func isForgotten(_ id: UUID) -> Bool {
        forgottenIDs.contains(id)
    }

    func eligible(_ ids: Set<UUID>) -> Set<UUID> {
        ids.subtracting(forgottenIDs)
    }

    mutating func forget(_ id: UUID, trainer: Bool) {
        forgottenIDs.insert(id)
        if trainer { requiresExplicitTrainerSelection = true }
    }

    mutating func explicitlyConnect(_ id: UUID) {
        forgottenIDs.remove(id)
        // Connecting, including to the forgotten trainer, does not select it.
    }

    mutating func explicitlySelectTrainer(_ id: UUID) -> Bool {
        guard !isForgotten(id) else { return false }
        requiresExplicitTrainerSelection = false
        return true
    }
}

enum SensorForgetStore {
    static let defaultsKey = "bikexercise.forgotten-bluetooth-devices.v1"

    static func load(defaults: UserDefaults = .standard) -> SensorForgetPolicy {
        guard let data = defaults.data(forKey: defaultsKey),
              let policy = try? JSONDecoder().decode(SensorForgetPolicy.self, from: data) else {
            return SensorForgetPolicy()
        }
        return policy
    }

    static func save(_ policy: SensorForgetPolicy, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(policy) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}
