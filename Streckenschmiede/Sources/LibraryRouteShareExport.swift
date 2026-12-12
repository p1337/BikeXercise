import Foundation

struct LibraryRouteShareOptions: Hashable, Sendable {
    var publicTitle: String? = nil
    var trimStartMeters = 0.0
    var trimEndMeters = 0.0
}

/// A separate allowlisted copy. No source XML, URL, names, extensions, dates,
/// waypoints, or IDs are carried into the export model.
enum LibraryRouteShareExport {
    static let fileName = "BikeXercise-Strecke.gpx"

    enum Failure: LocalizedError {
        case invalidTrim, tooShort, invalidTitle
        var errorDescription: String? {
            switch self {
            case .invalidTrim: return "Start und Ende müssen gültige, nichtnegative Entfernungen sein."
            case .tooShort: return "Nach dem Kürzen bleibt zu wenig zusammenhängende Strecke zum Teilen."
            case .invalidTitle: return "Der öffentliche Titel darf höchstens 80 Zeichen und keine Steuerzeichen enthalten."
            }
        }
    }

    struct Prepared {
        /// Reparsed from exactly the bytes to be shared, including GPX rounding.
        let document: GPXDocument
        let data: Data
        let distanceMeters: Double
        var segments: [[GPXPoint]] { LibraryRouteGeometry.segments(in: document) }
    }

    static func prepare(_ original: GPXDocument, options: LibraryRouteShareOptions) throws -> Prepared {
        guard options.trimStartMeters.isFinite, options.trimEndMeters.isFinite,
              options.trimStartMeters >= 0, options.trimEndMeters >= 0 else { throw Failure.invalidTrim }
        let suppliedTitle = options.publicTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let suppliedTitle {
            guard suppliedTitle.count <= 80,
                  suppliedTitle.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                throw Failure.invalidTitle
            }
        }
        let title = suppliedTitle.flatMap { $0.isEmpty ? nil : $0 }
        let input = LibraryRouteGeometry.segments(in: original).filter { !$0.isEmpty }
        guard input.flatMap({ $0 }).allSatisfy({
            $0.latitude.isFinite && $0.longitude.isFinite &&
                (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }) else { throw GPXCodecError.invalidCoordinate }
        guard input.reduce(0, { $0 + $1.count }) <= GPXCodec.maximumPointCount else { throw GPXCodecError.tooManyPoints }
        let total = distance(input)
        let first = options.trimStartMeters
        let last = total - options.trimEndMeters
        guard total.isFinite, last - first >= 10 else { throw Failure.tooShort }
        var progress = 0.0
        var cleaned: [GPXTrackSegment] = []
        for segment in input {
            try Task.checkCancellation()
            var points: [GPXPoint] = []
            for index in segment.indices {
                if index > 0 { progress += meters(segment[index - 1], segment[index]) }
                // Keep actual source points. A trim can remove slightly more
                // than requested, never less, and never invent a new altitude.
                if (options.trimStartMeters == 0 || progress >= first) &&
                    (options.trimEndMeters == 0 || progress <= last) {
                    let source = segment[index]
                    points.append(GPXPoint(latitude: source.latitude, longitude: source.longitude,
                        elevationMeters: source.elevationMeters.flatMap { $0.isFinite ? $0 : nil }))
                }
            }
            if !points.isEmpty { cleaned.append(GPXTrackSegment(points: points)) }
        }
        guard distance(cleaned.map(\.points)) >= 10,
              cleaned.contains(where: { $0.points.count >= 2 }) else { throw Failure.tooShort }
        let model = GPXDocument(version: "1.1", creator: "BikeXercise", waypoints: [], routes: [],
            tracks: [GPXTrack(name: title, detail: nil, segments: cleaned)])
        let data = try GPXCodec.encode(model)
        let exported = try GPXCodec.parse(data: data)
        return Prepared(document: exported, data: data,
            distanceMeters: distance(LibraryRouteGeometry.segments(in: exported)))
    }

    static func distance(_ segments: [[GPXPoint]]) -> Double {
        segments.reduce(0) { result, points in
            guard points.count > 1 else { return result }
            return result + (1..<points.count).reduce(0) { $0 + meters(points[$1 - 1], points[$1]) }
        }
    }

    private static func meters(_ a: GPXPoint, _ b: GPXPoint) -> Double {
        LibraryRouteVariantMatcher.meters(
            LibraryRouteCoordinate(latitude: a.latitude, longitude: a.longitude),
            LibraryRouteCoordinate(latitude: b.latitude, longitude: b.longitude))
    }

    static func writeTemporaryCopy(_ prepared: Prepared, root: URL = FileManager.default.temporaryDirectory) throws -> URL {
        try Task.checkCancellation()
        let directory = root.appendingPathComponent("BikeXercise-RouteShare", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        do { try prepared.data.write(to: url, options: .atomic) }
        catch { try? FileManager.default.removeItem(at: directory); throw error }
        return url
    }
}
