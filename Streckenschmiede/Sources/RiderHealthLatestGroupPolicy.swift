import Foundation

/// The HealthKit adapter provides a time-ordered head and the complete group
/// of samples with that exact end time. This policy is independently testable.
/// No fallback past a conflicting valid group; no use of a truncated group.
enum RiderHealthLatestGroupPolicy {
    enum Failure: Error { case incomplete }
    struct Group {
        let timestamp: Date
        let receivedCount: Int
        let allTimestampsMatch: Bool
        let readings: [RiderHealthReading]
    }
    static let maximumTies = 1024
    static let maximumGroups = 32

    @MainActor static func read(kind: RiderHealthReading.Kind, now: Date,
                                head: (Date?) async throws -> Date?,
                                ties: (Date) async throws -> Group) async throws -> [RiderHealthReading] {
        guard now.timeIntervalSinceReferenceDate.isFinite else { throw Failure.incomplete }
        var olderThan: Date?
        for _ in 0..<maximumGroups {
            try Task.checkCancellation()
            guard let timestamp = try await head(olderThan) else { return [] }
            guard timestamp.timeIntervalSinceReferenceDate.isFinite, timestamp <= now,
                  olderThan.map({ timestamp < $0 }) ?? true else { throw Failure.incomplete }
            let group = try await ties(timestamp)
            try Task.checkCancellation()
            guard group.timestamp == timestamp, group.receivedCount > 0,
                  group.receivedCount <= maximumTies, group.allTimestampsMatch,
                  group.readings.count <= group.receivedCount,
                  group.readings.allSatisfy({ $0.kind == kind && $0.measuredAt == timestamp }) else { throw Failure.incomplete }
            // Return the entire valid group even if values disagree. The
            // prefill core decides whether there is an unambiguous reading.
            let valid = group.readings.filter { RiderHealthPrefillCore.latest(kind, readings: [$0], now: now) != nil }
            if !valid.isEmpty { return valid }
            olderThan = timestamp
        }
        throw Failure.incomplete
    }
}
