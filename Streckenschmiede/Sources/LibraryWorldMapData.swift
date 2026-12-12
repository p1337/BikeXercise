import Foundation

struct LibraryWorldMapSource: Identifiable, Sendable {
    let id: String
    let title: String
    let sourceLabel: String
    let date: Date
    let distance: Double?
    let localRideID: UUID?
    let localURL: URL?
}

struct LibraryWorldMapRoute: Identifiable, Sendable {
    let source: LibraryWorldMapSource
    let revision: String
    let segments: [[LibraryRouteCoordinate]]
    let overview: [[LibraryRouteCoordinate]]
    var id: String { source.id }
    var anchor: LibraryRouteCoordinate { segments[0][segments[0].count / 2] }
}

enum LibraryWorldMapData {
    static func load(_ source: LibraryWorldMapSource) throws -> LibraryWorldMapRoute {
        guard let selected = SelectedRideReplaySource(recordID: source.id, localRideID: source.localRideID) else {
            throw SelectedRideReplaySource.Failure.unavailable
        }
        let snapshot = try LibraryRouteSourceLoader.snapshot(source: selected, localURL: source.localURL)
        let geometry = try LibraryWorldMapGeometry.prepare(snapshot.document)
        return LibraryWorldMapRoute(source: source, revision: snapshot.revisionSHA256,
            segments: geometry.segments, overview: geometry.overview)
    }
}
