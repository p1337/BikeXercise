import Foundation

/// Selects only the live map/cockpit fix. Recording and raw Health evidence
/// keep their complete original batch and their own independent validation.
enum LiveLocationDisplayPolicy {
    struct Observation: Equatable {
        let latitude: Double
        let longitude: Double
        let horizontalAccuracy: Double
        let timestamp: Date
    }

    static func newestIndex(in observations: [Observation], after previous: Date?,
                            receivedAt now: Date) -> Int? {
        guard now.timeIntervalSince1970.isFinite else { return nil }
        let last = previous.flatMap { $0.timeIntervalSince1970.isFinite ? $0 : nil }
        var selected: Int?
        for index in observations.indices {
            let observation = observations[index]
            guard observation.latitude.isFinite, observation.longitude.isFinite,
                  (-90...90).contains(observation.latitude), (-180...180).contains(observation.longitude),
                  observation.horizontalAccuracy.isFinite,
                  observation.horizontalAccuracy >= 0, observation.horizontalAccuracy < 100,
                  observation.timestamp.timeIntervalSince1970.isFinite,
                  abs(observation.timestamp.timeIntervalSince(now)) < 30,
                  last.map({ observation.timestamp > $0 }) ?? true else { continue }
            if let prior = selected {
                let current = observations[prior]
                guard observation.timestamp > current.timestamp ||
                    (observation.timestamp == current.timestamp &&
                     observation.horizontalAccuracy < current.horizontalAccuracy) else { continue }
            }
            selected = index
        }
        return selected
    }
}
