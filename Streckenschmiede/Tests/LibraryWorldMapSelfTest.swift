import Foundation

@main
enum LibraryWorldMapSelfTest {
    static var assertions = 0
    static func expect(_ value: Bool, _ message: String) {
        assertions += 1
        precondition(value, "LibraryWorldMapSelfTest: " + message)
    }
    static func rejected(_ message: String, _ operation: () throws -> Void) {
        do { try operation(); preconditionFailure(message) }
        catch { assertions += 1 }
    }
    static func main() throws {
        let regions = [(48.0, 9.0), (52.0, 13.0), (50.0, 19.0)]
        let segments = regions.map { latitude, longitude in
            GPXTrackSegment(points: (0..<2000).map { offset in
                GPXPoint(latitude: latitude + sin(Double(offset) / 100) * 0.001,
                    longitude: longitude + Double(offset) * 0.00001)
            })
        }
        let document = GPXDocument(version: "1.1", creator: "test", waypoints: [], routes: [],
            tracks: [GPXTrack(segments: segments)])
        let original = document
        let geometry = try LibraryWorldMapGeometry.prepare(document)
        let coordinates = LibraryRouteGeometry.coordinates(in: document)
        expect(geometry.segments.count == 3 && geometry.overview.count == 3,
               "separate geographic regions remain separate lines at both zoom detail levels")
        expect(geometry.segments.reduce(0, { $0 + $1.count }) <= 1024,
               "each cached route has a bounded detailed point count")
        expect(geometry.overview.reduce(0, { $0 + $1.count }) <= 64,
               "coarse routes carry a separate smaller geometry")
        for index in coordinates.indices {
            expect(geometry.segments[index].first == coordinates[index].first &&
                   geometry.segments[index].last == coordinates[index].last,
                   "detail preserves both real segment endpoints")
            expect(geometry.overview[index].first == coordinates[index].first &&
                   geometry.overview[index].last == coordinates[index].last,
                   "coarse display preserves both real segment endpoints")
            expect(geometry.segments[index].allSatisfy { coordinates[index].contains($0) },
                   "display simplification uses real source coordinates only")
            let indices = geometry.segments[index].compactMap { coordinates[index].firstIndex(of: $0) }
            expect(zip(indices, indices.dropFirst()).allSatisfy { $0 < $1 }, "source ordering never changes")
        }
        expect(document == original, "display cache construction never mutates original data")
        let first = LibraryWorldMapGeometry.hue(for: "local-a")
        expect(first == LibraryWorldMapGeometry.hue(for: "local-a") && (0...1).contains(first),
               "individual ride color is stable and independent of library order")
        expect(first != LibraryWorldMapGeometry.hue(for: "local-b"), "distinct example rides retain distinct colors")
        var noGPS = document
        noGPS.tracks = []
        noGPS.waypoints = [GPXPoint(latitude: 0, longitude: 0)]
        rejected("a waypoint is not invented as a recorded ride") { _ = try LibraryWorldMapGeometry.prepare(noGPS) }
        var fragmented = document
        fragmented.tracks[0].segments = Array(repeating: GPXTrackSegment(points: Array(segments[0].points.prefix(2))), count: 257)
        rejected("excessive source fragmentation is explicit instead of dropping or joining segments") {
            _ = try LibraryWorldMapGeometry.prepare(fragmented)
        }
        let duplicates = Array(repeating: LibraryRouteCoordinate(latitude: 48, longitude: 9), count: 100)
        let reduced = LibraryWorldMapGeometry.sample(duplicates, count: 8)
        expect(reduced.count == 2 && reduced.first == duplicates.first && reduced.last == duplicates.last,
               "stationary points cannot make nonfinite simplification coordinates")
        print("LibraryWorldMapSelfTest: \(assertions) production display-geometry assertions passed")
    }
}
