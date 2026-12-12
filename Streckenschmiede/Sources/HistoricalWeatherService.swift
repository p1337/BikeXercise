import Foundation

protocol HistoricalWeatherTransport: Sendable {
    func get(_ url: URL, maximumBytes: Int) async throws -> Data
}

struct HistoricalWeatherHTTP: HistoricalWeatherTransport {
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, HistoricalWeatherHTTP.allowed(url) else { completionHandler(nil); return }
            completionHandler(request)
        }
    }

    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil else { return false }
        if url == MeteostatWeatherData.catalogURL { return true }
        guard url.host == "data.meteostat.net" else { return false }
        let parts = url.path.split(separator: "/")
        guard parts.count == 3, parts[0] == "hourly", let year = Int(parts[1]), (1900...2200).contains(year),
              parts[2].hasSuffix(".csv.gz") else { return false }
        return HistoricalWeatherStation.validID(String(parts[2].dropLast(7)))
    }

    func get(_ url: URL, maximumBytes: Int) async throws -> Data {
        guard Self.allowed(url) else { throw HistoricalWeatherError.format }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        let session = URLSession(configuration: configuration, delegate: Redirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue("BikeXercise-HistoricalWeather", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw HistoricalWeatherError.format }
        if response.statusCode == 404 { throw HistoricalWeatherError.noData }
        guard response.statusCode == 200 else { throw HistoricalWeatherError.http(response.statusCode) }
        guard response.expectedContentLength <= Int64(maximumBytes) else { throw HistoricalWeatherError.oversized }
        var result = Data()
        for try await byte in bytes {
            guard result.count < maximumBytes else { throw HistoricalWeatherError.oversized }
            result.append(byte)
        }
        try Task.checkCancellation()
        return result
    }
}

struct HistoricalWeatherLoaded: Sendable {
    let weather: RideHistoricalWeather
    let cacheNotice: String?
}

actor HistoricalWeatherService {
    private let cache: HistoricalWeatherCache
    private let transport: any HistoricalWeatherTransport

    init(cache: HistoricalWeatherCache, transport: any HistoricalWeatherTransport = HistoricalWeatherHTTP()) {
        self.cache = cache
        self.transport = transport
    }

    /// Opening a ride calls this local-only path. It never refreshes providers.
    func cached(_ request: RideWeatherRequest) async throws -> RideHistoricalWeather? {
        try await cache.weather(for: request)
    }

    func removeCached(_ request: RideWeatherRequest) async throws { try await cache.removeWeather(for: request) }

    /// Called only by the explicit in-app consent/retry action for this ride.
    func enrich(_ request: RideWeatherRequest, now: Date = Date(), forceRefresh: Bool = false) async throws -> HistoricalWeatherLoaded {
        try Task.checkCancellation()
        guard (1...3).contains(request.probes.count), request.probes.allSatisfy({
            $0.recordedAt.timeIntervalSince1970.isFinite && $0.recordedAt <= now
        }) else { throw HistoricalWeatherError.invalidTime }
        var cacheNotice: String?
        func download<T>(_ url: URL, key: String, age: TimeInterval, refresh: Bool = false, decode: (Data) throws -> T) async throws -> T {
            try Task.checkCancellation()
            if !refresh, let bytes = try? await cache.publicData(key: key, maximumAge: age, now: now) {
                do { return try decode(bytes) }
                catch is CancellationError { throw CancellationError() }
                catch { try? await cache.removePublicData(key: key) }
            }
            let bytes = try await transport.get(url, maximumBytes: 4 * 1024 * 1024)
            let value = try decode(bytes)
            try Task.checkCancellation()
            do { try await cache.savePublicData(bytes, key: key, now: now) }
            catch { cacheNotice = "Der Wetter-Download konnte nicht für spätere Aufrufe zwischengespeichert werden." }
            return value
        }
        let stations = try await download(MeteostatWeatherData.catalogURL, key: "meteostat-catalog-v1", age: 14 * 86400) {
            try MeteostatWeatherData.parseCatalog(WeatherGzip.decode($0, maximumBytes: 32 * 1024 * 1024))
        }
        var loadedHours: [String: [Date: HistoricalWeatherHour]] = [:]
        var missing: Set<String> = []
        var results: [HistoricalWeatherResult] = []
        for probe in request.probes {
            try Task.checkCancellation()
            let choices = MeteostatWeatherData.candidates(for: probe, stations: stations)
            let year = MeteostatWeatherData.utc.component(.year, from: probe.recordedAt)
            let hour = MeteostatWeatherData.hour(containing: probe.recordedAt)
            var selection: (HistoricalWeatherStation, HistoricalWeatherHour)?
            for station in choices {
                let key = "meteostat-hourly-v1-\(station.id)-\(year)"
                if missing.contains(key) { continue }
                if loadedHours[key] == nil {
                    do {
                        let age: TimeInterval = year < MeteostatWeatherData.utc.component(.year, from: now) - 1 ? 30 * 86400 : 86400
                        let hours = try await download(MeteostatWeatherData.hourlyURL(stationID: station.id, year: year), key: key, age: age, refresh: forceRefresh) {
                            try MeteostatWeatherData.parseHours(WeatherGzip.decode($0, maximumBytes: 12 * 1024 * 1024), year: year)
                        }
                        loadedHours[key] = hours
                    } catch HistoricalWeatherError.noData { missing.insert(key); continue }
                }
                if let record = loadedHours[key]?[hour], !record.isEmpty { selection = (station, record); break }
            }
            if let (station, record) = selection {
                results.append(.init(label: probe.label, rideTime: probe.recordedAt, station: station,
                    stationDistanceMeters: station.distance(to: probe), hour: record, issue: nil))
            } else {
                results.append(.init(label: probe.label, rideTime: probe.recordedAt, station: nil, stationDistanceMeters: nil,
                    hour: nil, issue: (choices.isEmpty ? HistoricalWeatherError.noNearbyStation : .noData).localizedDescription))
            }
        }
        try Task.checkCancellation()
        let weather = RideHistoricalWeather(version: 1, recordID: request.recordID, revision: request.revision,
            retrievedAt: now, results: results)
        do { try await cache.saveWeather(weather, for: request) }
        catch { cacheNotice = "Die Wetterwerte sind sichtbar, konnten aber nicht dauerhaft für diese Fahrt gespeichert werden." }
        return HistoricalWeatherLoaded(weather: weather, cacheNotice: cacheNotice)
    }
}
