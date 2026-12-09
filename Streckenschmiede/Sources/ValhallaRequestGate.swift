import Foundation

/// Grant slots on a monotonic clock. Recheck after every suspension so callers
/// waking together cannot consume stale reservations at the same instant.
actor ValhallaRequestGate {
    static let shared = ValhallaRequestGate()

    private struct CachedResponse {
        let createdAt: Date
        let data: Data
    }

    private let clock = ContinuousClock()
    private var nextAllowed: ContinuousClock.Instant?
    private let minimumRequestInterval: Duration
    private var cache: [String: CachedResponse] = [:]
    private let cacheLifetime: TimeInterval = 60 * 60
    private let maximumCacheEntries = 64

    init(minimumRequestInterval: Duration = .milliseconds(1100)) {
        precondition(minimumRequestInterval > .zero)
        self.minimumRequestInterval = minimumRequestInterval
    }

    func cachedData(for key: String, now: Date = Date()) -> Data? {
        guard let entry = cache[key], now.timeIntervalSince(entry.createdAt) <= cacheLifetime else {
            cache.removeValue(forKey: key)
            return nil
        }
        return entry.data
    }

    @discardableResult
    func waitForRequestSlot() async throws -> ContinuousClock.Instant {
        while true {
            try Task.checkCancellation()
            let now = clock.now
            if let nextAllowed, now < nextAllowed {
                try await Task.sleep(until: nextAllowed, clock: clock)
                continue
            }
            // No suspension between checking and consuming the grant.
            nextAllowed = now.advanced(by: minimumRequestInterval)
            return now
        }
    }

    func store(_ data: Data, for key: String, now: Date = Date()) {
        if cache.count >= maximumCacheEntries,
           let oldest = cache.min(by: { $0.value.createdAt < $1.value.createdAt })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[key] = CachedResponse(createdAt: now, data: data)
    }
}
