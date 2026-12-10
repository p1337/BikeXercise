import Foundation

/// Preparatory deterministic coordinator for BX-004/T07. All attempts for one
/// pending session (GPS, foreground, history, timer, manual) must use this gate.
/// The app owner serializes calls, rechecks actual snapshot ownership and
/// classifies errors from typed storage results. This code never writes files.
struct ArchiveForegroundRetryPolicy {
    enum Outcome { case saved, transientStorageFailure, unsafeOrUnclassified }
    struct Ticket: Equatable {
        let owner: UUID
        let generation: UUID
        let due: TimeInterval
    }
    struct Attempt: Equatable {
        let owner: UUID
        let generation: UUID
    }
    enum Trigger { case automaticEvent, timer(Ticket), explicitUser }
    private(set) var owner: UUID?
    private(set) var foreground = false
    private(set) var pending = false
    private(set) var ticket: Ticket?
    private(set) var automaticRetries = 0
    private(set) var stopped = false
    private var activeAttempt: Attempt?
    private var retryDue: TimeInterval?
    private var lastUptime: TimeInterval?
    // Proposed operational limits, not recording or export settings.
    static let delays: [TimeInterval] = [5, 10, 20, 40, 60]

    private mutating func acceptClock(_ now: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0, lastUptime.map({ now >= $0 }) ?? true else {
            ticket = nil; retryDue = nil; activeAttempt = nil; stopped = true
            return false
        }
        lastUptime = now
        return true
    }

    private mutating func reconcileTicket() {
        guard foreground, pending, !stopped, activeAttempt == nil,
              let owner, let due = retryDue else { ticket = nil; return }
        if ticket?.owner != owner || ticket?.due != due {
            ticket = Ticket(owner: owner, generation: UUID(), due: due)
        }
    }

    /// Invalidate a prior callback when owner changes or the app resigns active.
    /// A temporary foreground loss retains the remaining budget and deadline.
    mutating func context(owner next: UUID?, pending isPending: Bool,
                          foreground active: Bool, now: TimeInterval) {
        guard acceptClock(now) else { return }
        if next != owner {
            owner = next; automaticRetries = 0; stopped = false
            activeAttempt = nil; retryDue = nil; ticket = nil
        }
        if pending && !isPending && activeAttempt == nil {
            retryDue = nil; ticket = nil
        }
        pending = isPending && next != nil
        foreground = active
        reconcileTicket()
    }

    /// A throttled automatic event does not reschedule or consume budget.
    /// An automatic event may claim a due timer ticket; it must consume the
    /// same retry slot. No second parallel timer, GPS or history attempt.
    mutating func begin(owner expected: UUID, trigger: Trigger, now: TimeInterval) -> Attempt? {
        guard acceptClock(now), expected == owner, activeAttempt == nil else { return nil }
        switch trigger {
        case .explicitUser:
            automaticRetries = 0; stopped = false
        case .automaticEvent:
            guard !stopped, !pending || foreground else { return nil }
            if let due = retryDue {
                guard pending, now >= due, automaticRetries < Self.delays.count else { return nil }
                automaticRetries += 1
            }
        case .timer(let candidate):
            guard !stopped, foreground, pending, candidate == ticket,
                  candidate.owner == expected, now >= candidate.due,
                  automaticRetries < Self.delays.count else { return nil }
            automaticRetries += 1
        }
        ticket = nil; retryDue = nil
        let attempt = Attempt(owner: expected, generation: UUID())
        activeAttempt = attempt
        return attempt
    }

    /// Only the exact current attempt may schedule a retry. The actual
    /// pending phase must be checked after the durable operation, not assumed.
    mutating func complete(_ attempt: Attempt, outcome: Outcome,
                           pending isPending: Bool, now: TimeInterval) {
        guard acceptClock(now), activeAttempt == attempt, attempt.owner == owner else { return }
        activeAttempt = nil; pending = isPending; ticket = nil; retryDue = nil
        switch outcome {
        case .saved, .unsafeOrUnclassified:
            stopped = true
        case .transientStorageFailure:
            guard pending, automaticRetries < Self.delays.count else { stopped = true; return }
            let due = now + Self.delays[automaticRetries]
            guard due.isFinite, due > now else { stopped = true; return }
            retryDue = due
            reconcileTicket()
        }
    }
}
