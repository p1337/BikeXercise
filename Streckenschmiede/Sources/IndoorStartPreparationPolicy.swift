import Foundation

/// One preparation owns one exact editor snapshot. A late location, address or
/// route result must never replace a newer choice or a ride already in progress.
struct IndoorStartPreparationPolicy {
    struct Input: Equatable {
        var start: String
        var destination: String
        var guided: Bool
        var startLatitude: Double?
        var startLongitude: Double?
        var destinationLatitude: Double?
        var destinationLongitude: Double?

        var hasStart: Bool {
            !start.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        var hasDestination: Bool {
            !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        var canCalculate: Bool { hasStart && (!guided || hasDestination) }
        var isEmpty: Bool {
            !hasStart && !hasDestination && !guided &&
                startLatitude == nil && startLongitude == nil &&
                destinationLatitude == nil && destinationLongitude == nil
        }
    }

    struct Ticket: Equatable {
        let id = UUID()
        let input: Input
    }

    private(set) var automaticAttempted = false
    private var active: Ticket?
    private var ownedInput: Input?

    mutating func beginAutomatic(input: Input, freeMode: Bool,
                                 hasRoute: Bool, rideActive: Bool) -> Ticket? {
        guard !automaticAttempted else { return nil }
        automaticAttempted = true
        guard freeMode, !hasRoute, !rideActive, input.isEmpty else { return nil }
        return begin(input: input, freeMode: freeMode, rideActive: rideActive)
    }

    mutating func begin(input: Input, freeMode: Bool, rideActive: Bool) -> Ticket? {
        guard freeMode, !rideActive else { return nil }
        automaticAttempted = true
        let ticket = Ticket(input: input)
        active = ticket
        ownedInput = input
        return ticket
    }

    // Keep the accepted editor snapshot after completion as SwiftUI can
    // deliver its programmatic onChange after a cached result has finished.
    // The first different edit or explicit cancellation releases it.
    func ownsInput(_ input: Input) -> Bool { ownedInput == input }

    func accepts(_ ticket: Ticket, input: Input, rideActive: Bool) -> Bool {
        active == ticket && ticket.input == input && !rideActive
    }

    mutating func finish(_ ticket: Ticket) {
        if active == ticket { active = nil }
    }

    mutating func cancel() {
        automaticAttempted = true
        active = nil
        ownedInput = nil
    }
}
