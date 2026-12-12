import Foundation

enum MeteostatWeatherData {
    static let catalogURL = URL(string: "https://bulk.meteostat.net/v2/stations/full.json.gz")!

    static func hourlyURL(stationID: String, year: Int) throws -> URL {
        guard HistoricalWeatherStation.validID(stationID), (1900...2200).contains(year) else { throw HistoricalWeatherError.format }
        // Literal host + validated public station ID + year. No query string,
        // user location, ride date, identity, or health data enters this URL.
        return URL(string: "https://data.meteostat.net/hourly/\(year)/\(stationID).csv.gz")!
    }

    static func parseCatalog(_ data: Data) throws -> [HistoricalWeatherStation] {
        struct Location: Decodable { let latitude: Double?; let longitude: Double?; let elevation: Double? }
        struct Station: Decodable { let id: String; let name: [String: String]?; let location: Location? }
        guard data.count <= 32 * 1024 * 1024 else { throw HistoricalWeatherError.oversized }
        let rows = try JSONDecoder().decode([Station].self, from: data)
        guard rows.count <= 50_000 else { throw HistoricalWeatherError.oversized }
        var result: [HistoricalWeatherStation] = []
        var seen: Set<String> = []
        for (index, row) in rows.enumerated() {
            if index % 512 == 0 { try Task.checkCancellation() }
            guard HistoricalWeatherStation.validID(row.id), seen.insert(row.id).inserted,
                  let location = row.location, let latitude = location.latitude, let longitude = location.longitude,
                  latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else { continue }
            let name = row.name?["de"] ?? row.name?["en"] ?? row.id
            result.append(.init(id: row.id, name: String(name.prefix(160)), latitude: latitude, longitude: longitude,
                elevation: location.elevation.flatMap { $0.isFinite ? $0 : nil }))
        }
        guard !result.isEmpty else { throw HistoricalWeatherError.noData }
        return result
    }

    static func candidates(for probe: RideWeatherProbe, stations: [HistoricalWeatherStation]) -> [HistoricalWeatherStation] {
        // Conservative display eligibility, not an interpolation model.
        // The user sees the actual station and its distance for each result.
        stations.compactMap { station -> (HistoricalWeatherStation, Double)? in
            let distance = station.distance(to: probe)
            guard distance.isFinite, distance <= 50_000 else { return nil }
            if let a = station.elevation, let b = probe.elevation, abs(a - b) > 500 { return nil }
            return (station, distance)
        }.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 < $1.1 }.prefix(3).map(\.0)
    }

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    static func hour(containing time: Date) -> Date {
        utc.dateInterval(of: .hour, for: time)!.start
    }

    static func parseHours(_ data: Data, year expectedYear: Int) throws -> [Date: HistoricalWeatherHour] {
        guard data.count <= 12 * 1024 * 1024 else { throw HistoricalWeatherError.oversized }
        let rows = try csv(data)
        guard let rawHeader = rows.first else { throw HistoricalWeatherError.format }
        let header = rawHeader.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\u{feff}", with: "").lowercased() }
        guard Set(header).count == header.count,
              ["year", "month", "day", "hour"].allSatisfy({ header.contains($0) }) else { throw HistoricalWeatherError.format }
        let columns = Dictionary(uniqueKeysWithValues: header.enumerated().map { ($0.element, $0.offset) })
        var result: [Date: HistoricalWeatherHour] = [:]
        var conflicts: Set<Date> = []
        for (index, row) in rows.dropFirst().enumerated() {
            if index % 256 == 0 { try Task.checkCancellation() }
            guard row.count == header.count else { throw HistoricalWeatherError.format }
            func value(_ key: String) -> String? { columns[key].map { row[$0].trimmingCharacters(in: .whitespacesAndNewlines) } }
            guard let year = value("year").flatMap(Int.init), year == expectedYear,
                  let month = value("month").flatMap(Int.init), (1...12).contains(month),
                  let day = value("day").flatMap(Int.init), (1...31).contains(day),
                  let hour = value("hour").flatMap(Int.init), (0...23).contains(hour),
                  let time = utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour)),
                  utc.component(.year, from: time) == year, utc.component(.month, from: time) == month,
                  utc.component(.day, from: time) == day else { continue }
            func reading(_ key: String, range: ClosedRange<Double>, integer: Bool = false) -> HistoricalWeatherReading? {
                guard let number = value(key).flatMap(Double.init), number.isFinite, range.contains(number),
                      !integer || number.rounded() == number else { return nil }
                let source = String((value(key + "_source") ?? "").lowercased().prefix(80))
                return .init(value: number, source: source)
            }
            let record = HistoricalWeatherHour(time: time,
                temperatureCelsius: reading("temp", range: -100...70),
                windKmh: reading("wspd", range: 0...500),
                windDirection: reading("wdir", range: 0...360),
                precipitationMM: reading("prcp", range: 0...1000),
                condition: reading("coco", range: 1...27, integer: true))
            if let old = result[time], old != record { conflicts.insert(time); result[time] = nil }
            else if !conflicts.contains(time), !record.isEmpty { result[time] = record }
        }
        return result
    }

    /// Small bounded RFC-4180 reader. New/reordered columns are selected by
    /// name; quoted commas cannot shift a measurement into another column.
    static func csv(_ data: Data) throws -> [[String]] {
        guard String(data: data, encoding: .utf8) != nil else { throw HistoricalWeatherError.format }
        let bytes = [UInt8](data)
        var records: [[String]] = [], fields: [String] = [], field: [UInt8] = []
        var quoted = false, closedQuote = false, index = 0
        func finishField() throws {
            guard field.count <= 256, fields.count < 64,
                  let text = String(bytes: field, encoding: .utf8) else { throw HistoricalWeatherError.format }
            fields.append(text)
            field.removeAll(keepingCapacity: true)
            closedQuote = false
        }
        func finishRow() throws {
            try finishField()
            if fields.count != 1 || fields[0] != "" {
                guard records.count < 10_001 else { throw HistoricalWeatherError.oversized }
                records.append(fields)
            }
            fields.removeAll(keepingCapacity: true)
        }
        while index < bytes.count {
            if index % 8192 == 0 { try Task.checkCancellation() }
            let byte = bytes[index]
            if quoted {
                if byte == 34 {
                    if index + 1 < bytes.count, bytes[index + 1] == 34 { field.append(34); index += 1 }
                    else { quoted = false; closedQuote = true }
                } else { field.append(byte) }
            } else if byte == 44 { try finishField() }
            else if byte == 10 || byte == 13 {
                try finishRow()
                if byte == 13, index + 1 < bytes.count, bytes[index + 1] == 10 { index += 1 }
            } else if byte == 34 {
                guard field.isEmpty, !closedQuote else { throw HistoricalWeatherError.format }
                quoted = true
            } else {
                guard !closedQuote else { throw HistoricalWeatherError.format }
                field.append(byte)
            }
            guard field.count <= 256 else { throw HistoricalWeatherError.oversized }
            index += 1
        }
        guard !quoted else { throw HistoricalWeatherError.format }
        if !field.isEmpty || !fields.isEmpty || closedQuote { try finishRow() }
        return records
    }
}
