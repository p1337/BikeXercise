import Foundation

/// Preparatory rule core for BX-002. The graph adapter must supply a verified,
/// bicycle-legal directed incoming edge and legal outgoing edges. This core
/// never manufactures a road from angular proximity alone.
enum VerifiedRoadContinuation {
    struct Candidate: Equatable {
        let node: Int64
        let way: Int64
        let angle: Double
        var roundabout = false
    }

    struct Incoming: Hashable {
        let node: Int64
        let way: Int64
    }

    struct Point {
        let x: Double
        let y: Double
        var finite: Bool { x.isFinite && y.isFinite }
    }

    /// Relative coordinates in meters, origin at the OSM junction. These
    /// thresholds match the existing roundabout entry evidence. The adapter
    /// must sample the actual route *before* this junction on the edge.
    static func provesIncoming(origin: Point, before: Point, matched: Point) -> Bool {
        guard origin.finite, before.finite, matched.finite,
              hypot(matched.x, matched.y) <= 0.75 else { return false }
        let length = hypot(origin.x, origin.y)
        let dx = matched.x - before.x, dy = matched.y - before.y
        let travel = hypot(dx, dy)
        guard length >= 0.3, travel >= 0.5 else { return false }
        let ux = origin.x / length, uy = origin.y / length
        let projection = before.x * ux + before.y * uy
        let lateral = abs(before.x * uy - before.y * ux)
        let alignment = (-ux * dx - uy * dy) / travel
        return projection >= 0.3 && projection <= length + 0.15 && lateral <= 0.75 && alignment >= cos(25 * .pi / 180)
    }

    static func uniqueIncoming(_ matches: [Incoming]) -> Incoming? {
        let set = Set(matches)
        return set.count == 1 ? set.first : nil
    }

    /// A known continuation of the incoming way takes precedence over a
    /// shallower fork. If no same-way continuation exists, only a unique
    /// shallow legal exit is enough to continue across a split OSM way.
    /// Multiple possible edges, missing evidence or a ring require the live
    /// controller to hold and let the rider choose, not arbitrary tie-breaking.
    static func preferredStraight(incoming: Incoming?, candidates: [Candidate]) -> Int64? {
        guard let incoming, !candidates.contains(where: { $0.roundabout }) else { return nil }
        let other = candidates.filter { $0.node != incoming.node }
        guard other.allSatisfy({ $0.angle.isFinite }) else { return nil }
        let same = other.filter { $0.way == incoming.way }
        if !same.isEmpty {
            let nodes = Set(same.map(\.node))
            guard nodes.count == 1, same.allSatisfy({ abs($0.angle) <= 65 }) else { return nil }
            return nodes.first
        }
        let shallow = other.filter { abs($0.angle) <= 35 }
        let nodes = Set(shallow.map(\.node))
        return nodes.count == 1 ? nodes.first : nil
    }

    /// Existing geometry is only confirmed if the entire offered branch is
    /// present and agrees at distance-based stations. The supplied adapter
    /// uses real route/branch geometry; a short shared prefix isn't proof.
    /// Resource cap: if the offered branch exceeds 2 km, do not claim a match.
    static func matchesFullDeparture(branchLength: Double, availableRoute: Double,
                                     mandatoryStations: [Double] = [],
                                     separationAt: (Double) -> Double?) -> Bool {
        guard branchLength.isFinite, availableRoute.isFinite,
              branchLength >= 12, branchLength <= 2_000,
              availableRoute + 0.01 >= branchLength,
              mandatoryStations.count <= 4_000 else { return false }
        for station in mandatoryStations {
            guard station.isFinite, station >= 0, station <= branchLength,
                  let gap = separationAt(station), gap.isFinite, gap >= 0, gap <= 3 else { return false }
        }
        var d = 0.0
        while d < branchLength {
            guard let gap = separationAt(d), gap.isFinite, gap >= 0, gap <= 3 else { return false }
            d += 5
        }
        guard let last = separationAt(branchLength), last.isFinite, last >= 0, last <= 3 else { return false }
        return true
    }
}
