import Foundation

/// A user's one-shot ride/couple action may wait for initial discovery,
/// telemetry and route readiness. A timer must not silently discard it.
/// This object never authorizes FTMS itself; the hub still validates every
/// transport, model, ownership, freshness and acknowledged-control condition.
struct IndoorTrainerStartIntent {
    private(set) var isPending = false
    private(set) var trainerID: UUID?

    mutating func request(selectedTrainer: UUID?) {
        isPending = true
        trainerID = selectedTrainer
    }

    mutating func cancel() {
        isPending = false
        trainerID = nil
    }

    /// Only the first nil -> selected transition belongs to the original
    /// request. Losing or replacing a bound trainer is a terminal event.
    mutating func preserveOnTrainerChange(from previous: UUID?, to current: UUID?) -> Bool {
        guard isPending else { return false }
        if previous == current, current == trainerID { return true }
        if previous == nil, let current, trainerID == nil || trainerID == current {
            trainerID = current
            return true
        }
        cancel()
        return false
    }

    /// Consumes BEFORE the caller requests control. A rejected request or
    /// later reconnect cannot reuse the original user action.
    mutating func consume(selectedTrainer: UUID?, rideIsActive: Bool,
                          prerequisitesReady: Bool) -> UUID? {
        guard isPending else { return nil }
        guard rideIsActive else { cancel(); return nil }
        guard let selectedTrainer else {
            if trainerID != nil { cancel() }
            return nil
        }
        guard let trainerID else {
            // SwiftUI may publish the new hub ID before its onChange callback
            // reaches the view. Wait for that callback to bind the initial ID;
            // otherwise the view could start and immediately stop this session
            // when the delayed selection callback finally arrives.
            return nil
        }
        if trainerID != selectedTrainer {
            cancel()
            return nil
        }
        guard prerequisitesReady else { return nil }
        cancel()
        return selectedTrainer
    }
}
