import Foundation

/// The HealthKit cursor is advanced only after the local transaction(s) succeed.
/// Missing routes are retried independently, including workouts older than the cursor.
enum HealthImportSyncPolicy {
    static func needsImport(changed: Bool, exists: Bool, hasRoute: Bool) -> Bool {
        changed || !exists || !hasRoute
    }

    static func canAdvanceAnchor(failures: Int, cancelled: Bool) -> Bool {
        failures == 0 && !cancelled
    }
}
