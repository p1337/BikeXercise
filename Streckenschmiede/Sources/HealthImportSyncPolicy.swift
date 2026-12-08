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

    // Missing or invalid newly read values must not erase previously saved measurements.
    static func preservedMetric(_ incoming: Double?, previous: Double?) -> Double? {
        if let incoming, incoming.isFinite, incoming >= 0 { return incoming }
        if let previous, previous.isFinite, previous >= 0 { return previous }
        return nil
    }

    // Preserve the original local route, including a route saved while another query awaited HealthKit.
    static func preservedRoute(_ incoming: Data?, previous: Data?) -> Data? {
        if let previous, !previous.isEmpty { return previous }
        if let incoming, !incoming.isEmpty { return incoming }
        return nil
    }
}
