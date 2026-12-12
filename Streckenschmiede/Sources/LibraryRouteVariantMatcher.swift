import Foundation

struct LibraryRouteCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

/// A conservative route-grouping heuristic, never proof that two timed rides
/// are interchangeable for a personal best. Original geometry stays intact.
enum LibraryRouteVariantMatcher {
    struct Shape: Equatable, Sendable {
        let points: [LibraryRouteCoordinate]
        let distances: [Double]
        let length: Double
    }

    private struct XY {
        let x: Double
        let y: Double
        static func -(lhs: Self, rhs: Self) -> Self { Self(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
        var length: Double { hypot(x, y) }
        func dot(_ other: Self) -> Double { x * other.x + y * other.y }
    }

    private struct Cell: Hashable { let x: Int; let y: Int }

    static func shape(segments: [[LibraryRouteCoordinate]]) -> Shape? {
        let segments = segments.filter { !$0.isEmpty }
        guard !segments.isEmpty, segments.allSatisfy({ $0.count >= 2 }) else { return nil }
        var coordinates: [LibraryRouteCoordinate] = []
        for segment in segments {
            // A pause at the same place is usable. A missing geographical
            // section is not silently interpolated for automatic grouping.
            if let previous = coordinates.last, let first = segment.first,
               meters(previous, first) > 20 { return nil }
            coordinates.append(contentsOf: segment)
        }
        return shape(coordinates)
    }

    static func shape(_ coordinates: [LibraryRouteCoordinate]) -> Shape? {
        guard coordinates.count >= 2,
              coordinates.allSatisfy({ $0.latitude.isFinite && $0.longitude.isFinite &&
                  (-85...85).contains($0.latitude) && (-180...180).contains($0.longitude) }) else { return nil }
        var clean = [coordinates[0]]
        var distances = [0.0]
        for point in coordinates.dropFirst() {
            let distance = meters(clean.last!, point)
            guard distance.isFinite, distance <= 2000 else { return nil }
            if distance < 0.5 { continue }
            clean.append(point)
            distances.append(distances.last! + distance)
        }
        guard clean.count >= 2, let length = distances.last, (300...300_000).contains(length) else { return nil }
        let count = min(2048, max(16, Int(ceil(length / 20))))
        var sampled: [LibraryRouteCoordinate] = []
        var positions: [Double] = []
        var index = 1
        for step in 0...count {
            let position = length * Double(step) / Double(count)
            while index < distances.count - 1 && distances[index] < position { index += 1 }
            let fraction = min(1, max(0, (position - distances[index - 1]) / (distances[index] - distances[index - 1])))
            let a = clean[index - 1], b = clean[index]
            let longitude = a.longitude + longitudeDelta(b.longitude - a.longitude) * fraction
            sampled.append(LibraryRouteCoordinate(latitude: a.latitude + (b.latitude - a.latitude) * fraction,
                longitude: longitudeDelta(longitude)))
            positions.append(position)
        }
        return Shape(points: sampled, distances: positions, length: length)
    }

    static func matches(_ a: Shape, _ b: Shape) -> Bool {
        guard min(a.length, b.length) / max(a.length, b.length) >= 0.80,
              let aStart = a.points.first, let bStart = b.points.first,
              let aEnd = a.points.last, let bEnd = b.points.last,
              meters(aStart, bStart) <= 60, meters(aEnd, bEnd) <= 60 else { return false }
        // Both geometries must use the SAME tangent plane. Two separate
        // origins would make different nearby parallel roads look identical.
        let latitude = (aStart.latitude + bStart.latitude) / 2
        let longitude = aStart.longitude
        func project(_ point: LibraryRouteCoordinate) -> XY {
            XY(x: longitudeDelta(point.longitude - longitude) * .pi / 180 * 6_371_000 * cos(latitude * .pi / 180),
               y: (point.latitude - latitude) * .pi / 180 * 6_371_000)
        }
        let pa = a.points.map(project), pb = b.points.map(project)
        guard (pa + pb).allSatisfy({ abs($0.x) < 300_000 && abs($0.y) < 300_000 }) else { return false }
        return covered(a, projected: pa, by: b, reference: pb) && covered(b, projected: pb, by: a, reference: pa)
    }

    private static func covered(_ query: Shape, projected: [XY], by target: Shape, reference: [XY]) -> Bool {
        let cellSize = 60.0
        var grid: [Cell: [Int]] = [:]
        for index in 0..<(reference.count - 1) {
            let a = reference[index], b = reference[index + 1]
            let left = Int(floor(min(a.x, b.x) / cellSize)), right = Int(floor(max(a.x, b.x) / cellSize))
            let bottom = Int(floor(min(a.y, b.y) / cellSize)), top = Int(floor(max(a.y, b.y) / cellSize))
            for x in left...right {
                for y in bottom...top { grid[Cell(x: x, y: y), default: []].append(index) }
            }
        }
        var coveredMeters = 0.0
        var deviations: [Double] = []
        var progress = 0.0
        var firstProgress: Double?
        var lastQuery = 0.0
        for index in projected.indices {
            let point = projected[index]
            let tangent = projected[min(index + 1, projected.count - 1)] - projected[max(0, index - 1)]
            guard tangent.length > 0 else { continue }
            let cell = Cell(x: Int(floor(point.x / cellSize)), y: Int(floor(point.y / cellSize)))
            var candidates: Set<Int> = []
            for x in (cell.x - 1)...(cell.x + 1) {
                for y in (cell.y - 1)...(cell.y + 1) { candidates.formUnion(grid[Cell(x: x, y: y)] ?? []) }
            }
            let queryProgress = query.distances[index]
            let travelled = queryProgress - lastQuery
            let expected = progress + travelled
            var best: (distance: Double, along: Double, score: Double)?
            for segment in candidates {
                let a = reference[segment], direction = reference[segment + 1] - a
                let length = direction.length
                guard length > 0, tangent.dot(direction) / (tangent.length * length) >= 0.25 else { continue }
                let offset = point - a
                let fraction = min(1, max(0, offset.dot(direction) / (length * length)))
                let nearest = XY(x: a.x + direction.x * fraction, y: a.y + direction.y * fraction)
                let distance = (point - nearest).length
                let along = target.distances[segment] + (target.distances[segment + 1] - target.distances[segment]) * fraction
                guard distance <= 25, along >= progress - 25,
                      along - progress <= max(100, travelled * 2.5 + 25) else { continue }
                let score = distance + 0.02 * abs(along - expected)
                if best == nil || score < best!.score { best = (distance, along, score) }
            }
            guard let best else { continue }
            let before = index == 0 ? 0 : (query.distances[index] - query.distances[index - 1]) / 2
            let after = index == projected.count - 1 ? 0 : (query.distances[index + 1] - query.distances[index]) / 2
            coveredMeters += before + after
            deviations.append(best.distance)
            if firstProgress == nil { firstProgress = best.along }
            progress = max(progress, best.along)
            lastQuery = queryProgress
        }
        guard coveredMeters / query.length >= 0.85, !deviations.isEmpty,
              (firstProgress ?? .infinity) <= 80, progress >= target.length - 80 else { return false }
        deviations.sort()
        return deviations[deviations.count / 2] <= 8
    }

    static func meters(_ a: LibraryRouteCoordinate, _ b: LibraryRouteCoordinate) -> Double {
        let latitude = (b.latitude - a.latitude) * .pi / 180
        let longitude = longitudeDelta(b.longitude - a.longitude) * .pi / 180
        let value = pow(sin(latitude / 2), 2) + cos(a.latitude * .pi / 180) * cos(b.latitude * .pi / 180) * pow(sin(longitude / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(max(0, value))))
    }

    private static func longitudeDelta(_ value: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: 360)
        if remainder > 180 { return remainder - 360 }
        if remainder < -180 { return remainder + 360 }
        return remainder
    }
}
