import Foundation

enum LibraryWorldMapGeometry {
    enum Failure: LocalizedError {
        case empty, fragmented
        var errorDescription: String? {
            switch self {
            case .empty: return "Die GPS-Datei enthält keine darstellbare Strecke."
            case .fragmented: return "Die GPS-Strecke hat zu viele getrennte Abschnitte für die Übersichtskarte."
            }
        }
    }
    struct Geometry: Equatable {
        let segments: [[LibraryRouteCoordinate]]
        let overview: [[LibraryRouteCoordinate]]
    }
    static func prepare(_ document: GPXDocument) throws -> Geometry {
        try Task.checkCancellation()
        let original = LibraryRouteGeometry.coordinates(in: document).filter { $0.count >= 2 }
        guard !original.isEmpty else { throw Failure.empty }
        guard original.count <= 256 else { throw Failure.fragmented }
        let extras = original.reduce(0) { $0 + max(0, $1.count - 2) }
        let budget = max(0, 1024 - original.count * 2)
        let detailed = original.map { segment in
            sample(segment, count: 2 + (extras == 0 ? 0 : Int(Double(budget) * Double(segment.count - 2) / Double(extras))))
        }
        return Geometry(segments: detailed, overview: detailed.map { sample($0, count: max(2, 64 / detailed.count)) })
    }

    /// Keep actual source points and both ends of each segment. Distances are
    /// never carried across a source gap. This affects display only.
    static func sample(_ points: [LibraryRouteCoordinate], count: Int) -> [LibraryRouteCoordinate] {
        let count = max(2, count)
        guard points.count > count else { return points }
        var distances = [0.0]
        for index in 1..<points.count {
            distances.append(distances.last! + LibraryRouteVariantMatcher.meters(points[index - 1], points[index]))
        }
        guard let total = distances.last, total.isFinite, total > 0 else { return [points[0], points[points.count - 1]] }
        var result = [points[0]]
        var index = 1
        for part in 1..<(count - 1) {
            let target = total * Double(part) / Double(count - 1)
            while index < distances.count - 1 && distances[index] < target { index += 1 }
            if points[index] != result.last { result.append(points[index]) }
        }
        if result.last != points.last { result.append(points[points.count - 1]) }
        return result
    }

    static func hue(for rideID: String) -> Double {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in rideID.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return Double(hash & 0xFFFF) / 65_535
    }
}
