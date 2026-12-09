import Foundation

/// Backoff identity for the actual HTTPS height endpoint, not the editable
/// routing settings string. Normalize common equivalent URL spellings only.
struct RoadElevationProviderKey: Hashable, Sendable {
    private let canonical: String

    init?(heightURL: URL) {
        guard var c = URLComponents(url: heightURL.standardized, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "https", let rawHost = c.host, !rawHost.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path.hasSuffix("/height") else { return nil }
        c.scheme = "https"
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return nil }
        c.host = host
        if c.port == 443 { c.port = nil }
        // Decode only RFC 3986 unreserved ASCII. Encoded slashes and other
        // reserved delimiters are not interchangeable with literal path text.
        let bytes = Array(c.percentEncodedPath.utf8)
        var path = ""
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: return b - 48
            case 65...70: return b - 55
            case 97...102: return b - 87
            default: return nil
            }
        }
        func unreserved(_ b: UInt8) -> Bool {
            (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) || [45, 46, 95, 126].contains(b)
        }
        while i < bytes.count {
            if bytes[i] == 37, i + 2 < bytes.count,
               let a = hex(bytes[i + 1]), let b = hex(bytes[i + 2]) {
                let decoded = a * 16 + b
                if unreserved(decoded) { path.append(Character(UnicodeScalar(decoded))) }
                else { path += String(format: "%%%02X", decoded) }
                i += 3
            } else {
                // URLComponents.percentEncodedPath is ASCII.
                guard bytes[i] < 128 else { return nil }
                path.append(Character(UnicodeScalar(bytes[i])))
                i += 1
            }
        }
        c.percentEncodedPath = path
        guard let normalized = c.url?.standardized.absoluteString else { return nil }
        canonical = normalized
    }
}

/// Separate the shared 30-second height-request spacing from a selected
/// endpoint's failure/no-coverage deadline. Changing settings must not clear
/// the old endpoint's server backoff or transfer it to an unrelated endpoint.
/// Session-local, just like the existing RoadElevationRequestPolicy.
struct RoadElevationProviderPolicy {
    struct Reservation: Equatable {
        fileprivate let key: RoadElevationProviderKey
        fileprivate let id: UUID
    }
    enum Outcome {
        case installed, noCoverage, retryDeferred
        case failed(status: Int?, retryAfter: Double?)
    }
    private var active: RoadElevationProviderKey?
    private var pending: Reservation?
    private var states: [RoadElevationProviderKey: RoadElevationRequestPolicy] = [:]
    private(set) var globalNextAllowed: Double = 0
    var retainedProviderCount: Int { states.count }

    private func valid(_ uptime: Double) -> Bool { uptime.isFinite && uptime >= 0 }
    private mutating func prune(at uptime: Double) {
        states = states.filter { key, state in key == active || state.nextAllowed > uptime }
    }

    /// Select only a configured/validated key. Explicit ride restart clears the
    /// provider's disabled/empty-window state as before, but never its deadline.
    mutating func select(_ key: RoadElevationProviderKey?, at uptime: Double, restart: Bool = false) {
        guard valid(uptime) else { return }
        guard active != key || restart else { return }
        pending = nil
        active = key
        if let key {
            var state = states[key] ?? RoadElevationRequestPolicy()
            state.resetProvider()
            states[key] = state
        }
        prune(at: uptime)
    }

    func canRequest(at uptime: Double) -> Bool {
        guard valid(uptime), uptime >= globalNextAllowed, pending == nil, let active,
              let state = states[active] else { return false }
        return state.canRequest(at: uptime)
    }

    mutating func reserve(at uptime: Double) -> Reservation? {
        guard canRequest(at: uptime), let active, var state = states[active],
              state.reserve(at: uptime) else { return nil }
        states[active] = state
        globalNextAllowed = uptime + 30
        let reservation = Reservation(key: active, id: UUID())
        pending = reservation
        return reservation
    }

    func isCurrent(_ reservation: Reservation) -> Bool {
        pending == reservation && active == reservation.key
    }

    mutating func cancelPending() { pending = nil }

    /// Old, cancelled, duplicate, or different-provider responses cannot change
    /// the current state, including A -> B -> A and same-provider ride restart.
    @discardableResult
    mutating func finish(_ reservation: Reservation, outcome: Outcome, at uptime: Double) -> Bool {
        guard valid(uptime), isCurrent(reservation),
              var state = states[reservation.key] else { return false }
        pending = nil
        switch outcome {
        case .installed: state.installedCoverage()
        case .noCoverage: state.noCoverage(at: uptime)
        case .retryDeferred: break
        case let .failed(status, retryAfter): state.failed(at: uptime, status: status, retryAfter: retryAfter)
        }
        states[reservation.key] = state
        prune(at: uptime)
        return true
    }
}
