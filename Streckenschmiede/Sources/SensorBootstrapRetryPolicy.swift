import Foundation

/// Retry only idempotent BLE discovery/metadata work. A connection generation
/// and GATT-object identity prevent an old timer from touching a new channel.
enum SensorBootstrapOperation: Hashable {
    case services
    case characteristics(ObjectIdentifier)
    case read(ObjectIdentifier)
    case subscribe(ObjectIdentifier)
}

struct SensorBootstrapRetryPolicy {
    struct Ticket: Equatable {
        let id = UUID()
        let generation: UUID
        let operation: SensorBootstrapOperation
        let attempt: Int
        var delay: TimeInterval { [0.5, 1, 2][attempt - 1] }
    }

    private let generation = UUID()
    private var attempts: [SensorBootstrapOperation: Int] = [:]
    private var pending: [SensorBootstrapOperation: Ticket] = [:]

    mutating func retry(_ operation: SensorBootstrapOperation) -> Ticket? {
        guard pending[operation] == nil else { return nil }
        let attempt = (attempts[operation] ?? 0) + 1
        guard attempt <= 3 else { return nil }
        let ticket = Ticket(generation: generation, operation: operation, attempt: attempt)
        attempts[operation] = attempt
        pending[operation] = ticket
        return ticket
    }

    mutating func claim(_ ticket: Ticket) -> Bool {
        guard ticket.generation == generation, pending[ticket.operation] == ticket else { return false }
        pending.removeValue(forKey: ticket.operation)
        return true
    }

    mutating func succeeded(_ operation: SensorBootstrapOperation) {
        pending.removeValue(forKey: operation)
        attempts.removeValue(forKey: operation)
    }

    func exhausted(_ operation: SensorBootstrapOperation) -> Bool {
        pending[operation] == nil && (attempts[operation] ?? 0) >= 3
    }
}
