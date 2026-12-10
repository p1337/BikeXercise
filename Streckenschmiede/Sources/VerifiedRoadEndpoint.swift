import Foundation

/// Preparatory rule core for BX-002 rolling free-route extension. All points
/// are in a local metric frame centered at the *existing* route endpoint.
/// The adapter must supply bicycle-legal directed graph edges, not map pixels
/// or a guessed nearest road. No side-probe or coordinate jump is authorized.
enum VerifiedRoadEndpoint {
    typealias Point = VerifiedRoadContinuation.Point
    struct EdgeID: Hashable {
        let source: Int64
        let target: Int64
        let way: Int64
    }
    struct Edge {
        let id: EdgeID
        let a: Point
        let b: Point
        var roundabout = false
    }
    struct Selection: Equatable {
        let incoming: EdgeID
        let continuation: EdgeID
        let startsAtVertex: Bool
    }

    /// The point immediately preceding the endpoint must actually lie on the
    /// same directed segment. The finite 0.75 m evidence tolerance is not a
    /// permission to choose among parallel roads: two matches are ambiguous.
    static func select(before: Point, edges: [Edge], tolerance: Double = 0.75) -> Selection? {
        guard before.finite, tolerance.isFinite, (0...0.75).contains(tolerance),
              hypot(before.x,before.y) >= 0.5 else { return nil }
        var matches: [EdgeID: (Edge,Bool)] = [:]
        for edge in edges {
            guard edge.a.finite, edge.b.finite, edge.id.source != edge.id.target else { continue }
            let dx = edge.b.x - edge.a.x, dy = edge.b.y - edge.a.y
            let length = hypot(dx,dy)
            guard length.isFinite, length >= 0.5 else { continue }
            let ux = dx/length, uy = dy/length
            func projection(_ p: Point) -> (Double,Double) {
                let x = p.x-edge.a.x, y = p.y-edge.a.y
                return (x*ux+y*uy, abs(x*uy-y*ux))
            }
            let (end, endError) = projection(.init(x:0,y:0))
            let (prior, priorError) = projection(before)
            let alignment = (-before.x*ux-before.y*uy)/hypot(before.x,before.y)
            guard endError <= tolerance, priorError <= tolerance,
                  prior >= -0.15, end <= length + 0.15,
                  end-prior >= 0.3, alignment >= cos(25 * .pi / 180) else { continue }
            let atVertex = hypot(edge.b.x,edge.b.y) <= tolerance
            // Near a vertex, demand a near-exact endpoint. Otherwise a mid-edge
            // point must have positive verified continuation along that edge.
            guard atVertex || (end >= 0 && length-end > 0.5) else { continue }
            if let old = matches[edge.id] {
                // Conflicting duplicate geometry is not proof.
                guard old.1 == atVertex, hypot(old.0.a.x-edge.a.x,old.0.a.y-edge.a.y)<0.01,
                      hypot(old.0.b.x-edge.b.x,old.0.b.y-edge.b.y)<0.01,
                      old.0.roundabout == edge.roundabout else { return nil }
            }
            matches[edge.id] = (edge,atVertex)
        }
        guard matches.count == 1, let (incoming,atVertex) = matches.values.first,
              !incoming.roundabout else { return nil }
        if !atVertex {
            return .init(incoming:incoming.id,continuation:incoming.id,startsAtVertex:false)
        }
        let ix = incoming.b.x-incoming.a.x, iy = incoming.b.y-incoming.a.y
        var choices: [EdgeID:(Edge,Double)] = [:]
        for edge in edges where edge.id.source == incoming.id.target && edge.id.target != incoming.id.source {
            guard edge.a.finite, edge.b.finite,
                  hypot(edge.a.x-incoming.b.x,edge.a.y-incoming.b.y) <= 0.01 else { return nil }
            let dx = edge.b.x-edge.a.x, dy = edge.b.y-edge.a.y
            guard hypot(dx,dy)>=0.5 else { continue }
            let angle = atan2(ix*dy-iy*dx,ix*dx+iy*dy)*180 / .pi
            guard angle.isFinite else { return nil }
            if let old = choices[edge.id] {
                guard hypot(old.0.b.x-edge.b.x,old.0.b.y-edge.b.y)<0.01,
                      old.0.roundabout == edge.roundabout else { return nil }
            }
            choices[edge.id] = (edge,angle)
        }
        // The existing roundabout controller, not an ordinary extension,
        // owns selection of a ring exit and the directed complete maneuver.
        guard !choices.values.contains(where:{$0.0.roundabout}) else { return nil }
        if choices.count == 1, let only = choices.values.first, abs(only.1)<145 {
            return .init(incoming:incoming.id,continuation:only.0.id,startsAtVertex:true)
        }
        let candidates = choices.values.map { edge,angle in
            VerifiedRoadContinuation.Candidate(node:edge.id.target,way:edge.id.way,angle:angle,roundabout:edge.roundabout)
        }
        guard let node = VerifiedRoadContinuation.preferredStraight(
            incoming:.init(node:incoming.id.source,way:incoming.id.way),candidates:candidates) else { return nil }
        let preferred = choices.values.filter{$0.0.id.target == node}
        let sameWay = preferred.filter{$0.0.id.way == incoming.id.way}
        let proven = sameWay.isEmpty ? preferred : sameWay
        guard proven.count == 1, let next = proven.first else { return nil }
        return .init(incoming:incoming.id,continuation:next.0.id,startsAtVertex:true)
    }
}
