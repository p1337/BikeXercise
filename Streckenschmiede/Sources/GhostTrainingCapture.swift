import Foundation

/// Provenance is optional for older trainings. A route ID or aggregate
/// duration alone cannot reconstruct the original observed time profile.
struct GhostTrainingRoute: Codable, Equatable {
    let recordID: String
    let revision: String
    let length: Double
}

struct GhostTrainingObservation {
    let route: GhostTrainingRoute
    let activeSeconds: Double
    let meters: Double
    let valid: Bool
    let finished: Bool
}

struct GhostTrainingCapture: Codable {
    let route: GhostTrainingRoute
    private(set) var valid = true
    private(set) var finished = false
    private(set) var knots: [GhostReference.Knot] = []

    init(route: GhostTrainingRoute) { self.route = route }

    mutating func record(_ observation: GhostTrainingObservation?) {
        guard valid, !finished else { return }
        guard let value = observation, value.valid, value.route == route,
              value.activeSeconds.isFinite, value.meters.isFinite,
              value.activeSeconds >= 0, value.meters >= 0,
              value.meters <= route.length + 1, knots.count < 250_000 else { valid = false; return }
        if knots.isEmpty {
            guard value.activeSeconds <= 0.1, value.meters <= 0.1 else { valid = false; return }
            knots.append(.init(seconds: 0, meters: 0))
            return
        }
        let last = knots[knots.count - 1]
        guard value.activeSeconds >= last.seconds, value.meters >= last.meters,
              value.activeSeconds - last.seconds <= 30,
              value.meters - last.meters <= (value.activeSeconds - last.seconds) * 50 + 1 else {
            valid = false; return
        }
        if value.activeSeconds == last.seconds {
            if value.meters != last.meters { valid = false }
            return
        }
        if value.activeSeconds - last.seconds >= 0.5 || value.finished {
            knots.append(.init(seconds: value.activeSeconds, meters: value.meters))
        }
        if value.finished {
            guard abs(value.meters - route.length) <= 1 else { valid = false; return }
            finished = true
        }
    }

    func reference(id: String, title: String, expectedRoute: GhostTrainingRoute) throws -> GhostReference {
        guard valid, finished, route == expectedRoute else { throw GhostReferenceError.incompatible }
        return try GhostReference.makeMeasured(id: id, revision: route.revision, title: title,
            basis: .active, knots: knots, requiredDistance: route.length)
    }
}
