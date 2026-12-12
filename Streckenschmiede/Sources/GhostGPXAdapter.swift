import Foundation

enum GhostGPXAdapter {
    static func continuousPoints(_ document: GPXDocument) throws -> [GPXPoint] {
        let segments = document.tracks.flatMap(\.segments).map(\.points).filter { !$0.isEmpty }
        if !segments.isEmpty {
            guard segments.count == 1 else { throw GhostReferenceError.gap }
            return segments[0]
        }
        let routes = document.routes.map(\.points).filter { !$0.isEmpty }
        guard routes.count == 1 else { throw GhostReferenceError.gap }
        return routes[0]
    }

    static func geometry(_ document: GPXDocument) throws -> GhostRouteGeometry {
        try GhostRouteGeometry(points: continuousPoints(document).map {
            .init(latitude: $0.latitude, longitude: $0.longitude)
        })
    }

    static func reference(document: GPXDocument, id: String, revision: String,
                          basis: GhostTimeBasis, exactPauses: [GhostPause]?,
                          route: GhostRouteGeometry) throws -> GhostReference {
        let points = try continuousPoints(document)
        var timed: [GhostTimedPoint] = []
        timed.reserveCapacity(points.count)
        for point in points {
            guard let timestamp = point.timestamp else { throw GhostReferenceError.missingTimes }
            timed.append(.init(coordinate: .init(latitude: point.latitude, longitude: point.longitude),
                               timestamp: timestamp.timeIntervalSince1970))
        }
        return try GhostReference.make(id: id, revision: revision,
            title: document.primaryName ?? "Gespeicherte Fahrt", points: timed,
            basis: basis, exactPauses: exactPauses, route: route)
    }
}
