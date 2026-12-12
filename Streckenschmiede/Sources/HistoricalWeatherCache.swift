import Foundation
import CryptoKit

actor HistoricalWeatherCache {
    private struct Envelope: Codable {
        let version: Int
        let key: String
        let savedAt: Date
        let bytes: Data
    }
    private let root: URL

    init(root: URL? = nil) throws {
        if let root { self.root = root }
        else {
            self.root = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("BikeXercise", isDirectory: true)
                .appendingPathComponent("HistoricalWeather", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        var excluded = self.root
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try excluded.setResourceValues(resources)
    }

    private func path(_ key: String, kind: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(kind + "-" + hash + ".json")
    }

    private func read(_ key: String, kind: String) throws -> Envelope? {
        let file = path(key, kind: kind)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= 8 * 1024 * 1024 else { return nil }
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: file))
        guard envelope.version == 1, envelope.key == key else { return nil }
        return envelope
    }

    private func write(_ bytes: Data, key: String, kind: String, now: Date) throws {
        let data = try JSONEncoder().encode(Envelope(version: 1, key: key, savedAt: now, bytes: bytes))
        guard data.count <= 8 * 1024 * 1024 else { throw HistoricalWeatherError.oversized }
        let url = path(key, kind: kind)
        try data.write(to: url, options: .atomic)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    func publicData(key: String, maximumAge: TimeInterval, now: Date) throws -> Data? {
        guard let entry = try read(key, kind: "public"),
              entry.savedAt <= now.addingTimeInterval(60), now.timeIntervalSince(entry.savedAt) <= maximumAge else { return nil }
        return entry.bytes
    }

    func savePublicData(_ bytes: Data, key: String, now: Date) throws {
        try write(bytes, key: key, kind: "public", now: now)
        // Bound reproducible provider downloads, leaving completed per-ride
        // weather records intact for offline use.
        let files = try FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles])
        var items: [(URL, Int, Date)] = []
        for file in files where file.lastPathComponent.hasPrefix("public-") {
            let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            if values.isRegularFile == true { items.append((file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)) }
        }
        var total = items.reduce(0) { $0 + $1.1 }
        for item in items.sorted(by: { $0.2 < $1.2 }) where total > 64 * 1024 * 1024 {
            try FileManager.default.removeItem(at: item.0)
            total -= item.1
        }
    }

    func removePublicData(key: String) throws {
        let url = path(key, kind: "public")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func rideKey(_ request: RideWeatherRequest) -> String { request.recordID + ":" + request.revision }

    func weather(for request: RideWeatherRequest) throws -> RideHistoricalWeather? {
        guard let entry = try read(rideKey(request), kind: "ride") else { return nil }
        let result = try JSONDecoder().decode(RideHistoricalWeather.self, from: entry.bytes)
        guard result.version == 1, result.recordID == request.recordID, result.revision == request.revision,
              result.results.count == request.probes.count,
              zip(result.results, request.probes).allSatisfy({ $0.label == $1.label && $0.rideTime == $1.recordedAt }) else { return nil }
        return result
    }

    func saveWeather(_ weather: RideHistoricalWeather, for request: RideWeatherRequest) throws {
        try Task.checkCancellation()
        guard weather.recordID == request.recordID, weather.revision == request.revision else { throw HistoricalWeatherError.format }
        try write(JSONEncoder().encode(weather), key: rideKey(request), kind: "ride", now: weather.retrievedAt)
    }

    func removeWeather(for request: RideWeatherRequest) throws {
        let url = path(rideKey(request), kind: "ride")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
