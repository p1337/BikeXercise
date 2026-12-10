import Foundation
import CoreLocation

/// Shared decision rules for the graph, controls and route signals.
enum IndoorTurnDirection: Int, Hashable, CaseIterable {
    case left = -1, straight = 0, right = 1

    init(command: Double) {
        self = command < -1 ? .left : (command > 1 ? .right : .straight)
    }
    var command: Double { Double(rawValue) * 90 }

    static func classify(_ change: Double) -> Self? {
        guard change.isFinite, abs(change) < 150 else { return nil }
        if abs(change) <= 35 { return .straight }
        return change < 0 ? .left : .right
    }

    static func automatic(available: Set<Self>, hasDestination: Bool,
                          planned: Self?, randomRight: Bool) -> Self? {
        // A guided ride follows its plan. A free ride always prefers
        // a connected straight exit, never a random alternative.
        if !hasDestination, available.contains(.straight) { return .straight }
        guard let planned, available.contains(planned) else { return nil }
        return planned
    }

    static func blinkOpacity(at date: Date = Date()) -> Double {
        // One synchronized 1 Hz indicator, including both map views.
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
        return phase < 0.52 ? 1 : 0.13
    }
}

/// A published route is immutable without explicit rider input.
enum IndoorRouteCommitPolicy {
    static func permitsBranchReplacement(requested: IndoorTurnDirection?,
                                         explicitInput: Bool,
                                         candidate: IndoorTurnDirection) -> Bool {
        explicitInput && requested == candidate
    }

    /// A junction behind the rider must not be clamped to zero meters ahead.
    /// A small tolerance preserves exact-at-junction inputs and map offsets.
    static func junctionBehindRider(_ junction: CLLocationCoordinate2D,
                                    rider: CLLocationCoordinate2D,
                                    approachHeading: Double,
                                    distanceAhead: Double) -> Bool {
        guard approachHeading.isFinite, distanceAhead.isFinite, distanceAhead <= 5 else { return false }
        let meters = IndoorDeadEndRecovery.distance(rider, junction)
        guard meters > 1.5 else { return false }
        let angle = (bearing(rider, junction) - approachHeading) * .pi / 180
        return meters * cos(angle) < -1.5
    }

    /// A preview or armed command is not a confirmed maneuver. Only a
    /// completion marker established on the committed route enables green.
    static func isTurnConfirmed(hasRequest: Bool, completionDistance: Double?,
                                completionIndex: Int?) -> Bool {
        guard hasRequest else { return false }
        return completionDistance.map { $0.isFinite && $0 >= 0 } == true ||
            completionIndex.map { $0 >= 0 } == true
    }

    /// Interpolate the actual route, not the Apple basemap projection.
    private static func coordinate(on path: [CLLocationCoordinate2D],
                                   at distance: Double) -> CLLocationCoordinate2D? {
        guard distance.isFinite, distance >= 0, let first = path.first else { return nil }
        if distance == 0 { return first }
        var remaining = distance
        for (a, b) in zip(path, path.dropFirst()) {
            let length = IndoorDeadEndRecovery.distance(a, b)
            guard length.isFinite, length > 0.001 else { continue }
            if remaining <= length {
                let t = remaining / length
                let longitudeDelta = (b.longitude - a.longitude + 540)
                    .truncatingRemainder(dividingBy: 360) - 180
                return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                    longitude: (a.longitude + longitudeDelta * t + 540)
                        .truncatingRemainder(dividingBy: 360) - 180)
            }
            remaining -= length
        }
        return remaining <= 0.1 ? path.last : nil
    }

    /// An existing route can be retained only if it actually follows the
    /// selected OSM branch across several departure samples. A single
    /// near-junction point is insufficient for closely spaced exits.
    static func matchesDeparture(route: [CLLocationCoordinate2D],
                                 junctionAhead: Double,
                                 branch: [CLLocationCoordinate2D]) -> Bool {
        guard route.count > 1, branch.count > 1, junctionAhead.isFinite, junctionAhead >= 0,
              let a = coordinate(on: route, at: junctionAhead),
              let b = branch.first, IndoorDeadEndRecovery.distance(a, b) <= 3 else { return false }
        let length = zip(branch, branch.dropFirst()).reduce(0.0) {
            $0 + IndoorDeadEndRecovery.distance($1.0, $1.1)
        }
        guard length.isFinite, length >= 12 else { return false }
        func stations(_ path: [CLLocationCoordinate2D]) -> [Double] {
            var result = [0.0]
            for (p, q) in zip(path, path.dropFirst()) {
                result.append((result.last ?? 0) + IndoorDeadEndRecovery.distance(p, q))
            }
            return result
        }
        let routeStations = stations(route)
        let mandatory = stations(branch) + routeStations.map { $0 - junctionAhead }.filter { $0 >= 0 && $0 <= length }
        return VerifiedRoadContinuation.matchesFullDeparture(branchLength: length,
            availableRoute: (routeStations.last ?? 0) - junctionAhead, mandatoryStations: mandatory) { offset in
            guard let actual = coordinate(on: route, at: junctionAhead + offset),
                  let expected = coordinate(on: branch, at: offset) else { return nil }
            return IndoorDeadEndRecovery.distance(actual, expected)
        }
    }

    /// Maintain enough already-confirmed road for a routing request. At
    /// cycling speed the buffer stays modest; fast demo rides need more.
    static func guidedBufferMeters(speedKmh: Double) -> Double {
        let metersPerSecond = speedKmh.isFinite ? max(0, speedKmh) / 3.6 : 0
        return min(1800, max(260, metersPerSecond * 30 + 100))
    }

    private static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let radians = Double.pi / 180
        let lat1 = a.latitude * radians, lat2 = b.latitude * radians
        let lon = (b.longitude - a.longitude) * radians
        return atan2(sin(lon) * cos(lat2),
                     cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(lon)) / radians
    }

    /// Preserve real geometry while limiting the temporary road buffer.
    static func limitedPrefix(_ path: [CLLocationCoordinate2D], meters: Double) -> [CLLocationCoordinate2D] {
        guard let first = path.first, meters.isFinite, meters > 0 else { return [] }
        var result = [first]
        var remaining = meters
        for q in path.dropFirst() {
            guard let last = result.last else { break }
            let length = IndoorDeadEndRecovery.distance(last, q)
            guard length.isFinite, length > 0.001 else { continue }
            if length > remaining {
                if remaining > 0.001, let end = coordinate(on: [last, q], at: remaining) {
                    result.append(end)
                }
                break
            }
            result.append(q)
            remaining -= length
            if remaining <= 0.001 { break }
        }
        return result
    }

    static func departureMatches(_ path: [CLLocationCoordinate2D], heading: Double,
                                 tolerance: Double = 65) -> Bool {
        guard heading.isFinite, let first = path.first, path.count > 1 else { return false }
        let length = zip(path, path.dropFirst()).reduce(0.0) {
            $0 + IndoorDeadEndRecovery.distance($1.0, $1.1)
        }
        guard length > 0.25, let ahead = coordinate(on: path, at: min(5, length)) else { return false }
        let angle = abs((bearing(first, ahead) - heading + 540).truncatingRemainder(dividingBy: 360) - 180)
        return angle <= tolerance
    }

    /// The saved forward leg makes an immediate second reversal possible
    /// even before one meter has been ridden in the first direction.
    static func reversalPrefix(rider: CLLocationCoordinate2D, route: [CLLocationCoordinate2D],
                               index: Int, previousForward: [CLLocationCoordinate2D],
                               history: [CLLocationCoordinate2D], heading: Double,
                               meters: Double) -> [CLLocationCoordinate2D] {
        var path = [rider]
        func append(_ coordinates: [CLLocationCoordinate2D]) {
            for q in coordinates {
                guard let last = path.last else { break }
                if IndoorDeadEndRecovery.distance(last, q) > 0.15 { path.append(q) }
            }
        }
        if route.indices.contains(index) { append(Array(route.prefix(index + 1).reversed())) }
        if let anchor = path.last, let start = previousForward.first,
           IndoorDeadEndRecovery.distance(anchor, start) < 0.3 {
            append(previousForward)
        }
        if path.count < 2, let anchor = path.last,
           let nearest = history.indices.reversed().first(where: {
               IndoorDeadEndRecovery.distance(history[$0], anchor) <= 3
           }) {
            append(Array(history.prefix(nearest + 1).reversed()))
        }
        let limited = limitedPrefix(path, meters: meters)
        return departureMatches(limited, heading: heading) ? limited : [rider]
    }

    /// Validate the join, not every road ridden earlier in the session.
    static func validGoalContinuation(prefix: [CLLocationCoordinate2D],
                                      candidate: [CLLocationCoordinate2D],
                                      goal: CLLocationCoordinate2D,
                                      departureHeading: Double? = nil) -> Bool {
        guard let last = candidate.last, IndoorDeadEndRecovery.distance(last, goal) <= 35 else { return false }
        return validForwardConnection(prefix: prefix, candidate: candidate, departureHeading: departureHeading)
    }

    static func validForwardConnection(prefix: [CLLocationCoordinate2D],
                                       candidate: [CLLocationCoordinate2D],
                                       departureHeading: Double? = nil) -> Bool {
        guard candidate.count > 1, let endpoint = prefix.last, let first = candidate.first,
              candidate.allSatisfy({ CLLocationCoordinate2DIsValid($0) }),
              IndoorDeadEndRecovery.distance(first, endpoint) <= 25 else { return false }
        if prefix.count == 1 {
            guard let departureHeading else { return false }
            return departureMatches(candidate, heading: departureHeading, tolerance: 75)
        }
        let incoming = Array(prefix.suffix(300).reversed())
        let incomingLength = zip(incoming, incoming.dropFirst()).reduce(0.0) {
            $0 + IndoorDeadEndRecovery.distance($1.0, $1.1)
        }
        let outgoingLength = zip(candidate, candidate.dropFirst()).reduce(0.0) {
            $0 + IndoorDeadEndRecovery.distance($1.0, $1.1)
        }
        guard incomingLength > 0.3, outgoingLength > 0.3 else { return false }
        let sample = min(8, incomingLength, outgoingLength)
        if let before = coordinate(on: incoming, at: sample),
           let after = coordinate(on: candidate, at: sample) {
            let from = bearing(before, endpoint), to = bearing(first, after)
            let delta = abs((to - from + 540).truncatingRemainder(dividingBy: 360) - 180)
            // A near-180-degree departure is an unwanted immediate reversal.
            if delta > 155 { return false }
        }
        // Confirm that the initial meters do not simply trace back the same
        // road. Do not compare the rest of the route to historical points.
        let checks = [10.0, 20, 30].filter { $0 <= min(incomingLength, outgoingLength) }
        if checks.count >= 2 && checks.allSatisfy({ offset in
            guard let before = coordinate(on: incoming, at: offset),
                  let after = coordinate(on: candidate, at: offset) else { return false }
            return IndoorDeadEndRecovery.distance(before, after) < 6
        }) { return false }
        return true
    }

    /// Reject short out-and-back spikes in automatically supplied geometry.
    /// Long intentional loops and explicit rider reversals are not rewritten.
    static func containsShortRetrace(_ path: [CLLocationCoordinate2D]) -> Bool {
        guard path.count >= 3 else { return false }
        for i in 1..<(path.count - 1) {
            let a = path[i - 1], b = path[i], c = path[i + 1]
            let ab = IndoorDeadEndRecovery.distance(a, b)
            let bc = IndoorDeadEndRecovery.distance(b, c)
            guard min(ab, bc) >= 0.5 else { continue }
            let angle = abs((bearing(b, c) - bearing(a, b) + 540)
                .truncatingRemainder(dividingBy: 360) - 180)
            if angle >= 170 && IndoorDeadEndRecovery.distance(a, c) <= 3 { return true }
            if angle >= 175 && min(ab, bc) >= 3 && min(ab, bc) <= 100 { return true }
        }
        return false
    }

    static func sameRoute(_ lhs: [CLLocationCoordinate2D], _ rhs: [CLLocationCoordinate2D]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy {
            $0.0.latitude == $0.1.latitude && $0.0.longitude == $0.1.longitude
        }
    }

    static func appendContinuation(current: [CLLocationCoordinate2D],
                                   requestedPrefix: [CLLocationCoordinate2D],
                                   start: CLLocationCoordinate2D,
                                   continuation: [CLLocationCoordinate2D],
                                   maximumJoinGap: Double) -> [CLLocationCoordinate2D]? {
        // Stale responses cannot modify even a route with the same endpoint.
        guard sameRoute(current, requestedPrefix), CLLocationCoordinate2DIsValid(start),
              continuation.count > 1, continuation.allSatisfy({ CLLocationCoordinate2DIsValid($0) }),
              let first = continuation.first,
              IndoorDeadEndRecovery.distance(first, start) <= maximumJoinGap,
              current.last.map({ IndoorDeadEndRecovery.distance($0, start) <= 1 }) ?? true
        else { return nil }
        var joined = current.isEmpty ? [start] : current
        let prefixCount = joined.count
        for coordinate in continuation {
            if let last = joined.last, IndoorDeadEndRecovery.distance(last, coordinate) < 0.3 { continue }
            joined.append(coordinate)
        }
        guard joined.count > prefixCount else { return nil }
        let seam = Array(joined.dropFirst(max(0, prefixCount - 2)))
        guard !containsShortRetrace(seam) else { return nil }
        return joined
    }
}

/// Keep public Overpass requests bounded, serial, and identifiable. Use a
/// provider explicitly available to third-party apps first. The regional
/// fallback is only used within a conservative European coverage rectangle.
enum OSMRequestPolicy {
    struct Attempt {
        let endpoint: String
        let radius: Double
        var host: String { URL(string: endpoint)?.host ?? "OSM" }
    }
    static func attempts(center: CLLocationCoordinate2D, radius: Double) -> [Attempt] {
        let full = min(1850, max(600, radius.rounded(.up)))
        let small = min(full, 450)
        var list = [Attempt(endpoint: "https://overpass.private.coffee/api/interpreter", radius: full)]
        if (35...71).contains(center.latitude) && (-10...35).contains(center.longitude) {
            list.append(Attempt(endpoint: "https://ovp.dresel.systems/api/interpreter", radius: small))
        }
        list.append(Attempt(endpoint: "https://overpass-api.de/api/interpreter", radius: small))
        return list
    }

    static func request(center: CLLocationCoordinate2D, attempt: Attempt) throws -> URLRequest {
        guard CLLocationCoordinate2DIsValid(center), let endpoint = URL(string: attempt.endpoint) else {
            throw URLError(.badURL)
        }
        // POSIX decimal formatting is independent of German/Polish locale.
        func decimal(_ x: Double) -> String {
            String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), x)
        }
        let query = "[out:json][timeout:20][maxsize:33554432];way(around:\(Int(attempt.radius)),\(decimal(center.latitude)),\(decimal(center.longitude)))[\"highway\"];out body geom qt;"
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "data", value: query)]
        guard let encoded = form.percentEncodedQuery else { throw URLError(.badURL) }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = Data(encoded.replacingOccurrences(of: "+", with: "%2B").utf8)
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("BikeXercise-iOS/2 (https://github.com/p1337/meshtastic-backend)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.allowsCellularAccess = true
        return request
    }

    static func cooldown(status: Int?, retryAfter: String?) -> Double {
        if status == 429 || status == 406 {
            return min(900, max(30, Double(retryAfter ?? "") ?? 60))
        }
        if status == 503 || status == 504 { return 45 }
        return 15
    }

    static func startupRadius(hasCoverage: Bool, speedKmh: Double) -> Double {
        guard hasCoverage else { return 300 }
        return min(850, max(450, 450 + max(0, speedKmh.isFinite ? speedKmh : 0) / 3.6 * 15))
    }

    static func minimapWidth(screenWidth: Double) -> Double {
        max(0, screenWidth * 0.5)
    }
}

/// One shared cooldown per host prevents a fast virtual ride, a manual retry
/// and an outdoor prefetch from immediately resending a rejected request.
private actor OSMServerCooldown {
    static let shared = OSMServerCooldown()
    private var nextAllowed: [String: Date] = [:]
    func available(_ host: String) -> Bool {
        (nextAllowed[host] ?? .distantPast) <= Date()
    }
    func deferHost(_ host: String, seconds: Double) {
        nextAllowed[host] = max(nextAllowed[host] ?? .distantPast, Date().addingTimeInterval(seconds))
    }
    func succeeded(_ host: String) { nextAllowed.removeValue(forKey: host) }
}

struct OSMDownloadFailure: LocalizedError {
    let details: [String]
    var errorDescription: String? { details.isEmpty ? "Keine OSM-Quelle verfügbar." : details.joined(separator: "\n") }
    static func reason(_ error: Error) -> String {
        if let failure = error as? OSMDownloadFailure { return failure.localizedDescription }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet: return "Keine Internetverbindung"
            case .timedOut: return "Zeitlimit erreicht"
            case .cannotFindHost, .dnsLookupFailed: return "DNS-Auflösung fehlgeschlagen"
            case .cannotConnectToHost, .networkConnectionLost: return "Verbindung unterbrochen"
            case .dataLengthExceedsMaximum: return "Antwort zu groß"
            default: return "Netzwerkfehler \(e.code.rawValue)"
            }
        }
        if error is DecodingError { return "Ungültiges OSM-Datenformat" }
        return "Datenabruf fehlgeschlagen"
    }
}

/// A small, bicycle-filtered OSM graph around the simulated rider.
/// Shared OSM node IDs distinguish actual junctions from bridges crossing in 2D.
struct IndoorRoadNetwork {
    struct Branch {
        let junction: CLLocationCoordinate2D
        let distanceAhead: Double
        let coordinates: [CLLocationCoordinate2D]
        let direction: IndoorTurnDirection
        var entryNodeID: Int64? = nil
        var roundabout: RoundaboutBranch? = nil
    }
    struct Junction {
        let id: Int64
        let coordinate: CLLocationCoordinate2D
        let distanceAhead: Double
        let approachHeading: Double
        let planned: IndoorTurnDirection?
        let branches: [IndoorTurnDirection: Branch]
        var alternatives: [Branch] = []
        var isRoundabout: Bool = false
        var verifiedStraightEntry: Int64? = nil
        var verifiedStraightWay: Int64? = nil
        var allBranches: [Branch] { alternatives.isEmpty ? Array(branches.values) : alternatives }
        var verifiedStraight: Branch? {
            guard let verifiedStraightEntry, !isRoundabout else { return nil }
            return allBranches.first { $0.entryNodeID == verifiedStraightEntry && $0.direction == .straight }
        }
        var isT: Bool {
            !isRoundabout && branches[.straight] == nil && branches[.left] != nil && branches[.right] != nil
        }
    }
    private struct Edge {
        let to: Int64
        let way: Int64
        let roundabout: Bool
    }

    /// Entire directed maneuver, not just the first (shared) ring edge.
    /// The UI must retain the exit identity until crossing completionMeters.
    struct RoundaboutBranch {
        let entryNodeID: Int64
        let exitRingNodeID: Int64
        let exitNodeID: Int64
        let nodeIDs: [Int64]
        let direction: IndoorTurnDirection
        let relativeBearing: Double
        let coordinates: [CLLocationCoordinate2D]
        let ringMeters: Double
        let completionMeters: Double
    }
    private struct Geometry: Decodable {
        let lat: Double
        let lon: Double
    }
    private struct Way: Decodable {
        let id: Int64
        let nodes: [Int64]?
        let geometry: [Geometry?]?
        let tags: [String: String]?
    }
    private struct Response: Decodable {
        let elements: [Way]
        let remark: String?
    }

    let center: CLLocationCoordinate2D
    let coverageRadius: Double
    let roads: [[CLLocationCoordinate2D]]
    /// Complete mapped highway geometry (including pedestrian-only paths).
    /// Bicycle permissions are enforced independently by outgoing edges.
    private let mapRoads: [[CLLocationCoordinate2D]]
    private let nodes: [Int64: CLLocationCoordinate2D]
    private let outgoing: [Int64: [Edge]]
    private let neighbors: [Int64: Set<Int64>]
    private let exitMemo = ExitMemo()

    private struct ExitKey: Hashable {
        let junction: Int64
        let entry: Int64
    }

    /// The graph is immutable for a download. Memoizing this bounded search
    /// keeps the 30 Hz renderer independent of repeated dead-end checks.
    private final class ExitMemo {
        private let lock = NSLock()
        private var values: [ExitKey: Bool] = [:]
        func value(_ key: ExitKey) -> Bool? {
            lock.lock(); defer { lock.unlock() }
            return values[key]
        }
        func store(_ value: Bool, for key: ExitKey) {
            lock.lock(); defer { lock.unlock() }
            if values.count >= 16000 { values.removeAll(keepingCapacity: true) }
            values[key] = value
        }
    }

    var roadCount: Int { mapRoads.count }

    /// A base-map subset for the minimap, NOT a restriction to the active
    /// route. Preserve connected geometry and retain long edges that cross
    /// the display extent even if both endpoints lie outside it.
    func displayRoads(around position: CLLocationCoordinate2D,
                      radius: Double = 650) -> [[CLLocationCoordinate2D]] {
        let r = max(100, min(900, radius))
        var result: [[CLLocationCoordinate2D]] = []
        for line in mapRoads where line.count > 1 {
            var visible: [CLLocationCoordinate2D] = []
            for (a,b) in zip(line, line.dropFirst()) {
                let x = local(a, relativeTo: position)
                let y = local(b, relativeTo: position)
                let intersects = min(x.0,y.0) <= r && max(x.0,y.0) >= -r &&
                    min(x.1,y.1) <= r && max(x.1,y.1) >= -r
                if intersects {
                    if visible.isEmpty { visible.append(a) }
                    visible.append(b)
                } else if !visible.isEmpty {
                    if visible.count > 1 { result.append(visible) }
                    visible.removeAll(keepingCapacity: true)
                }
            }
            if visible.count > 1 { result.append(visible) }
        }
        return result
    }

    /// First use the shared persistent OSM database. The requested radius
    /// represents the required coverage, not the size of the network query.
    static func fetch(around center: CLLocationCoordinate2D, radius: Double = 1000) async throws -> Self {
        guard CLLocationCoordinate2DIsValid(center), radius.isFinite else { throw URLError(.badURL) }
        return try await IndoorRoadGraphCache.shared.load(center: center, radius: min(1500, max(300, radius)))
    }

    /// Read nearby already-cached coverage without starting a download.
    static func cached(around center: CLLocationCoordinate2D, radius: Double = 100) async -> Self? {
        await IndoorRoadGraphCache.shared.available(center: center, radius: radius)
    }

    /// Cache every highway way (including paths and tracks that are NOT
    /// legal bicycle roads). Download a margin for the next part of the ride.
    fileprivate static func download(center: CLLocationCoordinate2D, radius: Double) async throws -> (graph: Self, data: Data) {
        var failures: [String] = []
        for attempt in OSMRequestPolicy.attempts(center: center, radius: radius) {
            try Task.checkCancellation()
            guard await OSMServerCooldown.shared.available(attempt.host) else {
                failures.append(attempt.host + ": Wartezeit nach vorherigem Fehler")
                continue
            }
            do {
                let request = try OSMRequestPolicy.request(center: center, attempt: attempt)
                let (data, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else {
                    throw URLError(.badServerResponse)
                }
                guard (200...299).contains(http.statusCode) else {
                    let seconds = OSMRequestPolicy.cooldown(status: http.statusCode,
                        retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
                    await OSMServerCooldown.shared.deferHost(attempt.host, seconds: seconds)
                    failures.append(attempt.host + ": HTTP \(http.statusCode)")
                    continue
                }
                guard data.count <= OSMRegionDiskStore.maximumRegionBytes else {
                    throw URLError(.dataLengthExceedsMaximum)
                }
                let graph = try decode(data, center: center, radius: attempt.radius)
                // Never mistake an empty regional extract or unusable
                // response for confirmed road coverage in the training map.
                guard graph.roadCount > 0 else {
                    await OSMServerCooldown.shared.deferHost(attempt.host, seconds: 45)
                    failures.append(attempt.host + ": Keine Wege in der Antwort")
                    continue
                }
                await OSMServerCooldown.shared.succeeded(attempt.host)
                return (graph, data)
            } catch {
                try Task.checkCancellation()
                await OSMServerCooldown.shared.deferHost(attempt.host, seconds: 30)
                failures.append(attempt.host + ": " + OSMDownloadFailure.reason(error))
                if (error as? URLError)?.code == .notConnectedToInternet { break }
            }
        }
        throw OSMDownloadFailure(details: failures)
    }

    // OSM access hierarchy: bicycle overrides vehicle, which overrides access.
    // Keep conservative defaults for pedestrian-only highway types.
    static func bicycleAccessAllowed(_ tags: [String: String], highway: String) -> Bool {
        let allowed: Set<String> = ["yes", "designated", "permissive", "official"]
        let restricted: Set<String> = ["no", "private", "customers", "delivery", "agricultural", "forestry"]
        let bicycle = tags["bicycle"] ?? ""
        let explicitBike = allowed.contains(bicycle)
        if restricted.contains(bicycle) || ["dismount", "use_sidepath"].contains(bicycle) { return false }
        let vehicle = tags["vehicle"] ?? ""
        if !explicitBike && (restricted.contains(vehicle) ||
            (!allowed.contains(vehicle) && restricted.contains(tags["access"] ?? ""))) { return false }
        if ["footway", "pedestrian", "bridleway"].contains(highway) && !explicitBike { return false }
        return true
    }

    static func decode(_ data: Data, center: CLLocationCoordinate2D, radius: Double = 1200) throws -> Self {
        let response = try JSONDecoder().decode(Response.self, from: data)
        if let remark = response.remark, !remark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lower = remark.lowercased()
            let reason = lower.contains("timed out") || lower.contains("timeout") ? "Overpass-Abfragezeit überschritten" :
                lower.contains("memory") ? "Overpass-Speicherlimit erreicht" : "Overpass meldet unvollständige Daten"
            throw OSMDownloadFailure(details: [reason])
        }
        var nodes: [Int64: CLLocationCoordinate2D] = [:]
        var outgoing: [Int64: [Edge]] = [:]
        var neighbors: [Int64: Set<Int64>] = [:]
        var roads: [[CLLocationCoordinate2D]] = []
        var mapRoads: [[CLLocationCoordinate2D]] = []
        let excluded: Set<String> = ["motorway", "motorway_link", "trunk", "trunk_link", "steps", "construction", "proposed", "planned", "abandoned", "raceway", "platform", "corridor", "elevator", "bus_guideway"]
        for way in response.elements {
            guard let tags = way.tags, let highway = tags["highway"],
                  let ids = way.nodes, let geometry = way.geometry,
                  ids.count == geometry.count, ids.count > 1 else { continue }
            // Overpass can return null entries for incomplete way geometry.
            // One incomplete way must not invalidate the entire JSON response.
            // Skip that way instead of joining disconnected coordinates.
            let line = geometry.compactMap { g in
                g.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            }
            guard line.count == ids.count, line.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { continue }
            // Keep the entire raw response on disk. Display real pedestrian
            // and farm paths even when they are not legal bicycle exits.
            if !["construction", "proposed", "planned", "abandoned"].contains(highway),
               tags["area"] != "yes" {
                mapRoads.append(line)
            }
            guard !excluded.contains(highway), tags["area"] != "yes",
                  tags["motorroad"] != "yes" else { continue }
            guard Self.bicycleAccessAllowed(tags, highway: highway) else { continue }
            if tags["service"] == "driveway" || tags["service"] == "parking_aisle" { continue }
            roads.append(line)
            let oneWay = tags["oneway:bicycle"] ?? tags["oneway"] ?? (tags["junction"] == "roundabout" ? "yes" : "no")
            let forward = oneWay != "-1"
            let reverse = !["yes", "1", "true"].contains(oneWay)
            for i in ids.indices { nodes[ids[i]] = line[i] }
            for i in 1..<ids.count {
                let a = ids[i - 1], b = ids[i]
                guard a != b else { continue }
                neighbors[a, default: []].insert(b)
                neighbors[b, default: []].insert(a)
                let isRoundabout = tags["junction"] == "roundabout"
                if forward { outgoing[a, default: []].append(Edge(to: b, way: way.id, roundabout: isRoundabout)) }
                if reverse { outgoing[b, default: []].append(Edge(to: a, way: way.id, roundabout: isRoundabout)) }
            }
        }
        return Self(center: center, coverageRadius: radius, roads: roads, mapRoads: mapRoads, nodes: nodes, outgoing: outgoing, neighbors: neighbors)
    }

    /// Resolve a ring only when the incoming directed road and a complete
    /// directed cycle are known. Work on a small connected component, never
    /// join separate ring fragments by coordinate proximity. No UI mutation.
    func roundaboutBranches(entry: Int64, incoming: Int64,
                            approachHeading: Double) -> [RoundaboutBranch] {
        guard approachHeading.isFinite, let origin = nodes[entry],
              (outgoing[incoming] ?? []).contains(where: { $0.to == entry && !$0.roundabout }),
              !(outgoing[entry] ?? []).filter({ $0.roundabout }).isEmpty else { return [] }
        var component: Set<Int64> = [entry]
        var queue = [entry]
        var cursor = 0
        while cursor < queue.count {
            let node = queue[cursor]
            cursor += 1
            for edge in outgoing[node] ?? [] where edge.roundabout {
                if component.insert(edge.to).inserted {
                    guard component.count <= 128 else { return [] }
                    queue.append(edge.to)
                }
            }
        }
        guard component.count >= 3, !component.contains(incoming) else { return [] }
        func projected(_ id: Int64) -> (Double, Double)? {
            guard let p = nodes[id], CLLocationCoordinate2DIsValid(p) else { return nil }
            let lon = (p.longitude - origin.longitude + 540)
                .truncatingRemainder(dividingBy: 360) - 180
            let x = lon * 111_320 * cos(origin.latitude * .pi / 180)
            let y = (p.latitude - origin.latitude) * 111_320
            guard x.isFinite, y.isFinite else { return nil }
            return (x, y)
        }
        func ringNext(_ node: Int64, excluding previous: Int64? = nil) -> [Int64] {
            Array(Set((outgoing[node] ?? []).filter {
                $0.roundabout && $0.to != previous && $0.to != node
            }.map(\.to))).sorted()
        }
        var result: [RoundaboutBranch] = []
        for first in ringNext(entry) {
            var path = [entry, first]
            var seen: Set<Int64> = [entry, first]
            var closed = false
            while path.count <= 128 {
                let current = path[path.count - 1]
                let next = ringNext(current, excluding: path[path.count - 2])
                guard next.count == 1, let successor = next.first else { break }
                if successor == entry { closed = path.count >= 3; break }
                guard seen.insert(successor).inserted else { break }
                path.append(successor)
            }
            guard closed, seen == component else { continue }
            let vertices = path.compactMap(projected)
            guard vertices.count == path.count else { continue }
            var area2 = 0.0, sumX = 0.0, sumY = 0.0
            for i in vertices.indices {
                let a = vertices[i], b = vertices[(i + 1) % vertices.count]
                let cross = a.0 * b.1 - b.0 * a.1
                area2 += cross
                sumX += (a.0 + b.0) * cross
                sumY += (a.1 + b.1) * cross
            }
            guard area2.isFinite, abs(area2) > 0.1 else { continue }
            let centerX = sumX / (3 * area2), centerY = sumY / (3 * area2)
            guard centerX.isFinite, centerY.isFinite else { continue }
            var ringMeters = 0.0
            for i in 1..<path.count {
                guard let a = nodes[path[i - 1]], let b = nodes[path[i]] else { break }
                let length = IndoorDeadEndRecovery.distance(a, b)
                guard length.isFinite, length > 0.2 else { break }
                ringMeters += length
                let ringNode = path[i]
                let exits = Set((outgoing[ringNode] ?? []).filter {
                    !$0.roundabout && !component.contains($0.to) && $0.to != incoming
                }.map(\.to))
                for exit in exits.sorted() {
                    guard let end = nodes[exit], let q = projected(exit) else { continue }
                    let outside = IndoorDeadEndRecovery.distance(b, end)
                    let radial = hypot(q.0 - centerX, q.1 - centerY)
                    guard outside.isFinite, outside > 0.3, radial.isFinite, radial > 0.3 else { continue }
                    let angle = atan2(q.0 - centerX, q.1 - centerY) * 180 / .pi
                    let change = (angle - approachHeading + 180).truncatingRemainder(dividingBy: 360)
                    let relative = (change < 0 ? change + 360 : change) - 180
                    guard let direction = IndoorTurnDirection.classify(relative) else { continue }
                    let ids = Array(path.prefix(i + 1)) + [exit]
                    let coordinates = ids.compactMap { nodes[$0] }
                    guard coordinates.count == ids.count else { continue }
                    let branch = RoundaboutBranch(entryNodeID: entry, exitRingNodeID: ringNode,
                        exitNodeID: exit, nodeIDs: ids, direction: direction,
                        relativeBearing: relative, coordinates: coordinates,
                        ringMeters: ringMeters, completionMeters: ringMeters + min(12, outside))
                    if let existing = result.firstIndex(where: {
                        $0.exitRingNodeID == ringNode && $0.exitNodeID == exit
                    }) {
                        if branch.ringMeters < result[existing].ringMeters { result[existing] = branch }
                    } else { result.append(branch) }
                }
            }
        }
        return result.sorted {
            if $0.ringMeters != $1.ringMeters { return $0.ringMeters < $1.ringMeters }
            if $0.exitRingNodeID != $1.exitRingNodeID { return $0.exitRingNodeID < $1.exitRingNodeID }
            return $0.exitNodeID < $1.exitNodeID
        }
    }

    static func selectRoundaboutBranch(_ direction: IndoorTurnDirection,
                                       from candidates: [RoundaboutBranch]) -> RoundaboutBranch? {
        candidates.filter { $0.direction == direction }.min { a, b in
            if direction == .right && a.ringMeters != b.ringMeters { return a.ringMeters < b.ringMeters }
            let da = abs(a.relativeBearing - direction.command)
            let db = abs(b.relativeBearing - direction.command)
            if da != db { return da < db }
            if a.ringMeters != b.ringMeters { return a.ringMeters < b.ringMeters }
            if a.exitRingNodeID != b.exitRingNodeID { return a.exitRingNodeID < b.exitRingNodeID }
            return a.exitNodeID < b.exitNodeID
        }
    }

    private func local(_ p: CLLocationCoordinate2D, relativeTo origin: CLLocationCoordinate2D) -> (Double, Double) {
        ((p.longitude - origin.longitude) * 111_320 * cos(origin.latitude * .pi / 180),
         (p.latitude - origin.latitude) * 111_320)
    }
    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let q = local(b, relativeTo: a)
        return hypot(q.0, q.1)
    }
    private func distanceToSegment(_ p: CLLocationCoordinate2D,
                                   _ a: CLLocationCoordinate2D,
                                   _ b: CLLocationCoordinate2D) -> Double {
        let q = local(p, relativeTo: a)
        let v = local(b, relativeTo: a)
        let sq = v.0 * v.0 + v.1 * v.1
        guard sq > 0.01 else { return hypot(q.0, q.1) }
        let t = min(1, max(0, (q.0 * v.0 + q.1 * v.1) / sq))
        return hypot(q.0 - t * v.0, q.1 - t * v.1)
    }

    private func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let q = local(b, relativeTo: a)
        return atan2(q.0, q.1) * 180 / .pi
    }
    private func delta(_ a: Double, _ b: Double) -> Double {
        (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    /// A cul-de-sac has no usable exit beyond its entrance. Follow bicycle
    /// edges without revisiting the entrance. Incomplete graph coverage is
    /// treated conservatively; the ride controller has a return fallback.
    private func leadsBeyondEntrance(from junction: Int64, first: Edge) -> Bool {
        let key = ExitKey(junction: junction, entry: first.to)
        if let result = exitMemo.value(key) { return result }
        let result = searchBeyondEntrance(from: junction, first: first)
        exitMemo.store(result, for: key)
        return result
    }

    private func searchBeyondEntrance(from junction: Int64, first: Edge) -> Bool {
        let otherExits = (neighbors[junction] ?? []).subtracting([first.to])
        let boundary = max(100, coverageRadius - 120)
        var visited: Set<Int64> = [junction, first.to]
        var queue = [first.to]
        var cursor = 0
        while cursor < queue.count {
            let node = queue[cursor]
            cursor += 1
            if otherExits.contains(node),
               (outgoing[node] ?? []).contains(where: { $0.to == junction }) { return true }
            guard let coordinate = nodes[node] else { continue }
            if distance(center, coordinate) >= boundary || visited.count >= 650 { return true }
            for edge in outgoing[node] ?? [] where !visited.contains(edge.to) {
                visited.insert(edge.to)
                queue.append(edge.to)
            }
        }
        return false
    }

    /// A terminal node inside coverage, not an arbitrary route-buffer end.
    func isDeadEnd(at coordinate: CLLocationCoordinate2D, heading: Double) -> Bool {
        guard distance(center, coordinate) < max(100, coverageRadius - 120),
              let nearest = nodes.min(by: { distance($0.value, coordinate) < distance($1.value, coordinate) }),
              distance(nearest.value, coordinate) <= 8 else { return false }
        return !(outgoing[nearest.key] ?? []).contains { edge in
            guard let p = nodes[edge.to], distance(nearest.value, p) > 0.3 else { return false }
            return abs(delta(heading, bearing(nearest.value, p))) < 145
        }
    }

    /// Only a graph-confirmed terminal, well inside the downloaded area,
    /// may trigger an automatic reversal. Require a reversible incoming
    /// edge and no other legal outgoing edge (even a very sharp turn).
    func confirmedDeadEndReturn(at endpoint: CLLocationCoordinate2D,
                                incomingHeading: Double) -> [CLLocationCoordinate2D]? {
        guard incomingHeading.isFinite,
              distance(center, endpoint) < max(100, coverageRadius - 120),
              let terminal = nodes.min(by: { distance($0.value, endpoint) < distance($1.value, endpoint) }),
              distance(terminal.value, endpoint) <= 2 else { return nil }
        let edges = (outgoing[terminal.key] ?? []).filter {
            guard let p = nodes[$0.to] else { return false }
            return distance(terminal.value, p) > 0.3
        }
        guard Set(edges.map(\.to)).count == 1, let edge = edges.first,
              let neighbor = nodes[edge.to],
              (outgoing[edge.to] ?? []).contains(where: { $0.to == terminal.key }),
              abs(delta(incomingHeading + 180, bearing(terminal.value, neighbor))) <= 55 else { return nil }
        // Physical graph degree also excludes a one-way junction masquerading
        // as a cul-de-sac because its other edges are incoming-only.
        guard (neighbors[terminal.key]?.count ?? 0) == 1 else { return nil }
        return distance(endpoint, terminal.value) > 0.15 ?
            [endpoint, terminal.value, neighbor] : [endpoint, neighbor]
    }

    /// Follow actual connected roads; recovery is handled by the ride.
    private func walk(from junction: Int64, first: Edge, length: Double,
                      verifiedOnly: Bool = false) -> [CLLocationCoordinate2D] {
        guard let a = nodes[junction], let b = nodes[first.to] else { return [] }
        var path = [a, b]
        var visited: Set<Int64> = [junction, first.to]
        var current = first.to
        var activeWay = first.way
        var incomingNode = junction
        var heading = bearing(a, b)
        var traveled = distance(a, b)
        while traveled < length && path.count < 1500 {
            guard let last = path.last else { break }
            let options = (outgoing[current] ?? []).compactMap { edge -> (Edge, CLLocationCoordinate2D, Double)? in
                guard !visited.contains(edge.to), let p = nodes[edge.to],
                      distance(last, p) > 0.2 else { return nil }
                let turn = abs(delta(heading, bearing(last, p)))
                guard turn < 145 else { return nil }
                // A way ID must never make a side turn win over straight.
                let straightPenalty = turn <= 35 ? 0.0 : 200.0
                return (edge, p, straightPenalty + turn + (edge.way == activeWay ? 0 : 7))
            }
            let ordered = options.sorted {
                abs($0.2 - $1.2) < 0.01 ? $0.0.to < $1.0.to : $0.2 < $1.2
            }
            let viable = ordered.count > 1 ? ordered.filter {
                leadsBeyondEntrance(from: current, first: $0.0)
            } : ordered
            // A legal straight road is the default even if it ends later.
            // At a T prefer a connected through-road, not a random dead end.
            let straight = ordered.first {
                abs(delta(heading, bearing(last, $0.1))) <= 35
            }
            let next: (Edge, CLLocationCoordinate2D, Double)?
            if verifiedOnly {
                let proof = (outgoing[current] ?? []).compactMap { edge -> VerifiedRoadContinuation.Candidate? in
                    guard !visited.contains(edge.to), let p = nodes[edge.to], distance(last, p) > 0.2 else { return nil }
                    return .init(node: edge.to, way: edge.way, angle: delta(heading, bearing(last, p)), roundabout: edge.roundabout)
                }
                if proof.contains(where: { $0.roundabout }) {
                    next = nil // The live directed ring maneuver owns the exit.
                } else if Set(proof.map { $0.node }).count == 1 {
                    next = ordered.first // Sole legal natural curve, never a reversal.
                } else {
                    let preferred = VerifiedRoadContinuation.preferredStraight(
                        incoming: .init(node: incomingNode, way: activeWay), candidates: proof)
                    let matching = ordered.filter { $0.0.to == preferred }
                    let same = matching.filter { $0.0.way == activeWay }
                    if !same.isEmpty { next = same.first }
                    else { next = Set(matching.map { $0.0.way }).count == 1 ? matching.first : nil }
                }
            } else {
                next = straight ?? viable.first ?? ordered.first
            }
            guard let next else { break }
            let segment = distance(last, next.1)
            heading = bearing(last, next.1)
            traveled += segment
            incomingNode = current
            current = next.0.to
            activeWay = next.0.way
            visited.insert(current)
            path.append(next.1)
        }
        return path
    }

    /// The approach is measured *before* the intersection, for ALL directions.
    /// In particular the outgoing right-hand GPX segment cannot define "left".
    func junctions(on route: [CLLocationCoordinate2D], approachHeading: Double,
                   maximumAhead: Double = 260, branchLength: Double = 200) -> [Junction] {
        guard let rider = route.first else { return [] }
        var distances = [0.0]
        for (a, b) in zip(route, route.dropFirst()) { distances.append((distances.last ?? 0) + distance(a, b)) }
        func point(at requested: Double) -> CLLocationCoordinate2D {
            let d = min(distances.last ?? 0, max(0, requested))
            guard let end = distances.firstIndex(where: { $0 >= d }), end > 0 else { return rider }
            let span = distances[end] - distances[end - 1]
            let t = span > 0 ? (d - distances[end - 1]) / span : 0
            let a = route[end - 1], b = route[end]
            return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                          longitude: a.longitude + (b.longitude - a.longitude) * t)
        }

        // First project each connected intersection onto the active approach.
        // Match to the nearest segment, including a junction exactly at a
        // vertex or at the end of the currently loaded route.
        var positions: [Int64: (ahead: Double, error: Double)] = [:]
        let nearby = nodes.filter { id, p in
            let ringNode = (outgoing[id] ?? []).contains { $0.roundabout } ||
                (neighbors[id] ?? []).contains { neighbor in
                    (outgoing[neighbor] ?? []).contains { $0.to == id && $0.roundabout }
                }
            return ((neighbors[id]?.count ?? 0) >= 3 || ringNode) &&
                distance(rider, p) <= maximumAhead + 15
        }
        for (id, junction) in nearby {
            let startError = distance(rider, junction)
            if startError <= 2 { positions[id] = (0, startError) }
            for i in 1..<route.count {
                let along = distances[i - 1]
                if along > maximumAhead { break }
                let a = route[i - 1], b = route[i]
                let v = local(b, relativeTo: a)
                let length = hypot(v.0, v.1)
                guard length >= 0.25 else { continue }
                let q = local(junction, relativeTo: a)
                let t = min(1, max(0, (q.0 * v.0 + q.1 * v.1) / (length * length)))
                let error = hypot(q.0 - t * v.0, q.1 - t * v.1)
                let ahead = along + t * length
                // Providers and GPX tracks need not use the exact OSM
                // centerline. A relaxed projection requires topological and
                // directional corroboration below; proximity alone is not enough.
                guard error <= 18, ahead <= maximumAhead else { continue }
                if let old = positions[id], old.error < error - 0.05 ||
                    (abs(old.error - error) <= 0.05 && old.ahead <= ahead) { continue }
                positions[id] = (ahead, error)
            }
        }

        var result: [Junction] = []
        for (id, position) in positions.sorted(by: { $0.value.ahead < $1.value.ahead }) {
            guard let junction = nodes[id] else { continue }
            let ahead = position.ahead
            guard !IndoorRouteCommitPolicy.junctionBehindRider(junction, rider: rider,
                approachHeading: approachHeading, distanceAhead: ahead) else { continue }
            let before = point(at: ahead - 15)
            let matched = point(at: ahead)
            let after = point(at: ahead + 15)
            // Measure the actual route tangent, not the diagonal from an
            // offset Apple/GPX point to the OSM intersection.
            let approach = ahead >= 5 && distance(before, matched) >= 3 ?
                bearing(before, matched) : approachHeading
            let hasAfter = (distances.last ?? 0) > ahead + 4 && distance(matched, after) > 3
            // Ring junctions must be classified from the actual incoming edge,
            // not the first shared ring tangent. Ambiguous/internal nodes do
            // not become ordinary junctions. Keep a proven entry even when
            // the ring graph is incomplete and offers no exit.
            let incomingEdges = (neighbors[id] ?? []).flatMap { neighbor in
                (outgoing[neighbor] ?? []).filter { $0.to == id }.map { (neighbor, $0.roundabout) }
            }
            if (outgoing[id] ?? []).contains(where: { $0.roundabout }) ||
                incomingEdges.contains(where: { $0.1 }) {
                guard ahead >= 0.5, position.error <= 0.75 else { continue }
                let m = local(matched, relativeTo: junction)
                guard hypot(m.0, m.1) <= 0.75 else { continue }
                var matchedIncoming: [Int64: Bool] = [:]
                var ambiguous = false
                for (neighbor, ring) in incomingEdges {
                    guard let origin = nodes[neighbor] else { continue }
                    let p = local(origin, relativeTo: junction)
                    let length = hypot(p.0, p.1)
                    guard length >= 0.3 else { continue }
                    // Measure on this directed edge, including short final OSM segments.
                    let probe = min(3, ahead, length)
                    guard probe >= 0.5 else { continue }
                    let q = local(point(at: ahead - probe), relativeTo: junction)
                    let travel = (m.0 - q.0, m.1 - q.1)
                    let travelLength = hypot(travel.0, travel.1)
                    guard travelLength >= 0.5 else { continue }
                    let ux = p.0 / length, uy = p.1 / length
                    let projection = q.0 * ux + q.1 * uy
                    let lateral = abs(q.0 * uy - q.1 * ux)
                    let alignment = (-ux * travel.0 - uy * travel.1) / travelLength
                    guard projection >= 0.3, projection <= length + 0.15,
                          lateral <= 0.75, alignment >= cos(25 * .pi / 180) else { continue }
                    if let old = matchedIncoming[neighbor], old != ring { ambiguous = true }
                    matchedIncoming[neighbor] = ring
                }
                guard !ambiguous, matchedIncoming.count == 1,
                      let incoming = matchedIncoming.first, !incoming.value,
                      let origin = nodes[incoming.key] else { continue }
                let entryHeading = bearing(origin, junction)
                let exits = roundaboutBranches(entry: id, incoming: incoming.key,
                                               approachHeading: entryHeading)
                func asBranch(_ exit: RoundaboutBranch) -> Branch {
                    Branch(junction: junction, distanceAhead: ahead, coordinates: exit.coordinates,
                           direction: exit.direction, entryNodeID: exit.exitNodeID, roundabout: exit)
                }
                var choices: [IndoorTurnDirection: Branch] = [:]
                for direction in IndoorTurnDirection.allCases {
                    if let exit = Self.selectRoundaboutBranch(direction, from: exits) {
                        choices[direction] = asBranch(exit)
                    }
                }
                result.append(Junction(id: id, coordinate: junction, distanceAhead: ahead,
                    approachHeading: entryHeading, planned: nil, branches: choices,
                    alternatives: exits.map(asBranch), isRoundabout: true))
                if result.count >= 12 { break }
                continue
            }
            // Require a genuine directed incoming OSM edge. This excludes
            // most apparent intersections at disconnected bridges.
            let connectedApproach = (neighbors[id] ?? []).contains { neighbor in
                guard let p = nodes[neighbor], distance(junction, p) > 0.3,
                      (outgoing[neighbor] ?? []).contains(where: { $0.to == id }) else { return false }
                let reverse = abs(delta(bearing(junction, p), approach + 180))
                guard reverse <= 65 else { return false }
                if position.error <= 7 { return true }
                return ahead >= 5 && distanceToSegment(before, p, junction) <= 23 &&
                    abs(delta(bearing(p, junction), approach)) <= 40
            }
            guard connectedApproach else { continue }
            if position.error > 7 {
                // For an offset match also corroborate the route's outgoing
                // tangent on the same connected junction. No invented turn
                // when the adjacent street has no mapped connection.
                guard hasAfter else { continue }
                let departure = bearing(matched, after)
                let matchesDeparture = (outgoing[id] ?? []).contains { edge in
                    guard let p = nodes[edge.to], distance(junction, p) > 0.3 else { return false }
                    return abs(delta(bearing(junction,p), departure)) <= 45 &&
                        distanceToSegment(after, junction, p) <= 23
                }
                guard matchesDeparture else { continue }
            }
            let planned = hasAfter ? IndoorTurnDirection.classify(delta(approach, bearing(matched, after))) : nil
            // Relaxed map matching above can offer manual choices, but only
            // a sampled, directed incoming edge authorizes automatic travel.
            var incomingProof: [VerifiedRoadContinuation.Incoming] = []
            let m = local(matched, relativeTo: junction)
            if ahead >= 0.5, position.error <= 0.75 {
                for neighbor in neighbors[id] ?? [] {
                    guard let origin = nodes[neighbor] else { continue }
                    let p = local(origin, relativeTo: junction)
                    let probe = min(3, ahead, hypot(p.0, p.1))
                    guard probe >= 0.5 else { continue }
                    let q = local(point(at: ahead - probe), relativeTo: junction)
                    guard VerifiedRoadContinuation.provesIncoming(origin: .init(x: p.0, y: p.1),
                        before: .init(x: q.0, y: q.1), matched: .init(x: m.0, y: m.1)) else { continue }
                    for edge in outgoing[neighbor] ?? [] where edge.to == id && !edge.roundabout {
                        incomingProof.append(.init(node: neighbor, way: edge.way))
                    }
                }
            }
            let incoming = VerifiedRoadContinuation.uniqueIncoming(incomingProof)
            let actualHeading = incoming.flatMap { nodes[$0.node] }.map { bearing($0, junction) } ?? approach
            let outgoingProof = (outgoing[id] ?? []).compactMap { edge -> VerifiedRoadContinuation.Candidate? in
                guard let endpoint = nodes[edge.to], distance(junction, endpoint) >= 0.3 else { return nil }
                return .init(node: edge.to, way: edge.way, angle: delta(actualHeading, bearing(junction, endpoint)), roundabout: edge.roundabout)
            }
            let preferredNode = VerifiedRoadContinuation.preferredStraight(incoming: incoming, candidates: outgoingProof)
            let preferredWays = Set(outgoingProof.filter { $0.node == preferredNode }.map { $0.way })
            let verifiedWay: Int64?
            if let incoming, preferredWays.contains(incoming.way) { verifiedWay = incoming.way }
            else { verifiedWay = preferredWays.count == 1 ? preferredWays.first : nil }
            let verifiedEntry = verifiedWay == nil ? nil : preferredNode
            let verifiedChange = verifiedEntry.flatMap { nodes[$0] }.map { delta(approach, bearing(junction, $0)) }
            var candidates: [(edge: Edge, direction: IndoorTurnDirection, error: Double)] = []
            for edge in outgoing[id] ?? [] {
                guard let endpoint = nodes[edge.to], distance(junction, endpoint) >= 0.3 else { continue }
                let change = delta(approach, bearing(junction, endpoint))
                guard var direction = IndoorTurnDirection.classify(change) else { continue }
                if edge.to == verifiedEntry && edge.way == verifiedWay { direction = .straight }
                else if direction == .straight, let verifiedChange {
                    let relative = delta(verifiedChange, change)
                    if abs(relative) >= 5 { direction = relative < 0 ? .left : .right }
                }
                guard direction == .straight || leadsBeyondEntrance(from: id, first: edge) else { continue }
                candidates.append((edge, direction, abs(change - direction.command)))
            }
            candidates.sort {
                let a = $0.edge.to == verifiedEntry && $0.edge.way == verifiedWay
                let b = $1.edge.to == verifiedEntry && $1.edge.way == verifiedWay
                if a != b { return a }
                if $0.direction.rawValue != $1.direction.rawValue {
                    return $0.direction.rawValue < $1.direction.rawValue
                }
                if abs($0.error - $1.error) > 0.01 { return $0.error < $1.error }
                return $0.edge.to < $1.edge.to
            }
            var branches: [IndoorTurnDirection: Branch] = [:]
            var alternatives: [Branch] = []
            var entries = Set<Int64>()
            for candidate in candidates where entries.insert(candidate.edge.to).inserted {
                let isVerified = candidate.edge.to == verifiedEntry && candidate.edge.way == verifiedWay
                let path = walk(from: id, first: candidate.edge, length: branchLength, verifiedOnly: isVerified)
                guard path.count > 1, distance(path[0], path[1]) > 0.3 else { continue }
                let branch = Branch(junction: junction, distanceAhead: ahead,
                    coordinates: path, direction: candidate.direction, entryNodeID: candidate.edge.to)
                alternatives.append(branch)
                if branches[candidate.direction] == nil { branches[candidate.direction] = branch }
            }
            guard !branches.isEmpty else { continue }
            result.append(Junction(id: id, coordinate: junction, distanceAhead: ahead,
                approachHeading: approach, planned: planned, branches: branches,
                alternatives: alternatives, verifiedStraightEntry: verifiedEntry, verifiedStraightWay: verifiedWay))
            if result.count >= 12 { break }
        }
        return result
    }

    func nextBranch(on route: [CLLocationCoordinate2D], side: Double,
                    maximumAhead: Double = 260, branchLength: Double = 160) -> Branch? {
        guard route.count > 1 else { return nil }
        let desired = IndoorTurnDirection(command: side)
        let approach = bearing(route[0], route[1])
        for junction in junctions(on: route, approachHeading: approach,
                                  maximumAhead: maximumAhead, branchLength: branchLength) {
            if let branch = junction.branches[desired] { return branch }
            if let planned = junction.planned, planned != .straight, planned != desired { return nil }
        }
        return nil
    }

    /// Extend the exact outgoing edge already offered at this intersection.
    /// Both T branches can be cached without routing over a different road.
    func bufferedBranch(at junction: Junction, direction: IndoorTurnDirection,
                        length: Double = 1_150) -> Branch? {
        guard let branch = junction.branches[direction] else { return nil }
        return bufferedBranch(at: junction, branch: branch, length: length)
    }

    func bufferedBranch(at junction: Junction, branch: Branch,
                        length: Double = 1_150, verifiedOnly: Bool = false) -> Branch? {
        guard branch.coordinates.count > 1 else { return nil }
        // Never reconstruct a ring exit from its shared first edge.
        if branch.roundabout != nil { return branch }
        let next = branch.coordinates[1]
        guard let edge = (outgoing[junction.id] ?? []).first(where: {
            guard let p = nodes[$0.to] else { return false }
            if verifiedOnly {
                guard $0.to == junction.verifiedStraightEntry, $0.way == junction.verifiedStraightWay else { return false }
            }
            return distance(p, next) < 0.3
        }) else { return branch }
        let path = walk(from: junction.id, first: edge, length: length, verifiedOnly: verifiedOnly)
        guard path.count >= branch.coordinates.count else { return branch }
        return Branch(junction: junction.coordinate, distanceAhead: junction.distanceAhead,
                      coordinates: path, direction: branch.direction, entryNodeID: edge.to)
    }

    /// Initial virtual placement only: snap onto a directed, bicycle-legal
    /// graph edge. The off-road approach is not a traveled segment.
    func initialRoadPath(from start: CLLocationCoordinate2D, heading: Double,
                         maximumSnapDistance: Double = 250, length: Double = 1150) -> [CLLocationCoordinate2D]? {
        guard CLLocationCoordinate2DIsValid(start), heading.isFinite,
              maximumSnapDistance.isFinite, maximumSnapDistance >= 0 else { return nil }
        var best: (node: Int64, edge: Edge, snap: CLLocationCoordinate2D, error: Double, angle: Double)?
        for (id, a) in nodes {
            for edge in outgoing[id] ?? [] {
                guard let b = nodes[edge.to] else { continue }
                let v = local(b, relativeTo: a)
                let q = local(start, relativeTo: a)
                let sq = v.0 * v.0 + v.1 * v.1
                guard sq > 0.1 else { continue }
                let t = min(1, max(0, (q.0 * v.0 + q.1 * v.1) / sq))
                let error = hypot(q.0 - t * v.0, q.1 - t * v.1)
                guard error <= maximumSnapDistance, (1 - t) * sqrt(sq) > 0.5 else { continue }
                let angle = abs(delta(heading, bearing(a, b)))
                if let old = best {
                    if error > old.error + 0.01 { continue }
                    if abs(error - old.error) <= 0.01 {
                        if angle > old.angle + 0.01 { continue }
                        if abs(angle - old.angle) <= 0.01 &&
                           (id > old.node || (id == old.node && edge.to >= old.edge.to)) { continue }
                    }
                }
                let snap = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                                  longitude: a.longitude + (b.longitude - a.longitude) * t)
                best = (id, edge, snap, error, angle)
            }
        }
        guard let best else { return nil }
        let path = [best.snap] + walk(from: best.node, first: best.edge, length: length).dropFirst()
        return path.count > 1 ? path : nil
    }

    /// Extend only the bicycle-legal directed graph edge proven by the existing
    /// endpoint and its actual preceding geometry. No arbitrary road projection.
    func verifiedForwardPath(from endpoint: CLLocationCoordinate2D,
                             previousRoute: [CLLocationCoordinate2D],
                             length: Double = 1150) -> [CLLocationCoordinate2D]? {
        guard CLLocationCoordinate2DIsValid(endpoint), length.isFinite, length > 0,
              distance(center, endpoint) < coverageRadius - 70,
              let last = previousRoute.last, distance(last, endpoint) <= 0.01,
              let prior = previousRoute.dropLast().reversed().first(where: { distance($0, endpoint) >= 0.5 }) else { return nil }
        let d = distance(prior, endpoint)
        guard d.isFinite, d >= 0.5 else { return nil }
        let fraction = min(3, d) / d
        let before = CLLocationCoordinate2D(latitude: endpoint.latitude + (prior.latitude-endpoint.latitude)*fraction,
            longitude: endpoint.longitude + (prior.longitude-endpoint.longitude)*fraction)
        let localBefore = local(before, relativeTo: endpoint)
        var evidence: [VerifiedRoadEndpoint.Edge] = []
        for (id, a) in nodes {
            let p = local(a, relativeTo: endpoint)
            for edge in outgoing[id] ?? [] {
                guard let b = nodes[edge.to] else { continue }
                let q = local(b, relativeTo: endpoint)
                guard min(p.0,q.0) <= 4, max(p.0,q.0) >= -4,
                      min(p.1,q.1) <= 4, max(p.1,q.1) >= -4 else { continue }
                evidence.append(.init(id:.init(source:id,target:edge.to,way:edge.way),
                    a:.init(x:p.0,y:p.1),b:.init(x:q.0,y:q.1),roundabout:edge.roundabout))
            }
        }
        guard let proof = VerifiedRoadEndpoint.select(before:.init(x:localBefore.0,y:localBefore.1),edges:evidence),
              let edge = (outgoing[proof.continuation.source] ?? []).first(where: {
                  $0.to == proof.continuation.target && $0.way == proof.continuation.way && !$0.roundabout
              }) else { return nil }
        let walked = walk(from:proof.continuation.source,first:edge,length:length,verifiedOnly:true)
        guard walked.count > 1, let first = walked.first, let second = walked.dropFirst().first else { return nil }
        if proof.startsAtVertex {
            guard distance(first,endpoint) <= 0.75 else { return nil }
        }
        guard distance(endpoint,second)>0.3 else { return nil }
        let path = [endpoint] + walked.dropFirst()
        return IndoorRouteCommitPolicy.limitedPrefix(path, meters:length)
    }

    /// Provisional rolling free-ride route. The decision at a T junction
    /// remains with the live controller; this only prepares road geometry.
    func forwardPath(from start: CLLocationCoordinate2D, heading: Double,
                     length: Double = 1_000, maximumSnapDistance: Double = 10,
                     maximumHeadingDelta: Double = 145) -> [CLLocationCoordinate2D]? {
        var best: (node: Int64, edge: Edge, snap: CLLocationCoordinate2D, score: Double)?
        // A long OSM way can have both vertices far from the virtual
        // rider. Evaluate its segment instead of requiring a nearby vertex.
        for (id, a) in nodes {
            for edge in outgoing[id] ?? [] {
                guard let b = nodes[edge.to] else { continue }
                let v = local(b, relativeTo: a)
                let q = local(start, relativeTo: a)
                let sq = v.0 * v.0 + v.1 * v.1
                guard sq > 0.1 else { continue }
                let t = min(1, max(0, (q.0 * v.0 + q.1 * v.1) / sq))
                let error = hypot(q.0 - t * v.0, q.1 - t * v.1)
                let angle = abs(delta(heading, bearing(a, b)))
                guard error <= maximumSnapDistance, angle < maximumHeadingDelta,
                      (1 - t) * sqrt(sq) > 0.5 else { continue }
                let score = error * 4 + angle * 0.15 + (angle <= 35 ? 0 : 100)
                if let old = best, old.score <= score { continue }
                let snap = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                                  longitude: a.longitude + (b.longitude - a.longitude) * t)
                best = (id, edge, snap, score)
            }
        }
        guard let best else { return nil }
        var path = [start]
        if distance(start, best.snap) > 0.3 { path.append(best.snap) }
        path += walk(from: best.node, first: best.edge, length: length).dropFirst()
        return path.count > 1 ? path : nil
    }
}


struct IndoorTurnChoiceID: Equatable, Hashable {
    let junction: Int64
    let entry: Int64
    var exitRingNode: Int64? = nil
}

enum IndoorTurnSelection {
    static func next(current: IndoorTurnChoiceID?, candidates: [IndoorTurnChoiceID]) -> IndoorTurnChoiceID? {
        guard !candidates.isEmpty else { return nil }
        guard let current, let index = candidates.firstIndex(of: current) else { return candidates.first }
        return candidates[(index + 1) % candidates.count]
    }

    static func shouldCancel(current: IndoorTurnDirection?, input: IndoorTurnDirection) -> Bool {
        input == .straight || (current != nil && current != input)
    }
}

enum IndoorDeadEndRecovery {
    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    static func returnLeg(branch: [CLLocationCoordinate2D],
                          onward: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        guard branch.count > 1, let junction = branch.first, let endpoint = branch.last,
              distance(junction, endpoint) > 1 else { return [] }
        var result = Array(branch.reversed())
        if let first = onward.first, distance(junction, first) <= 1 {
            for p in onward.dropFirst() {
                if let last = result.last, distance(last, p) <= 0.25 { continue }
                result.append(p)
            }
        }
        return result
    }
}


/// A bounded, durable on-device database of raw OSM region documents.
/// The filename contains only the indexed query area; last access is the
/// filesystem modification timestamp. No separate unbounded manifest.
/// The 500 MB budget uses actual stored document byte sizes, not estimates.
struct OSMRegionDiskStore {
    static let maximumBytes = 500_000_000
    static let maximumRegionBytes = 12_000_000

    struct Entry {
        let url: URL
        let center: CLLocationCoordinate2D
        let radius: Double
        let bytes: Int
        let lastUsed: Date
    }

    struct Statistics: Equatable {
        let count: Int
        let bytes: Int
    }

    let directory: URL
    var limitBytes: Int = Self.maximumBytes

    static func standard() -> Self {
        let parent = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return Self(directory: parent.appendingPathComponent("BikeXercise/OSMRegions-v2", isDirectory: true))
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        // Some simulator/macOS filesystems do not support this resource key.
        try? folder.setResourceValues(resources)
    }

    static func covers(center: CLLocationCoordinate2D, radius: Double,
                       requested: CLLocationCoordinate2D, requiredRadius: Double) -> Bool {
        let distance = CLLocation(latitude: center.latitude, longitude: center.longitude)
            .distance(from: CLLocation(latitude: requested.latitude, longitude: requested.longitude))
        return distance + requiredRadius <= radius - 5
    }

    private func fileURL(center: CLLocationCoordinate2D, radius: Double) -> URL {
        let lat = Int((center.latitude * 1_000_000).rounded())
        let lon = Int((center.longitude * 1_000_000).rounded())
        return directory.appendingPathComponent("osm-v2_\(lat)_\(lon)_\(Int(radius)).json")
    }

    func entries() -> [Entry] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        return urls.compactMap { url in
            guard url.pathExtension == "json",
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let bytes = values.fileSize, bytes > 0 else { return nil }
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 4, parts[0] == "osm-v2",
                  let lat = Int(parts[1]), let lon = Int(parts[2]),
                  let radius = Int(parts[3]), (300...1850).contains(radius) else { return nil }
            let coordinate = CLLocationCoordinate2D(latitude: Double(lat) / 1_000_000, longitude: Double(lon) / 1_000_000)
            guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            return Entry(url: url, center: coordinate, radius: Double(radius), bytes: bytes,
                         lastUsed: values.contentModificationDate ?? .distantPast)
        }
    }

    func covering(center: CLLocationCoordinate2D, radius: Double) -> [Entry] {
        entries().filter {
            Self.covers(center: $0.center, radius: $0.radius, requested: center, requiredRadius: radius)
        }.sorted { a, b in
            if a.lastUsed != b.lastUsed { return a.lastUsed > b.lastUsed }
            return a.bytes < b.bytes
        }
    }

    func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    func statistics() -> Statistics {
        let all = entries()
        return Statistics(count: all.count, bytes: all.reduce(0) { $0 + $1.bytes })
    }

    @discardableResult
    func store(_ data: Data, center: CLLocationCoordinate2D, radius: Double) throws -> URL {
        guard !data.isEmpty, data.count <= min(limitBytes, Self.maximumRegionBytes),
              CLLocationCoordinate2DIsValid(center), radius.isFinite, (300...1850).contains(radius) else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        try prepare()
        let url = fileURL(center: center, radius: radius)
        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        let existing = entries().filter {
            $0.url.resolvingSymlinksInPath().standardizedFileURL.path != key
        }
        var used = existing.reduce(0) { $0 + $1.bytes }
        // Least-recently-used eviction: preserve regularly visited areas.
        for entry in existing.sorted(by: { $0.lastUsed < $1.lastUsed }) {
            if used + data.count <= limitBytes { break }
            try FileManager.default.removeItem(at: entry.url)
            used -= entry.bytes
        }
        guard used + data.count <= limitBytes else { throw URLError(.dataLengthExceedsMaximum) }
        try data.write(to: url, options: .atomic)
        touch(url)
        return url
    }

    func remove(_ entry: Entry) { try? FileManager.default.removeItem(at: entry.url) }

    func clear() throws {
        // Only this app's dedicated cache directory, never ride/media data.
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }
}

/// Single shared actor serializes disk access and overlapping outdoor/indoor
/// fetches. Old cached areas remain usable without an internet connection.
actor IndoorRoadGraphCache {
    static let shared = IndoorRoadGraphCache()
    private let disk = OSMRegionDiskStore.standard()
    private struct MemoryEntry {
        let graph: IndoorRoadNetwork
        let url: URL?
    }
    private struct Flight {
        let id: UUID
        let task: Task<(graph: IndoorRoadNetwork, data: Data), Error>
    }
    private var memory: [MemoryEntry] = []
    private var inFlight: Flight?
    private var generation = UUID()

    func statistics() -> OSMRegionDiskStore.Statistics { disk.statistics() }

    func available(center: CLLocationCoordinate2D, radius: Double) -> IndoorRoadNetwork? {
        guard CLLocationCoordinate2DIsValid(center), radius.isFinite, radius >= 0 else { return nil }
        return cached(center: center, radius: radius)
    }

    func clear() throws {
        generation = UUID()
        inFlight?.task.cancel()
        inFlight = nil
        memory.removeAll()
        try disk.clear()
    }

    private func covers(_ graph: IndoorRoadNetwork, _ center: CLLocationCoordinate2D, _ radius: Double) -> Bool {
        OSMRegionDiskStore.covers(center: graph.center, radius: graph.coverageRadius,
                                  requested: center, requiredRadius: radius)
    }

    private func cached(center: CLLocationCoordinate2D, radius: Double) -> IndoorRoadNetwork? {
        if let index = memory.firstIndex(where: { $0.graph.roadCount > 0 && covers($0.graph, center, radius) }) {
            let item = memory.remove(at: index)
            memory.insert(item, at: 0)
            if let url = item.url { disk.touch(url) }
            return item.graph
        }
        for entry in disk.covering(center: center, radius: radius) {
            do {
                guard entry.bytes <= OSMRegionDiskStore.maximumRegionBytes else {
                    disk.remove(entry); continue
                }
                let graph = try IndoorRoadNetwork.decode(Data(contentsOf: entry.url), center: entry.center, radius: entry.radius)
                guard graph.roadCount > 0 else {
                    // Older versions cached empty replies as valid coverage.
                    disk.remove(entry)
                    continue
                }
                disk.touch(entry.url)
                remember(graph, url: entry.url)
                return graph
            } catch {
                disk.remove(entry)
            }
        }
        return nil
    }

    private func remember(_ graph: IndoorRoadNetwork, url: URL?) {
        memory.removeAll { $0.url != nil && $0.url == url }
        memory.insert(MemoryEntry(graph: graph, url: url), at: 0)
        if memory.count > 5 { memory.removeLast(memory.count - 5) }
    }

    private func finish(_ flight: Flight, result: (graph: IndoorRoadNetwork, data: Data)) {
        guard inFlight?.id == flight.id else { return }
        inFlight = nil
        let graph = result.graph
        // A storage error must not discard a usable network in this ride.
        let url = try? disk.store(result.data, center: graph.center, radius: graph.coverageRadius)
        remember(graph, url: url)
    }

    func load(center: CLLocationCoordinate2D, radius: Double) async throws -> IndoorRoadNetwork {
        try Task.checkCancellation()
        if let graph = cached(center: center, radius: radius) { return graph }
        let currentGeneration = generation
        if let existing = inFlight {
            do {
                let result = try await existing.task.value
                guard generation == currentGeneration else { throw CancellationError() }
                finish(existing, result: result)
                try Task.checkCancellation()
                if covers(result.graph, center, radius) { return result.graph }
            } catch {
                if inFlight?.id == existing.id { inFlight = nil }
                try Task.checkCancellation()
                guard generation == currentGeneration else { throw CancellationError() }
                // Failed request for an unrelated location: this caller can
                // attempt its own area, but no concurrent requests are sent.
            }
            return try await load(center: center, radius: radius)
        }
        // 300 m outdoor request downloads a 600 m buffer; training requests
        // get 300 m extra so the next refresh often hits the same disk entry.
        let fetchRadius = min(1850, max(600, radius + 300))
        let task = Task { try await IndoorRoadNetwork.download(center: center, radius: fetchRadius) }
        let flight = Flight(id: UUID(), task: task)
        inFlight = flight
        do {
            let result = try await task.value
            guard generation == currentGeneration else { throw CancellationError() }
            finish(flight, result: result)
            try Task.checkCancellation()
            return result.graph
        } catch {
            if inFlight?.id == flight.id { inFlight = nil }
            throw error
        }
    }
}
