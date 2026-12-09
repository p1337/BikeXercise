import Foundation

/// Coordinates sent only for the selected, active virtual route. The provider
/// supplies terrain DEM heights, not measured rider altitude or road-deck height.
struct RoadElevationCoordinate: Codable, Equatable, Sendable {
    let lat: Double
    let lon: Double
    var valid: Bool { lat.isFinite && lon.isFinite && (-90...90).contains(lat) && (-180...180).contains(lon) }
}
struct RoadElevationStation: Equatable, Sendable {
    let meters: Double
    let coordinate: RoadElevationCoordinate
}
struct RoadElevationWindow: Sendable {
    let revision: UUID
    let id: UUID
    let stations: [RoadElevationStation]
    private struct Body: Encodable {
        let id: String
        let shape: [RoadElevationCoordinate]
        let range = false // local cumulative route distance is authoritative
        let height_precision = 1
    }
    func requestData() throws -> Data {
        try JSONEncoder().encode(Body(id: id.uuidString, shape: stations.map(\.coordinate)))
    }
    private struct Reply: Decodable {
        let id: String
        let shape: [RoadElevationCoordinate]
        let height: [Double?]
    }
    func decode(_ data: Data) -> [Double?]? {
        guard data.count <= 256 * 1024,
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              UUID(uuidString: reply.id) == id,
              reply.shape.count == stations.count, reply.height.count == stations.count,
              zip(reply.shape, stations).allSatisfy({ p, s in
                  p.valid && abs(p.lat - s.coordinate.lat) <= 0.000005 &&
                  abs((p.lon - s.coordinate.lon + 540).truncatingRemainder(dividingBy: 360) - 180) <= 0.000005
              }) else { return nil }
        return reply.height.map { h in
            guard let h, h.isFinite, (-1000...10000).contains(h) else { return nil }
            return h
        }
    }
}

/// One rolling distance-indexed cache. A route replacement invalidates pending
/// responses except for exact append-only extensions, which preserve the
/// pending request and all previously fetched heights.
struct RoadElevationWindowState {
    struct Observation: Equatable { let meters: Double; let elevation: Double? }
    private(set) var revision = UUID()
    private var points: [RoadElevationCoordinate] = []
    private var distances: [Double] = []
    private enum Height { case known(Double); case unavailable }
    private var values: [Double: Height] = [:]
    private var pending: UUID?

    @discardableResult
    mutating func replace(points next: [RoadElevationCoordinate], distances nextDistances: [Double]) -> Bool {
        guard next.count == nextDistances.count, next.count >= 2,
              next.allSatisfy(\.valid), nextDistances.first == 0,
              nextDistances.allSatisfy({ $0.isFinite && $0 >= 0 }),
              zip(nextDistances, nextDistances.dropFirst()).allSatisfy({ $0 <= $1 }),
              (nextDistances.last ?? 0) > 0 else {
            revision = UUID(); points = []; distances = []; values = [:]; pending = nil
            return false
        }
        for i in 1..<next.count where nextDistances[i] == nextDistances[i-1] {
            guard next[i] == next[i-1] else {
                revision = UUID(); points = []; distances = []; values = [:]; pending = nil
                return false
            }
        }
        guard next != points || nextDistances != distances else { return true }
        var shared = -1
        for i in 0..<min(points.count, next.count) {
            guard points[i] == next[i], distances[i] == nextDistances[i] else { break }
            shared = i
        }
        // Pure extension does not alter any previously requested station.
        // Preserve the request epoch and in-flight echo; all replacements
        // (including truncation and diverging suffixes) invalidate it.
        if shared == points.count - 1, points.count >= 2, next.count > points.count {
            points = next; distances = nextDistances
            return true
        }
        let prefixEnd = shared >= 1 ? distances[shared] : -1
        values = values.filter { $0.key <= prefixEnd }
        revision = UUID(); pending = nil
        points = next; distances = nextDistances
        return true
    }

    private func coordinate(at meters: Double) -> RoadElevationCoordinate? {
        guard let last = distances.last, meters >= 0, meters <= last else { return nil }
        if meters == 0 { return points.first }
        if meters == last { return points.last }
        var lo = 0, hi = distances.count - 1
        while lo < hi { let mid = lo + (hi-lo)/2; if distances[mid] < meters { lo = mid+1 } else { hi = mid } }
        if distances[lo] == meters { return points[lo] }
        guard lo > 0, distances[lo] > distances[lo-1] else { return nil }
        let t = (meters-distances[lo-1])/(distances[lo]-distances[lo-1])
        let a=points[lo-1], b=points[lo]
        let lonDelta = (b.lon-a.lon+540).truncatingRemainder(dividingBy:360)-180
        return .init(lat:a.lat+(b.lat-a.lat)*t, lon:(a.lon+lonDelta*t+540).truncatingRemainder(dividingBy:360)-180)
    }

    /// Trigger only when missing stations approach the rider. A completed
    /// request covers 1.8 km; do not make a new request at every 30 m step.
    func needsCoverage(at position: Double) -> Bool {
        guard pending == nil, position.isFinite, let total = distances.last,
              position >= 0, position <= total else { return false }
        let start = max(0, floor((position-90)/30)*30)
        let end = min(total, ceil((position+900)/30)*30)
        var d = start
        while d < end {
            if values[d] == nil { return true }
            d += 30
        }
        return values[end] == nil
    }

    mutating func cancelPending() { pending = nil }

    /// At most one active request; 30 m spacing and 1.8 km forward window.
    /// Individual nulls in a partially covered reply are cached. An entirely
    /// empty window remains retryable under the session request backoff.
    mutating func nextWindow(at position: Double) -> RoadElevationWindow? {
        guard pending == nil, position.isFinite, let total = distances.last,
              position >= 0, position <= total else { return nil }
        let start = max(0, floor((position-90)/30)*30)
        let end = min(total, ceil((position+1800)/30)*30)
        var stations: [RoadElevationStation] = []
        var d=start
        while d < end && stations.count < 120 {
            if values[d] == nil, let p=coordinate(at:d) { stations.append(.init(meters:d,coordinate:p)) }
            d += 30
        }
        if stations.count < 120, values[end] == nil, let p=coordinate(at:end) { stations.append(.init(meters:end,coordinate:p)) }
        guard !stations.isEmpty else { return nil }
        let id=UUID();pending=id
        return .init(revision:revision,id:id,stations:stations)
    }
    enum InstallOutcome: Equatable { case installed, noCoverage, rejected }
    @discardableResult
    mutating func install(_ data: Data, for request: RoadElevationWindow) -> Bool {
        installOutcome(data, for: request) == .installed
    }
    mutating func installOutcome(_ data: Data, for request: RoadElevationWindow) -> InstallOutcome {
        guard request.revision == revision, pending == request.id else { return .rejected }
        pending = nil
        guard let heights = request.decode(data) else { return .rejected }
        // A valid 200 response may contain only nulls during DEM unavailability.
        // Keep those stations retryable, without removing existing known heights.
        guard heights.contains(where: { $0 != nil }) else { return .noCoverage }
        for (station, height) in zip(request.stations,heights) {
            values[station.meters] = height.map(Height.known) ?? .unavailable
        }
        return .installed
    }
    mutating func fail(_ request: RoadElevationWindow) {
        if request.revision == revision && pending == request.id { pending = nil }
    }
    func observations(at position: Double) -> [Observation] {
        guard position.isFinite, let total = distances.last, position >= 0, position <= total else { return [] }
        let start=max(0,floor((position-90)/30)*30), end=min(total,ceil((position+90)/30)*30)
        var keys=Set(values.keys.filter { $0 >= start && $0 <= end })
        var d=start; while d < end { keys.insert(d);d += 30 }; keys.insert(end)
        return keys.sorted().map { key in
            let h: Double?
            if case let .known(value)?=values[key] { h=value } else { h=nil }
            return .init(meters:key,elevation:h)
        }
    }
}

/// Monotonic, session-local backoff; no polling when a provider rejects the
/// feature. The shared routing gate adds its own request spacing.
struct RoadElevationRequestPolicy {
    private(set) var nextAllowed: Double = 0
    private(set) var disabled = false
    private(set) var consecutiveEmptyWindows = 0
    func canRequest(at uptime: Double) -> Bool {
        uptime.isFinite && uptime >= nextAllowed && !disabled
    }
    mutating func reserve(at uptime: Double) -> Bool {
        guard canRequest(at: uptime) else { return false }
        nextAllowed = uptime + 30
        return true
    }
    mutating func failed(at uptime: Double, status: Int? = nil, retryAfter: Double? = nil) {
        guard uptime.isFinite else { return }
        if let status, (400..<500).contains(status), status != 408, status != 429 {
            disabled = true
        }
        let delay = status == 429 ? max(300, retryAfter.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0) : 90
        nextAllowed = max(nextAllowed, uptime + delay)
    }
    mutating func noCoverage(at uptime: Double) {
        guard uptime.isFinite else { return }
        consecutiveEmptyWindows = min(4, consecutiveEmptyWindows + 1)
        let delay = [300.0,600.0,1200.0,1800.0][consecutiveEmptyWindows-1]
        nextAllowed = max(nextAllowed, uptime + delay)
    }
    mutating func installedCoverage() { consecutiveEmptyWindows = 0 }
    mutating func resetProvider() {
        disabled = false
        consecutiveEmptyWindows = 0 // retain time limit
    }
}

/// Keep the request on the configured HTTPS routing server and path prefix.
enum RoadElevationEndpoint {
    static func url(from routeURL: URL) -> URL? {
        guard var c = URLComponents(url: routeURL, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "https", c.host?.isEmpty == false,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path.hasSuffix("/route") else { return nil }
        c.path = String(c.path.dropLast(5)) + "height"
        return c.url
    }
}
