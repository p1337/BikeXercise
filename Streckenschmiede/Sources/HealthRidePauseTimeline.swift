import Foundation

/// Local candidate for exact workout pause intervals. An interruption is not
/// evidence of a pause or a resume. Legacy snapshots have no timeline (nil).
struct HealthRidePauseTimeline: Codable, Equatable {
    struct Pause: Codable, Equatable {
        let start: Date
        let end: Date
        // True only when the session actually finished while paused.
        let endedByFinish: Bool
    }

    let startedAt: Date
    private(set) var endedAt: Date?
    private(set) var openPause: Date?
    private(set) var lastTransition: Date
    private(set) var pauses: [Pause] = []
    private(set) var reliable: Bool
    static let maximumPauses = 10000

    init(startedAt: Date) {
        self.startedAt = startedAt
        self.lastTransition = startedAt
        self.reliable = Self.finite(startedAt)
    }

    private static func finite(_ date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite
    }

    private mutating func accepts(_ at: Date) -> Bool {
        guard reliable, endedAt == nil, Self.finite(at), at >= lastTransition else {
            reliable = false
            return false
        }
        return true
    }

    mutating func pause(at: Date) {
        guard accepts(at), openPause == nil else { reliable = false; return }
        openPause = at
        lastTransition = at
    }

    private mutating func closePause(at: Date, endedByFinish: Bool) {
        guard let start = openPause else { reliable = false; return }
        if at > start {
            guard pauses.count < Self.maximumPauses else { reliable = false; return }
            pauses.append(.init(start: start, end: at, endedByFinish: endedByFinish))
        }
        openPause = nil
        lastTransition = at
    }

    mutating func resume(at: Date) {
        guard accepts(at), openPause != nil else { reliable = false; return }
        closePause(at: at, endedByFinish: false)
    }

    mutating func finish(at: Date) {
        guard accepts(at) else { return }
        if openPause != nil { closePause(at: at, endedByFinish: true) }
        guard reliable else { return }
        endedAt = at
        lastTransition = at
    }

    /// Crash recovery or an unobserved interruption must never invent events.
    mutating func markUnknownInterruption() { reliable = false }

    /// Validate again when reading persisted evidence, before constructing
    /// HealthKit workout events. No interpolation or inferred recovery events.
    func exactPauses(start: Date, end: Date) -> [Pause]? {
        guard reliable, Self.finite(start), Self.finite(end), end > start,
              startedAt == start, endedAt == end, lastTransition == end,
              openPause == nil, pauses.count <= Self.maximumPauses else { return nil }
        var previousEnd = start
        for (i, p) in pauses.enumerated() {
            guard Self.finite(p.start), Self.finite(p.end),
                  p.start >= previousEnd, p.end > p.start, p.end <= end else { return nil }
            if p.endedByFinish && (i != pauses.count - 1 || p.end != end) { return nil }
            previousEnd = p.end
        }
        return pauses
    }
}
