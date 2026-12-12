import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

@main
enum LibraryRouteShareSelfTest {
    static var assertions = 0
    static func expect(_ value: Bool, _ message: String) {
        assertions += 1
        precondition(value, "LibraryRouteShareSelfTest: " + message)
    }
    static func rejected(_ message: String, _ operation: () throws -> Void) {
        do { try operation(); preconditionFailure(message) }
        catch { assertions += 1 }
    }
    static func point(_ meters: Double, elevation: Double? = 20) -> GPXPoint {
        var point = GPXPoint(latitude: 0, longitude: meters / 6_371_000 * 180 / .pi,
            elevationMeters: elevation, timestamp: Date(timeIntervalSince1970: 1_700_000_000 + meters),
            name: "Private-2026-12-12", detail: "Privater Kommentar", symbol: "Home", type: "Private")
        point.extensions = GPXPointExtensions(heartRateBpm: 142, cadenceRpm: 84,
            temperatureCelsius: 21, powerWatts: 200, speedMetersPerSecond: 7)
        return point
    }

    static func main() throws {
        let original = GPXDocument(version: "1.1", creator: "Private Recorder 2026-12-12 ride-123",
            waypoints: [point(-100)], routes: [], tracks: [GPXTrack(name: "Private-2026-12-12",
                detail: "Privater Start", segments: [
                    GPXTrackSegment(points: [point(0), point(100, elevation: nil), point(200), point(300)]),
                    GPXTrackSegment(points: [point(1000), point(1100), point(1200), point(1300)])])])
        let originalValue = original
        let originalBytes = try GPXCodec.encode(original)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("route-share-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("private-2026-12-12-original.gpx")
        try originalBytes.write(to: sourceURL)

        let prepared = try LibraryRouteShareExport.prepare(original, options: LibraryRouteShareOptions())
        expect(original == originalValue, "copy construction never mutates the selected original model")
        expect(prepared.document.creator == "BikeXercise" && prepared.document.primaryName == nil,
               "neutral creator and no inherited title")
        expect(prepared.document.waypoints.isEmpty && prepared.document.routes.isEmpty,
               "private waypoints and other source structures do not enter the copy")
        expect(prepared.segments.count == 2 && prepared.segments.map(\.count) == [4, 4],
               "original segment boundaries and every untrimmed allowed point survive")
        expect(prepared.segments[0][1].elevationMeters == nil,
               "a missing source altitude stays missing")
        expect(prepared.document.primaryRoutePoints.allSatisfy {
            $0.timestamp == nil && $0.name == nil && $0.detail == nil && $0.symbol == nil && $0.type == nil &&
                $0.extensions == GPXPointExtensions()
        }, "points carry only coordinates and a real optional altitude")
        expect(abs(prepared.distanceMeters - 600) < 0.02, "distance excludes the real gap between source segments")
        expect(prepared.document == (try GPXCodec.parse(data: prepared.data)),
               "preview model comes from exactly the file bytes, including coordinate rounding")
        let allowed = Allowlist()
        let parser = XMLParser(data: prepared.data)
        parser.delegate = allowed
        expect(parser.parse() && allowed.violation == nil, "positive XML field/attribute allowlist")
        expect(!String(decoding: prepared.data, as: UTF8.self).contains("2026-12-12"),
               "recording timestamp cannot leak through names or XML")
        expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 1,
               "preparing and inspecting without sharing creates no export file or transfer")

        let url = try LibraryRouteShareExport.writeTemporaryCopy(prepared, root: root)
        expect(url.lastPathComponent == "BikeXercise-Strecke.gpx" && url != sourceURL,
               "share file has a neutral name and a separate destination")
        expect(try Data(contentsOf: url) == prepared.data, "share URL contains exactly the previewed copy")
        expect(try Data(contentsOf: sourceURL) == originalBytes, "original backup remains byte-identical on disk")
        let roundTrip = try GPXCodec.parse(data: Data(contentsOf: url))
        expect(LibraryRouteGeometry.segments(in: roundTrip) == prepared.segments,
               "import of the copy retains allowed geometry, missing heights, and gaps")

        let trimmed = try LibraryRouteShareExport.prepare(original,
            options: .init(publicTitle: "Öffentlicher Kurs <Nord> & Süd", trimStartMeters: 150, trimEndMeters: 150))
        expect(trimmed.document.primaryName == "Öffentlicher Kurs <Nord> & Süd", "only an explicitly supplied public title is retained")
        expect(trimmed.segments.map(\.count) == [2, 2], "trimming clips each end without joining two source segments")
        expect(abs(trimmed.distanceMeters - 200) < 0.02, "trim distance never includes the unrecorded gap")
        expect(trimmed.segments[0].first!.longitude > prepared.segments[0][1].longitude &&
               trimmed.segments[1].last!.longitude < prepared.segments[1][2].longitude,
               "at least the requested sensitive start/end distances are removed")
        let titledAllowlist = Allowlist()
        let titledParser = XMLParser(data: trimmed.data)
        titledParser.delegate = titledAllowlist
        expect(titledParser.parse() && titledAllowlist.violation == nil, "an explicit title cannot introduce XML markup")
        rejected("an empty remaining route must not be shared") {
            _ = try LibraryRouteShareExport.prepare(original, options: .init(trimStartMeters: 400, trimEndMeters: 400))
        }
        rejected("two isolated remaining points cannot become a connecting route") {
            _ = try LibraryRouteShareExport.prepare(original, options: .init(trimStartMeters: 250, trimEndMeters: 250))
        }
        rejected("nonfinite trim must not silently become zero") {
            _ = try LibraryRouteShareExport.prepare(original, options: .init(trimStartMeters: .nan))
        }
        rejected("a negative trim must not expose extra source points") {
            _ = try LibraryRouteShareExport.prepare(original, options: .init(trimEndMeters: -1))
        }
        rejected("public title rejects embedded control data") {
            _ = try LibraryRouteShareExport.prepare(original, options: .init(publicTitle: "Kurs\u{0}privat"))
        }
        expect(try Data(contentsOf: sourceURL) == originalBytes, "all failed and successful copies leave original bytes unchanged")
        print("LibraryRouteShareSelfTest: \(assertions) production export/file assertions passed")
    }

    final class Allowlist: NSObject, XMLParserDelegate {
        var violation: String?
        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
            let allowed: [String: Set<String>] = [
                "gpx": ["version", "creator", "xmlns"], "trk": [], "name": [],
                "trkseg": [], "trkpt": ["lat", "lon"], "ele": []]
            guard let keys = allowed[elementName], Set(attributes.keys).isSubset(of: keys) else {
                violation = elementName; return
            }
            if elementName == "gpx", attributes["creator"] != "BikeXercise" { violation = "creator" }
        }
    }
}
