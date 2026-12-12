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
    private enum Height { case known(Double); case unavailable(retryAt: Double, attempts: Int) }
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

    private func eligible(_ station: Double, uptime: Double) -> Bool {
        switch values[station] {
        case nil: return true
        case .known?: return false
        case let .unavailable(retryAt, _)?: return uptime >= retryAt
        }
    }

    func needsCoverage(at position: Double, uptime: Double = 0) -> Bool {
        guard pending == nil, uptime.isFinite, uptime >= 0, position.isFinite, let total = distances.last,
              position >= 0, position <= total else { return false }
        let start = max(0, floor((position-90)/30)*30)
        let end = min(total, ceil((position+900)/30)*30)
        var d = start
        while d < end {
            if eligible(d, uptime: uptime) { return true }
            d += 30
        }
        if eligible(end, uptime: uptime) { return true }
        // A previous exact endpoint may now be inside the extended route.
        return values.keys.contains { $0 >= start && $0 <= end && eligible($0, uptime: uptime) }
    }

    mutating func cancelPending() { pending = nil }

    /// Keep a partial null explicitly unknown, but retry it with a per-station cooldown.
    /// Existing global provider throttling still applies at the call site.
    mutating func nextWindow(at position: Double, uptime: Double = 0) -> RoadElevationWindow? {
        guard pending == nil, uptime.isFinite, uptime >= 0, position.isFinite, let total = distances.last,
              position >= 0, position <= total else { return nil }
        let start = max(0, floor((position-90)/30)*30)
        let end = min(total, ceil((position+1800)/30)*30)
        var candidates = Set(values.keys.filter { $0 >= start && $0 <= end && eligible($0, uptime: uptime) })
        var d = start
        while d < end { if eligible(d, uptime: uptime) { candidates.insert(d) }; d += 30 }
        if eligible(end, uptime: uptime) { candidates.insert(end) }
        // Newly encountered grid stations are more useful than many old endpoint retries.
        let ordered = candidates.sorted { a,b in
            if (values[a] == nil) != (values[b] == nil) { return values[a] == nil }
            return a < b
        }
        let stations = ordered.prefix(120).sorted().compactMap { d -> RoadElevationStation? in
            guard let p = coordinate(at:d) else { return nil }
            return .init(meters:d,coordinate:p)
        }
        guard !stations.isEmpty else { return nil }
        let id=UUID(); pending=id
        return .init(revision:revision,id:id,stations:stations)
    }
    enum InstallOutcome: Equatable { case installed, noCoverage, retryDeferred, rejected }
    @discardableResult
    mutating func install(_ data: Data, for request: RoadElevationWindow, uptime: Double = 0) -> Bool {
        installOutcome(data, for: request, uptime: uptime) == .installed
    }
    mutating func installOutcome(_ data: Data, for request: RoadElevationWindow, uptime: Double = 0) -> InstallOutcome {
        guard request.revision == revision, pending == request.id else { return .rejected }
        pending = nil
        guard uptime.isFinite, uptime >= 0, let heights = request.decode(data) else { return .rejected }
        let hasCoverage = heights.contains { $0 != nil }
        let hasFreshStation = request.stations.contains { values[$0.meters] == nil }
        for (station, height) in zip(request.stations,heights) {
            if let height { values[station.meters] = .known(height); continue }
            if case .known? = values[station.meters] { continue }
            let attempts: Int
            if case let .unavailable(_, prior)? = values[station.meters] { attempts = min(4,prior+1) }
            else if hasCoverage { attempts = 1 }
            else { continue } // preserve established global all-null retry behavior for new stations
            let delay = [300.0,600.0,1200.0,1800.0][attempts-1]
            values[station.meters] = .unavailable(retryAt: uptime+delay, attempts: attempts)
        }
        return hasCoverage ? .installed : (hasFreshStation ? .noCoverage : .retryDeferred)
    }
    mutating func fail(_ request: RoadElevationWindow) {
        if request.revision == revision && pending == request.id { pending = nil }
    }
    func observations(at position: Double) -> [Observation] {
        guard position.isFinite, let total = distances.last, position >= 0, position <= total else { return [] }
        return observations(from: position - 90, to: position + 90)
    }

    /// Read only: expose existing stations for a compact HUD window. This does
    /// not reserve requests, change retry state, or fill unknown elevations.
    func observations(from lower: Double, to upper: Double) -> [Observation] {
        guard lower.isFinite, upper.isFinite, upper >= lower, upper - lower <= 2000,
              let total = distances.last, upper >= 0, lower <= total else { return [] }
        let start=max(0,floor(lower/30)*30), end=min(total,ceil(upper/30)*30)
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
        let serverDelay = retryAfter.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        let delay = max(status == 429 ? 300.0 : 90.0, serverDelay)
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
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil else { return nil }
        // Use the encoded path so reserved delimiters in a configured service
        // prefix are not silently decoded. Accept a trailing slash and an
        // equivalent encoded spelling of the final route segment.
        var path = c.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        guard let separator = path.lastIndex(of: "/"),
              String(path[path.index(after: separator)...]).removingPercentEncoding == "route" else { return nil }
        c.percentEncodedPath = String(path[...separator]) + "height"
        return c.url
    }
}

/// RFC 9110 §10.2.3: Retry-After is delay-seconds or HTTP-date.
/// Use the server's Date when available, without shortening a delay because
/// of the local device clock. Convert once to a monotonic interval at the caller.
enum RoadElevationRetryAfter {
    static func delay(_ header: String?, responseDate: String? = nil, now: Date) -> Double? {
        guard let header else { return nil }
        let value = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 128 else { return nil }
        if value.utf8.allSatisfy({ (48...57).contains($0) }) {
            guard let seconds = Double(value), seconds.isFinite else { return nil }
            return seconds
        }
        guard let target = httpDate(value, now: now) else { return nil }
        let localDelay = target.timeIntervalSince(now)
        let serverDelay = responseDate.flatMap { httpDate($0, now: now) }
            .map { target.timeIntervalSince($0) } ?? localDelay
        let delay = max(0, localDelay, serverDelay)
        return delay.isFinite ? delay : nil
    }

    private static func httpDate(_ raw: String, now: Date) -> Date? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 128 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.isLenient = false
        formatter.twoDigitStartDate = calendar.date(byAdding: .year, value: -50, to: now)
        for format in ["EEE, dd MMM yyyy HH:mm:ss 'GMT'", "EEEE, dd-MMM-yy HH:mm:ss 'GMT'", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) {
                // DateFormatter may accept trailing material or normalize some
                // malformed values. Normalize only repeated spaces (asctime).
                let expected = formatter.string(from: date).split(separator: " ").joined(separator: " ")
                let received = value.split(separator: " ").joined(separator: " ")
                if expected == received { return date }
            }
        }
        return nil
    }
}
