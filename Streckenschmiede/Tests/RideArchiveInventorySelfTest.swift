import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@main enum RideArchiveInventorySelfTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let index = root.appendingPathComponent("index.json")
        var count = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); count += 1 }
        func rejected(_ why: String, _ operation: () throws -> Void) {
            do { try operation(); fatalError("must reject: \(why)") } catch { count += 1 }
        }
        func read(_ url: URL = index, limit: Int = 32 * 1024 * 1024) throws -> [RideArchiveEntry] {
            try RideArchiveStore.loadVerifiedForInventory(storeURL: url, maximumBytes: limit)
        }
        rejected("missing index") { _ = try read() }
        check(!fm.fileExists(atPath: index.path), "missing index not created")
        let empty = Data("{\"schemaVersion\":1,\"entries\":[]}".utf8)
        try empty.write(to: index)
        check(try read().isEmpty, "known empty index")
        check(try read(limit: empty.count).isEmpty, "inclusive bound")
        rejected("byte limit") { _ = try read(limit: empty.count - 1) }
        rejected("zero limit") { _ = try read(limit: 0) }
        rejected("unbounded limit") { _ = try read(limit: Int.max) }
        let start = Date(timeIntervalSince1970: 1_800_000_000), id = UUID()
        let entry = RideArchiveEntry(dayIdentifier: "synthetic", rideID: id, startedAt: start, updatedAt: start,
            distanceMeters: 0, totalSeconds: 0, ridingSeconds: 0, pausedSeconds: 0, maximumSpeedKmh: 0,
            ascentMeters: 0, descentMeters: 0, pointCount: 0, gpxFileName: "Fahrt-\(id.uuidString).gpx")
        try RideArchiveStore.upsert(entry, storeURL: index)
        let valid = try Data(contentsOf: index)
        check(try read() == [entry], "real index writer round trip")
        check(try RideArchiveStore.load(storeURL: index) == [entry], "legacy reader unchanged")
        check(try Data(contentsOf: index) == valid, "reader leaves bytes unchanged")
        let link = root.appendingPathComponent("link.json")
        try fm.createSymbolicLink(at: link, withDestinationURL: index)
        rejected("symlink") { _ = try read(link) }
        try fm.removeItem(at: link)
        try fm.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("missing"))
        rejected("dangling symlink") { _ = try read(link) }
        try fm.removeItem(at: link)
        try fm.linkItem(at: index, to: link)
        rejected("hardlink original") { _ = try read() }
        rejected("hardlink alias") { _ = try read(link) }
        check(try Data(contentsOf: link) == valid, "hardlink bytes preserved")
        try fm.removeItem(at: link)
        check(try read() == [entry], "single-link restored")
        let alias = root.appendingPathComponent("parent-alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        rejected("symlink parent") { _ = try read(alias.appendingPathComponent("index.json")) }
        let fifo = root.appendingPathComponent("fifo")
        guard fifo.path.withCString({ mkfifo($0, 0o600) }) == 0 else { fatalError("fixture FIFO") }
        rejected("FIFO without blocking") { _ = try read(fifo) }
        rejected("directory") { _ = try read(root) }
        let bad = root.appendingPathComponent("bad.json")
        try Data().write(to: bad)
        rejected("zero bytes") { _ = try read(bad) }
        try Data("{\"schemaVersion\":2,\"entries\":[]}".utf8).write(to: bad)
        rejected("unknown schema") { _ = try read(bad) }
        try Data("{".utf8).write(to: bad)
        rejected("truncated JSON") { _ = try read(bad) }
        var object = try JSONSerialization.jsonObject(with: valid) as! [String: Any]
        let entries = object["entries"] as! [[String: Any]]
        object["entries"] = entries + entries
        try JSONSerialization.data(withJSONObject: object).write(to: bad)
        rejected("duplicate IDs") { _ = try read(bad) }
        var other = entries[0]; other["rideID"] = UUID().uuidString
        object["entries"] = entries + [other]
        try JSONSerialization.data(withJSONObject: object).write(to: bad)
        rejected("duplicate filename") { _ = try read(bad) }
        check(try Data(contentsOf: index) == valid, "original bytes retained after all probes")
        print("RideArchiveInventorySelfTest: \(count)/\(count) passed")
    }
}
