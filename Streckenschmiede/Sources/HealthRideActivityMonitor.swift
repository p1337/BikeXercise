import Foundation
import CoreMotion

/// Supplementary exclusion only. Motion data never promotes an automatic or
/// unknown recording to cycling, and lack of motion access proves nothing.
/// Reuses an existing system motion permission without prompting at ride start.
final class HealthRideActivityMonitor {
    private let manager = CMMotionActivityManager()
    private var generation = UUID()

    func start(rideID: UUID, since start: Date, excludeAutomotive: @escaping (UUID) -> Void) {
        stop()
        guard CMMotionActivityManager.isActivityAvailable(),
              CMMotionActivityManager.authorizationStatus() == .authorized else { return }
        let token = generation
        manager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let self, self.generation == token, let activity,
                  activity.startDate >= start, activity.startDate <= Date(),
                  activity.confidence == .high, activity.automotive, !activity.cycling else { return }
            excludeAutomotive(rideID)
        }
    }

    func stop() {
        generation = UUID()
        manager.stopActivityUpdates()
    }
    deinit { manager.stopActivityUpdates() }
}
