import Foundation

enum LibraryRouteHighlights {
    enum Kind: Equatable, Sendable { case outdoor, indoor }
    struct Completion: Equatable, Sendable {
        let id: String
        let routeID: String
        let kind: Kind
        let date: Date
    }
    struct Highlight: Identifiable, Equatable {
        let id: String
        var outdoor = 0
        var indoor = 0
        var lastUsedAt: Date
        var total: Int { outdoor + indoor }
    }

    static func localOutdoor(finalized: Bool, confirmedCycling: Bool, protected: Bool,
                             distance: Double, ridingSeconds: Int) -> Bool {
        finalized && confirmedCycling && !protected && distance.isFinite && distance > 0 && ridingSeconds > 0
    }

    static func importedOutdoor(id: String, source: String, hasRoute: Bool,
                                duration: Double?, distance: Double?) -> Bool {
        guard source == "Apple Health", id.hasPrefix("health-"),
              UUID(uuidString: String(id.dropFirst(7))) != nil, hasRoute,
              let duration, duration.isFinite, duration > 0,
              let distance, distance.isFinite, distance > 0 else { return false }
        return true
    }

    static func indoor(completed: Bool, closed: Bool, mode: String,
                       seconds: Double, distance: Double, realSensorEvidence: Bool) -> Bool {
        completed && closed && (mode == "Indoor" || mode == "Video") && realSensorEvidence &&
            seconds.isFinite && seconds > 0 && distance.isFinite && distance > 0
    }

    static func rank(_ completions: [Completion], memberships: [String: String], visibleRideIDs: Set<String>,
                     now: Date = Date(), limit: Int = 5) -> [Highlight] {
        let visibleGroups = Set(visibleRideIDs.map { memberships[$0] ?? $0 })
        var unique: [String: Completion] = [:]
        var conflicts: Set<String> = []
        for completion in completions {
            if let old = unique[completion.id], old != completion { conflicts.insert(completion.id) }
            else { unique[completion.id] = completion }
        }
        var grouped: [String: Highlight] = [:]
        for completion in unique.values where !conflicts.contains(completion.id) {
            let group = memberships[completion.routeID] ?? completion.routeID
            guard visibleGroups.contains(group), completion.date.timeIntervalSince1970.isFinite,
                  completion.date <= now else { continue }
            var value = grouped[group] ?? Highlight(id: group, lastUsedAt: completion.date)
            if completion.kind == .outdoor { value.outdoor += 1 } else { value.indoor += 1 }
            value.lastUsedAt = max(value.lastUsedAt, completion.date)
            grouped[group] = value
        }
        return Array(grouped.values.filter { $0.total >= 2 }.sorted {
            if $0.total != $1.total { return $0.total > $1.total }
            if $0.lastUsedAt != $1.lastUsedAt { return $0.lastUsedAt > $1.lastUsedAt }
            return $0.id < $1.id
        }.prefix(max(0, limit)))
    }
}
