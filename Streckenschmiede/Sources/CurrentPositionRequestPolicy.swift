import Foundation

/// The request identity is also checked against the actual CLLocationManager
/// in the adapter. Cached fixes predating this request by more than two seconds
/// are not used to silently prepare a route at an old position.
struct CurrentPositionRequestPolicy {
    static let timeoutSeconds: TimeInterval = 20
    static let maximumAccuracyMeters = 100.0
    private(set) var active: Ticket?

    struct Ticket: Equatable {
        let id = UUID()
        let startedAt: Date
    }

    mutating func begin(at date: Date) -> Ticket {
        let ticket = Ticket(startedAt: date)
        active = ticket
        return ticket
    }

    func matches(_ ticket: Ticket) -> Bool { active == ticket }

    func acceptsFix(for ticket: Ticket, latitude: Double, longitude: Double,
                    accuracy: Double, timestamp: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(timestamp)
        let elapsed = now.timeIntervalSince(ticket.startedAt)
        return matches(ticket) && latitude.isFinite && longitude.isFinite &&
            (-90...90).contains(latitude) && (-180...180).contains(longitude) &&
            accuracy.isFinite && (0...Self.maximumAccuracyMeters).contains(accuracy) &&
            age.isFinite && (-2...20).contains(age) &&
            elapsed.isFinite && (0...Self.timeoutSeconds).contains(elapsed) &&
            timestamp >= ticket.startedAt.addingTimeInterval(-2)
    }

    mutating func cancel() { active = nil }
}
