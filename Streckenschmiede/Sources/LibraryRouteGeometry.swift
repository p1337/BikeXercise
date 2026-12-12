import Foundation

enum LibraryRouteGeometry {
    /// Keep each actual track/route segment. Neither maps nor sharing may draw
    /// an invented connector across a gap in the original document.
    static func segments(in document: GPXDocument) -> [[GPXPoint]] {
        let tracks = document.tracks.flatMap { $0.segments.map(\.points) }.filter { !$0.isEmpty }
        return tracks.isEmpty ? document.routes.map(\.points).filter { !$0.isEmpty } : tracks
    }

    static func coordinates(in document: GPXDocument) -> [[LibraryRouteCoordinate]] {
        segments(in: document).map { $0.map { LibraryRouteCoordinate(latitude: $0.latitude, longitude: $0.longitude) } }
    }
}
