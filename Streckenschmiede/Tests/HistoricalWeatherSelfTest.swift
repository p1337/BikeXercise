import Foundation

@main
enum HistoricalWeatherSelfTest {
    static var assertions = 0
    static func expect(_ value: Bool, _ message: String) {
        assertions += 1
        precondition(value, "HistoricalWeatherSelfTest: " + message)
    }
    static func rejected(_ message: String, _ operation: () throws -> Void) {
        do { try operation(); preconditionFailure(message) }
        catch { assertions += 1 }
    }
    static func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }

    static func snapshot(revision: String = "a", includeTimes: Bool = true, future: Bool = false) throws -> SelectedRideReplaySnapshot {
        let times = future ? ["2090-10-27T00:30:00Z", "2090-10-27T02:30:00Z", "2090-10-27T06:30:00Z"] :
            ["2024-10-27T00:30:00Z", "2024-10-27T02:30:00Z", "2024-10-27T06:30:00Z"]
        let points = (0..<3).map { index in
            GPXPoint(latitude: 0, longitude: Double(index) * 0.001, elevationMeters: 10,
                timestamp: includeTimes ? date(times[index]) : nil)
        }
        let document = GPXDocument(version: "1.1", creator: "private-synthetic", waypoints: [], routes: [],
            tracks: [GPXTrack(name: "Private synthetic ride", segments: [GPXTrackSegment(points: points)])])
        return try SelectedRideReplaySnapshot(source: .stored("gpx-private-synthetic-id"), data: GPXCodec.encode(document),
            fingerprint: { _ in String(repeating: revision, count: 64) })
    }

    static let catalog = Data("""
    [{"id":"TEST1","name":{"de":"Synthetische Station"},"location":{"latitude":0,"longitude":0,"elevation":12},
      "inventory":{"hourly":{"end":"2000-01-01"}}},
     {"id":"FAR2","name":{"en":"Distant station"},"location":{"latitude":10,"longitude":10,"elevation":10}}]
    """.utf8)
    static let hours = Data("""
    year,month,day,hour,temp,temp_source,wspd,wspd_source,wdir,wdir_source,prcp,prcp_source,coco,coco_source
    2024,10,27,0,8.5,dwd_hourly,0,dwd_hourly,0,dwd_hourly,0,dwd_hourly,1,dwd_poi
    2024,10,27,1,,dwd_hourly,16,era5,360,dwd_mosmix,-999,dwd_hourly,,
    2024,10,27,2,9,dwd_hourly,20,dwd_hourly,210,dwd_hourly,0.5,dwd_hourly,7,dwd_hourly
    2024,10,27,6,12,reanalysis,10,dwd_hourly,180,dwd_hourly,0,dwd_hourly,3,new_provider
    2024,10,27,23,25,metno_forecast,4,metno_forecast,180,metno_forecast,0,metno_forecast,1,metno_forecast
    2024,2,30,0,15,dwd_hourly,5,dwd_hourly,120,dwd_hourly,0,dwd_hourly,1,dwd_hourly
    """.utf8)

    static func testDataAndBounds() throws {
        let rows = try MeteostatWeatherData.parseHours(hours, year: 2024)
        expect(rows.count == 5, "invalid calendar dates are rejected rather than normalized into another hour")
        let first = rows[date("2024-10-27T00:00:00Z")]!
        let second = rows[date("2024-10-27T01:00:00Z")]!
        expect(first.time != second.time, "the two repeated local DST hours remain distinct UTC observations")
        expect(first.windKmh?.value == 0 && first.precipitationMM?.value == 0 && first.windDirection?.value == 0,
               "real calm/dry/north zero values stay valid")
        expect(second.temperatureCelsius == nil && second.precipitationMM == nil && second.condition == nil,
               "missing and invalid measurements never turn into zero or clear weather")
        expect(second.windKmh?.quality == .model && second.windDirection?.quality == .model,
               "ERA5 and MOSMIX remain explicitly modeled")
        expect(rows[date("2024-10-27T06:00:00Z")]?.condition?.quality == .unspecified,
               "unknown future provider IDs do not acquire a measurement claim")
        expect(rows[date("2024-10-27T03:00:00Z")] == nil, "missing hours are not filled from a neighbour")
        let reordered = Data("""
        note,hour,day,month,year,temp_source,temp
        "station, note",0,27,10,2024,dwd_hourly,8.5
        """.utf8)
        expect(try MeteostatWeatherData.parseHours(reordered, year: 2024).values.first?.temperatureCelsius?.value == 8.5,
               "column names and quoted commas preserve the correct field mapping")
        let conflict = Data("year,month,day,hour,temp\n2024,10,27,0,8\n2024,10,27,0,12\n".utf8)
        expect(try MeteostatWeatherData.parseHours(conflict, year: 2024).isEmpty,
               "contradictory duplicate hours are unavailable instead of first/last wins")
        rejected("an unterminated quoted field must fail") { _ = try MeteostatWeatherData.csv(Data("a,b\n\"broken".utf8)) }
        rejected("duplicate header names must fail") { _ = try MeteostatWeatherData.parseHours(Data("year,month,day,hour,temp,temp\n".utf8), year: 2024) }
        rejected("station ID cannot inject a query or a new URL path") { _ = try MeteostatWeatherData.hourlyURL(stationID: "../private?lat=12", year: 2024) }
        expect(!HistoricalWeatherHTTP.allowed(URL(string: "https://evil.invalid/hourly/2024/TEST1.csv.gz")!) &&
               !HistoricalWeatherHTTP.allowed(URL(string: "https://data.meteostat.net/hourly/2024/TEST1.csv.gz?latitude=1")!),
               "HTTP and redirect allowlist rejects other hosts and query parameters")
        let stations = try MeteostatWeatherData.parseCatalog(catalog)
        let request = try RideWeatherRequest.make(snapshot: snapshot(), now: date("2024-10-28T00:00:00Z"))
        expect(request.probes.count == 3 && request.probes[1].recordedAt == date("2024-10-27T02:30:00Z"),
               "long ride probes use actual GPX timestamps, not interpolated locations or times")
        expect(MeteostatWeatherData.candidates(for: request.probes[0], stations: stations).map(\.id) == ["TEST1"],
               "station choice is local, bounded by distance, and ignores stale inventory end dates")
        rejected("an import time cannot replace missing GPX time evidence") { _ = try RideWeatherRequest.make(snapshot: snapshot(includeTimes: false)) }
        rejected("future GPX dates do not request historical weather") { _ = try RideWeatherRequest.make(snapshot: snapshot(future: true), now: date("2024-10-28T00:00:00Z")) }

        let compressed = Data(base64Encoded: "H4sIAAAAAAACA6tMTSzSyc3PK8nQSUms1MnILy3SKUnNLeAyMjAy0TE00DEy1zHQsdAz5QIAFjPDlioAAAA=")!
        let plain = Data("year,month,day,hour,temp\n2024,10,27,0,8.5\n".utf8)
        expect(try WeatherGzip.decode(compressed, maximumBytes: 1000) == plain, "real gzip stream and checksum decode")
        rejected("gzip expansion must respect its hard bound") { _ = try WeatherGzip.decode(compressed, maximumBytes: plain.count - 1) }
        rejected("truncated gzip must not supply partial records") { _ = try WeatherGzip.decode(Data(compressed.dropLast(4)), maximumBytes: 1000) }
        var damaged = compressed
        damaged[damaged.count - 8] ^= 0x80
        rejected("gzip checksum mismatch must fail") { _ = try WeatherGzip.decode(damaged, maximumBytes: 1000) }
        rejected("trailing unvalidated gzip content must fail") { _ = try WeatherGzip.decode(compressed + Data([0]), maximumBytes: 1000) }
    }

    actor FixtureTransport: HistoricalWeatherTransport {
        private var values: [URL: Data]
        private var requests: [URL] = []
        init(_ values: [URL: Data]) { self.values = values }
        func get(_ url: URL, maximumBytes: Int) async throws -> Data {
            try Task.checkCancellation()
            requests.append(url)
            guard let data = values[url] else { throw HistoricalWeatherError.noData }
            guard data.count <= maximumBytes else { throw HistoricalWeatherError.oversized }
            return data
        }
        func urls() -> [URL] { requests }
        func replace(_ data: Data, at url: URL) { values[url] = data }
    }

    static func testServiceAndOffline() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("historical-weather-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = date("2024-10-28T00:00:00Z")
        let request = try RideWeatherRequest.make(snapshot: snapshot(), now: now)
        let annual = try MeteostatWeatherData.hourlyURL(stationID: "TEST1", year: 2024)
        let transport = FixtureTransport([MeteostatWeatherData.catalogURL: catalog, annual: hours])
        let cache = try HistoricalWeatherCache(root: root)
        let service = HistoricalWeatherService(cache: cache, transport: transport)
        expect(try await service.cached(request) == nil, "new ride has no fabricated cached weather")
        expect(await transport.urls().isEmpty, "opening/reading a ride performs no provider request before consent")
        let loaded = try await service.enrich(request, now: now)
        expect(loaded.weather.results.count == 3 && loaded.weather.results.allSatisfy { $0.hour != nil },
               "real service joins the three exact requested UTC hours")
        let requests = await transport.urls()
        expect(requests.count == 2 && Set(requests) == [MeteostatWeatherData.catalogURL, annual],
               "one local station catalog and one station/year download serve all three probes")
        expect(requests.allSatisfy { $0.query == nil && !$0.absoluteString.contains(request.recordID) &&
            HistoricalWeatherHTTP.allowed($0) }, "only public catalog/station/year data appears in outgoing URLs")
        expect(loaded.weather.results[2].hour?.temperatureCelsius?.quality == .model,
               "service result retains model provenance for the actual selected hour")
        let offline = FixtureTransport([:])
        let restarted = HistoricalWeatherService(cache: try HistoricalWeatherCache(root: root), transport: offline)
        expect(try await restarted.cached(request) == loaded.weather, "restart restores the same per-ride original revision without network")
        expect(await offline.urls().isEmpty, "offline view cannot silently request fresh provider data")
        let newRevision = try RideWeatherRequest.make(snapshot: snapshot(revision: "b"), now: now)
        expect(try await restarted.cached(newRevision) == nil, "another original revision cannot inherit the prior weather assignment")
        let unchanged = try await service.enrich(request, now: now)
        let unchangedRequestCount = await transport.urls().count
        expect(unchanged.weather.results == loaded.weather.results && unchangedRequestCount == 2,
               "valid public cached files avoid repeat downloads across explicit requests")
        _ = try await service.enrich(request, now: now, forceRefresh: true)
        expect((await transport.urls()).count == 3, "explicit retry refreshes the station-year file even inside its normal cache age")

        try await cache.savePublicData(Data("invalid cached provider bytes".utf8), key: "meteostat-catalog-v1", now: now)
        _ = try await service.enrich(request, now: now)
        expect((await transport.urls()).count == 4, "corrupt provider cache is repaired during an explicitly authorized attempt")
        let missingRequest = RideWeatherRequest(recordID: "gpx-missing-hour", revision: String(repeating: "c", count: 64),
            probes: [.init(label: "Start", latitude: 0, longitude: 0, elevation: 10, recordedAt: date("2024-10-27T03:30:00Z"))])
        let missing = try await service.enrich(missingRequest, now: now)
        expect(missing.weather.results[0].hour == nil && missing.weather.results[0].issue != nil,
               "a missing exact hour never becomes a nearby past or future forecast value")
        try await service.removeCached(request)
        expect(try await restarted.cached(request) == nil, "removing one ride's weather is durable and does not alter source files")

        let beforeCancel = await transport.urls().count
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await service.enrich(request, now: now, forceRefresh: true)
        }
        do { try await cancelled.value; preconditionFailure("cancelled consent action must not run") }
        catch is CancellationError { assertions += 1 }
        expect(await transport.urls().count == beforeCancel, "cancelled action cannot start a provider request")
        let boundary = date("2024-12-31T23:30:00Z")
        expect(MeteostatWeatherData.utc.component(.year, from: boundary) == 2024 &&
               MeteostatWeatherData.utc.component(.year, from: boundary.addingTimeInterval(3600)) == 2025,
               "station-year selection follows UTC across New Year rather than device time zone")
    }

    static func main() async throws {
        try testDataAndBounds()
        try await testServiceAndOffline()
        print("HistoricalWeatherSelfTest: \(assertions) production data/service/cache assertions passed")
    }
}
