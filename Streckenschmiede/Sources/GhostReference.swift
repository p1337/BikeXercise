import Foundation

enum GhostTimeBasis: String, Codable, Equatable {
    case active
    case elapsed

    var title: String { self == .active ? "Fahrtzeit ohne Pausen" : "Gesamtzeit inklusive Pausen" }
}

enum GhostReferenceError: LocalizedError {
    case geometry, missingTimes, invalidTimes, gap, unknownPauses, incompatible

    var errorDescription: String? {
        switch self {
        case .geometry: return "Keine vollständige vergleichbare Strecke."
        case .missingTimes: return "Die Fahrt enthält keine vollständige GPS-Zeitreihe."
        case .invalidTimes: return "Die Zeit- oder Distanzfolge der Fahrt ist widersprüchlich."
        case .gap: return "GPS- oder Abschnittslücken erlauben keinen verlässlichen Ghost."
        case .unknownPauses: return "Die Pausen dieser Fahrt sind nicht vollständig bekannt."
        case .incompatible: return "Strecke, Richtung oder vollständige Abdeckung stimmen nicht überein."
        }
    }
}

struct GhostCoordinate: Equatable, Codable {
    let latitude: Double
    let longitude: Double

    var valid: Bool {
        latitude.isFinite && longitude.isFinite &&
            (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    static func longitudeDelta(_ value: Double) -> Double {
        let value = value.truncatingRemainder(dividingBy: 360)
        return value > 180 ? value - 360 : (value < -180 ? value + 360 : value)
    }

    func meters(to other: Self) -> Double {
        let r = Double.pi / 180
        let latitudeDelta = (other.latitude - latitude) * r
        let longitudeDelta = Self.longitudeDelta(other.longitude - longitude) * r
        let a = pow(sin(latitudeDelta / 2), 2) + cos(latitude * r) * cos(other.latitude * r) * pow(sin(longitudeDelta / 2), 2)
        return 6_371_008.8 * 2 * atan2(sqrt(max(0, min(1, a))), sqrt(max(0, 1 - a)))
    }

    func interpolated(to other: Self, fraction: Double) -> Self {
        let f = max(0, min(1, fraction))
        return .init(latitude: latitude + (other.latitude - latitude) * f,
            longitude: Self.longitudeDelta(longitude + Self.longitudeDelta(other.longitude - longitude) * f))
    }

    func heading(to other: Self) -> Double {
        let r = Double.pi / 180
        let d = Self.longitudeDelta(other.longitude - longitude) * r
        let y = sin(d) * cos(other.latitude * r)
        let x = cos(latitude * r) * sin(other.latitude * r) - sin(latitude * r) * cos(other.latitude * r) * cos(d)
        return (atan2(y, x) / r + 360).truncatingRemainder(dividingBy: 360)
    }
}

/// A separate immutable comparison geometry. It never replaces navigation or
/// recording coordinates, and never connects across an undocumented GPX gap.
struct GhostRouteGeometry {
    let points: [GhostCoordinate]
    let distances: [Double]
    var length: Double { distances.last ?? 0 }

    init(points: [GhostCoordinate]) throws {
        guard points.count >= 2, points.count <= 250_000, points.allSatisfy(\.valid) else {
            throw GhostReferenceError.geometry
        }
        var distances = [0.0]
        distances.reserveCapacity(points.count)
        for i in 1..<points.count {
            let distance = points[i - 1].meters(to: points[i])
            guard distance.isFinite else { throw GhostReferenceError.geometry }
            distances.append(distances[i - 1] + distance)
        }
        guard let length = distances.last, length >= 10, length <= 2_000_000 else {
            throw GhostReferenceError.geometry
        }
        self.points = points
        self.distances = distances
    }

    private func upperIndex(for meters: Double) -> Int {
        var lo = 1, hi = distances.count - 1
        while lo < hi {
            let middle = (lo + hi) / 2
            if distances[middle] < meters { lo = middle + 1 } else { hi = middle }
        }
        return lo
    }

    func coordinate(at meters: Double) -> GhostCoordinate {
        if meters <= 0 { return points[0] }
        if meters >= length { return points[points.count - 1] }
        let i = upperIndex(for: meters)
        let span = distances[i] - distances[i - 1]
        return points[i - 1].interpolated(to: points[i], fraction: span > 0 ? (meters - distances[i - 1]) / span : 0)
    }

    func heading(at meters: Double) -> Double {
        let p = coordinate(at: max(0, meters - 2))
        let q = coordinate(at: min(length, meters + 3))
        return p.heading(to: q)
    }

    func coversPlayback(start: GhostCoordinate?, end: GhostCoordinate?, distance: Double) -> Bool {
        guard let start, let end, start.valid, end.valid, distance.isFinite else { return false }
        return start.meters(to: points[0]) <= 10 && end.meters(to: points[points.count - 1]) <= 10 &&
            abs(distance - length) <= max(15, length * 0.025)
    }

    /// Full ordered geometry in both directions, including every original
    /// vertex. Group membership alone is deliberately not sufficient.
    func isEquivalent(to other: Self) -> Bool {
        guard abs(length - other.length) <= max(15, length * 0.025),
              points[0].meters(to: other.points[0]) <= 10,
              points[points.count - 1].meters(to: other.points[other.points.count - 1]) <= 10 else { return false }
        func check(_ a: Self, _ b: Self) -> Bool {
            var total = 0.0
            for i in a.points.indices {
                if i % 1024 == 0, Task.isCancelled { return false }
                let deviation = a.points[i].meters(to: b.coordinate(at: a.distances[i] / a.length * b.length))
                guard deviation <= 12 else { return false }
                total += deviation
            }
            return total / Double(a.points.count) <= 6
        }
        return check(self, other) && check(other, self)
    }

    struct Projection {
        let meters: Double
        let crossTrack: Double
    }

    /// Projection is constrained to an already plausible progress window.
    /// Similar matches on two distant legs of a crossing are unavailable.
    func project(_ coordinate: GhostCoordinate, from lower: Double, through upper: Double,
                 maximumCrossTrack: Double, course: Double? = nil) -> Projection? {
        guard coordinate.valid, lower.isFinite, upper.isFinite, lower <= upper else { return nil }
        let low = max(0, lower), high = min(length, upper)
        guard low <= high else { return nil }
        let first = upperIndex(for: low)
        let last = upperIndex(for: high)
        let radians = Double.pi / 180
        let scale = 6_371_008.8 * radians
        var candidates: [Projection] = []
        for i in first...last {
            let span = distances[i] - distances[i - 1]
            guard span > 0 else { continue }
            let a = points[i - 1], b = points[i]
            if let course, course.isFinite,
               abs(GhostCoordinate.longitudeDelta(a.heading(to: b) - course)) > 80 { continue }
            let xScale = scale * cos((a.latitude + b.latitude + coordinate.latitude) / 3 * radians)
            let bx = GhostCoordinate.longitudeDelta(b.longitude - a.longitude) * xScale
            let by = (b.latitude - a.latitude) * scale
            let px = GhostCoordinate.longitudeDelta(coordinate.longitude - a.longitude) * xScale
            let py = (coordinate.latitude - a.latitude) * scale
            let denominator = bx * bx + by * by
            guard denominator > 0 else { continue }
            let fraction = max(0, min(1, (px * bx + py * by) / denominator))
            let meters = distances[i - 1] + fraction * span
            guard meters >= low - 0.1, meters <= high + 0.1 else { continue }
            let cross = coordinate.meters(to: a.interpolated(to: b, fraction: fraction))
            if cross <= maximumCrossTrack { candidates.append(.init(meters: meters, crossTrack: cross)) }
        }
        guard let best = candidates.min(by: { $0.crossTrack < $1.crossTrack }) else { return nil }
        guard !candidates.contains(where: {
            abs($0.meters - best.meters) > 25 && $0.crossTrack <= best.crossTrack + 3
        }) else { return nil }
        return best
    }
}

struct GhostTimedPoint {
    let coordinate: GhostCoordinate
    let timestamp: Double
}

struct GhostPause: Equatable {
    let start: Double
    let end: Double
}

struct GhostReference {
    struct Knot: Equatable, Codable {
        let seconds: Double
        let meters: Double
    }
    let id: String
    let revision: String
    let title: String
    let basis: GhostTimeBasis
    let knots: [Knot]
    var duration: Double { knots.last?.seconds ?? 0 }
    var distance: Double { knots.last?.meters ?? 0 }

    static func make(id: String, revision: String, title: String, points: [GhostTimedPoint],
                     basis: GhostTimeBasis, exactPauses: [GhostPause]?,
                     route: GhostRouteGeometry) throws -> Self {
        guard points.count >= 2, points.allSatisfy({ $0.timestamp.isFinite }) else {
            throw GhostReferenceError.missingTimes
        }
        if basis == .active, exactPauses == nil { throw GhostReferenceError.unknownPauses }
        let pauses = exactPauses ?? []
        var previousPause = -Double.infinity
        for pause in pauses {
            guard pause.start.isFinite, pause.end.isFinite, pause.start >= previousPause,
                  pause.end > pause.start else { throw GhostReferenceError.invalidTimes }
            previousPause = pause.end
        }
        let geometry = try GhostRouteGeometry(points: points.map(\.coordinate))
        guard route.isEquivalent(to: geometry) else { throw GhostReferenceError.incompatible }
        let firstTime = points[0].timestamp
        func paused(from a: Double, to b: Double) -> Double {
            pauses.reduce(0) { $0 + max(0, min(b, $1.end) - max(a, $1.start)) }
        }
        var result = [Knot(seconds: 0, meters: 0)]
        for i in 1..<points.count {
            if i % 1024 == 0 { try Task.checkCancellation() }
            let a = points[i - 1], b = points[i]
            let dt = b.timestamp - a.timestamp
            let pause = paused(from: a.timestamp, to: b.timestamp)
            let movingInterval = dt - pause
            let traveled = geometry.distances[i] - geometry.distances[i - 1]
            guard dt > 0, movingInterval >= 0 else { throw GhostReferenceError.invalidTimes }
            // A long unobserved interval is a gap, never an inferred pause or
            // a constant-speed shortcut. Exact active-time pauses may remove
            // only the interval actually stored by the recorder.
            guard movingInterval <= 30,
                  traveled <= max(2, movingInterval * 50) else { throw GhostReferenceError.gap }
            if basis == .elapsed, pause > 0, traveled > 2 { throw GhostReferenceError.gap }
            let seconds = b.timestamp - firstTime - (basis == .active ? paused(from: firstTime, to: b.timestamp) : 0)
            let meters = geometry.distances[i] / geometry.length * route.length
            guard seconds.isFinite, let previous = result.last,
                  seconds >= previous.seconds, meters >= previous.meters else { throw GhostReferenceError.invalidTimes }
            if seconds == previous.seconds {
                guard meters - previous.meters <= 0.1 else { throw GhostReferenceError.invalidTimes }
                continue
            }
            result.append(.init(seconds: seconds, meters: meters))
        }
        return try makeMeasured(id: id, revision: revision, title: title, basis: basis,
                                knots: result, requiredDistance: route.length)
    }

    static func makeMeasured(id: String, revision: String, title: String,
                             basis: GhostTimeBasis, knots: [Knot], requiredDistance: Double) throws -> Self {
        guard !id.isEmpty, !revision.isEmpty, knots.count >= 2, knots.count <= 250_000,
              let first = knots.first, let last = knots.last,
              first.seconds == 0, first.meters == 0, last.seconds > 0, last.seconds <= 366 * 24 * 3600,
              abs(last.meters - requiredDistance) <= 1,
              knots.allSatisfy({ $0.seconds.isFinite && $0.meters.isFinite && $0.seconds >= 0 && $0.meters >= 0 }) else {
            throw GhostReferenceError.invalidTimes
        }
        for i in 1..<knots.count {
            let a = knots[i - 1], b = knots[i]
            guard b.seconds > a.seconds, b.meters >= a.meters,
                  (b.seconds - a.seconds <= 30 || b.meters == a.meters),
                  b.meters - a.meters <= (b.seconds - a.seconds) * 50 + 2 else {
                throw GhostReferenceError.invalidTimes
            }
        }
        var end = knots.count - 1
        while end > 1, knots[end - 1].meters == last.meters { end -= 1 }
        return Self(id: id, revision: revision, title: title, basis: basis, knots: Array(knots[0...end]))
    }

    func meters(at seconds: Double) -> Double {
        if seconds <= 0 { return 0 }
        if seconds >= duration { return distance }
        var lo = 1, hi = knots.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if knots[mid].seconds < seconds { lo = mid + 1 } else { hi = mid }
        }
        let a = knots[lo - 1], b = knots[lo]
        return a.meters + (b.meters - a.meters) * (seconds - a.seconds) / (b.seconds - a.seconds)
    }

    /// Arrival at an equal-distance plateau is the first recorded arrival;
    /// later stationary samples must not move this same-progress reference.
    func seconds(at meters: Double) -> Double {
        if meters <= 0 { return 0 }
        if meters > distance { return duration }
        var lo = 1, hi = knots.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if knots[mid].meters < meters { lo = mid + 1 } else { hi = mid }
        }
        let a = knots[lo - 1], b = knots[lo]
        guard b.meters > a.meters else { return b.seconds }
        return a.seconds + (b.seconds - a.seconds) * (meters - a.meters) / (b.meters - a.meters)
    }
}

struct GhostReferenceSet {
    enum Role: String { case original = "Original", best = "Bestzeit", combined = "Original · Bestzeit" }
    struct Entry: Identifiable {
        let reference: GhostReference
        let role: Role
        var id: String { reference.id + ":" + reference.revision }
    }
    let route: GhostRouteGeometry
    let basis: GhostTimeBasis
    let entries: [Entry]
    let notices: [String]

    init(route: GhostRouteGeometry, basis: GhostTimeBasis, original: GhostReference?,
         candidates: [GhostReference], notices: [String] = []) {
        self.route = route
        self.basis = basis
        self.notices = notices
        let eligible = candidates.filter { $0.basis == basis && abs($0.distance - route.length) <= 1 }
        let best = eligible.sorted {
            let firstTime = ($0.duration * 1000).rounded()
            let secondTime = ($1.duration * 1000).rounded()
            if firstTime != secondTime { return firstTime < secondTime }
            if ($0.id == original?.id) != ($1.id == original?.id) { return $0.id != original?.id }
            return $0.id < $1.id
        }.first
        if let original, original.basis == basis {
            if let best, best.id == original.id, best.revision == original.revision {
                entries = [.init(reference: original, role: .combined)]
            } else {
                entries = [.init(reference: original, role: .original)] +
                    (best.map { [Entry(reference: $0, role: .best)] } ?? [])
            }
        } else { entries = best.map { [.init(reference: $0, role: .best)] } ?? [] }
    }
}
