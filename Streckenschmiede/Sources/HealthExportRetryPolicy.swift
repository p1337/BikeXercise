import Foundation

/// A foreground retry schedule, never a promise of suspended iOS execution.
/// A user action or a new finalized ride starts a fresh, bounded backoff.
struct HealthExportRetryPolicy {
    private(set) var attempt = 0
    static let delays: [TimeInterval] = [2, 5, 15, 60, 300]

    mutating func reset() { attempt = 0 }
    mutating func nextDelay() -> TimeInterval {
        let value = Self.delays[min(attempt, Self.delays.count - 1)]
        attempt = min(attempt + 1, Self.delays.count - 1)
        return value
    }
}
