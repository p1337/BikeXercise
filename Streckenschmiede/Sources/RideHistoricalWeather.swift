import Foundation

enum HistoricalWeatherError: LocalizedError {
    case missingTime, invalidTime, noNearbyStation, noData, format, oversized, compression, http(Int)
    var errorDescription: String? {
        switch self {
        case .missingTime: return "Für historisches Wetter braucht die ausgewählte GPS-Fahrt tatsächliche Zeitstempel an Start und Ende."
        case .invalidTime: return "Die Zeitfolge dieser GPS-Fahrt ist nicht als vergangene Fahrt verwendbar."
        case .noNearbyStation: return "Keine ausreichend nahe Wetterstation mit passenden Daten gefunden."
        case .noData: return "Für diese Stunde sind noch keine passenden Wetterdaten verfügbar."
        case .format: return "Die Wetterdatei hat ein unbekanntes oder widersprüchliches Format."
        case .oversized: return "Die Wetterdatei überschreitet die zulässige Größe."
        case .compression: return "Die komprimierte Wetterdatei ist nicht vollständig lesbar."
        case .http(let status): return "Der Wetterdienst antwortet mit HTTP \(status). Bitte später erneut versuchen."
        }
    }
}

struct RideWeatherProbe: Equatable, Sendable {
    let label: String
    let latitude: Double
    let longitude: Double
    let elevation: Double?
    let recordedAt: Date
}

/// Local-only request context. The HTTP adapter accepts station IDs and years,
/// never this object, ride identity, GPX coordinates, or sensor samples.
struct RideWeatherRequest: Sendable {
    let recordID: String
    let revision: String
    let probes: [RideWeatherProbe]

    static func make(snapshot: SelectedRideReplaySnapshot, now: Date = Date()) throws -> Self {
        let points = snapshot.document.primaryRoutePoints
        guard let first = points.first, let last = points.last,
              let start = first.timestamp, let end = last.timestamp else { throw HistoricalWeatherError.missingTime }
        let timed = points.filter { $0.timestamp != nil }
        let beginning = Date(timeIntervalSince1970: -2_208_988_800)
        guard timed.count >= 2, start >= beginning, end <= now, end >= start,
              end.timeIntervalSince(start) <= 31 * 86400,
              timed.allSatisfy({ point in
                  guard let time = point.timestamp else { return false }
                  return time.timeIntervalSince1970.isFinite && time >= start && time <= end
              }), zip(timed, timed.dropFirst()).allSatisfy({ $0.timestamp! <= $1.timestamp! }) else {
            throw HistoricalWeatherError.invalidTime
        }
        var distance = 0.0
        for segment in LibraryRouteGeometry.coordinates(in: snapshot.document) where segment.count > 1 {
            for i in 1..<segment.count {
                if i % 1024 == 0 { try Task.checkCancellation() }
                distance += LibraryRouteVariantMatcher.meters(segment[i - 1], segment[i])
            }
        }
        var selected: [(String, GPXPoint)] = [("Start", first)]
        if distance >= 80_000 || end.timeIntervalSince(start) >= 3 * 3600 {
            let middle = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
            if let point = timed.min(by: { abs($0.timestamp!.timeIntervalSince(middle)) < abs($1.timestamp!.timeIntervalSince(middle)) }),
               point.timestamp != start, point.timestamp != end { selected.append(("Mitte", point)) }
            if end != start { selected.append(("Ende", last)) }
        }
        let probes = selected.map { label, point in
            RideWeatherProbe(label: label, latitude: point.latitude, longitude: point.longitude,
                elevation: point.elevationMeters.flatMap { $0.isFinite ? $0 : nil }, recordedAt: point.timestamp!)
        }
        return Self(recordID: snapshot.source.recordID, revision: snapshot.revisionSHA256, probes: probes)
    }
}

struct HistoricalWeatherStation: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let latitude: Double
    let longitude: Double
    let elevation: Double?

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 16 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }
    }

    func distance(to probe: RideWeatherProbe) -> Double {
        LibraryRouteVariantMatcher.meters(.init(latitude: latitude, longitude: longitude),
            .init(latitude: probe.latitude, longitude: probe.longitude))
    }
}

enum HistoricalWeatherQuality: String, Codable, Sendable {
    case observation, model, unspecified
    var title: String {
        switch self {
        case .observation: return "Stationsmessung"
        case .model: return "Modellergänzung"
        case .unspecified: return "Herkunft nicht spezifiziert"
        }
    }
    static func of(_ source: String) -> Self {
        if ["era5", "reanalysis", "dwd_mosmix", "metno_forecast"].contains(source) { return .model }
        if ["dwd_hourly", "dwd_poi", "isd_lite", "ghcnh", "metar", "eccc_hourly", "gsa_hourly", "gsa_synop"].contains(source) { return .observation }
        return .unspecified
    }
}

struct HistoricalWeatherReading: Codable, Equatable, Sendable {
    let value: Double
    let source: String
    var quality: HistoricalWeatherQuality { .of(source) }
}

struct HistoricalWeatherHour: Codable, Equatable, Sendable {
    let time: Date
    let temperatureCelsius: HistoricalWeatherReading?
    let windKmh: HistoricalWeatherReading?
    let windDirection: HistoricalWeatherReading?
    let precipitationMM: HistoricalWeatherReading?
    let condition: HistoricalWeatherReading?
    var isEmpty: Bool {
        temperatureCelsius == nil && windKmh == nil && windDirection == nil && precipitationMM == nil && condition == nil
    }
}

struct HistoricalWeatherResult: Codable, Equatable, Identifiable, Sendable {
    var id: String { label }
    let label: String
    let rideTime: Date
    let station: HistoricalWeatherStation?
    let stationDistanceMeters: Double?
    let hour: HistoricalWeatherHour?
    let issue: String?
}

struct RideHistoricalWeather: Codable, Equatable, Sendable {
    let version: Int
    let recordID: String
    let revision: String
    let retrievedAt: Date
    let results: [HistoricalWeatherResult]
    static let providerURL = URL(string: "https://meteostat.net/")!
    static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    static let termsURL = URL(string: "https://meteostat.net/docs/terms")!
    static let attribution = "Quelle: Meteostat und seine Datenanbieter · CC BY 4.0 · zeitlich ausgewählte Stundenwerte"
}
