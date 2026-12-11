import Foundation

@main enum RideArchiveHardlinkSelfTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let index = root.appendingPathComponent("index.json")
        let id = UUID(), start = Date(timeIntervalSince1970: 1_800_000_000)
        let name = try RideArchiveGPXIdentity.generatedName(rideID: id, startedAt: start)
        let file = root.appendingPathComponent(name), alias = root.appendingPathComponent("alias.gpx")
        let bytes = Data("synthetic-GPX".utf8)
        let row = RideArchiveEntry(dayIdentifier: "synthetic", rideID: id, startedAt: start, updatedAt: start.addingTimeInterval(60), distanceMeters: 100, totalSeconds: 60, ridingSeconds: 60, pausedSeconds: 0, maximumSpeedKmh: 20, ascentMeters: 0, descentMeters: 0, pointCount: 2, gpxFileName: name)
        var count = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); count += 1 }
        func rejected(_ why: String, _ operation: () throws -> Void) {
            do { try operation(); fatalError("must reject: \(why)") } catch { count += 1 }
        }
        func resolve(_ data: Data) throws -> RideArchiveGPXIdentity.Destination {
            try RideArchiveGPXIdentity.resolve(rideID: id, startedAt: start, finalizedAt: nil, archive: [row], documents: root, gpxData: data)
        }
        check(try resolve(bytes).needsWrite, "missing file can be created")
        try bytes.write(to: file)
        _ = try RideArchiveStore.upsert(row, storeURL: index)
        check(!(try resolve(bytes)).needsWrite, "normal unchanged file reused")
        try fm.linkItem(at: file, to: alias)
        rejected("identical hardlinked GPX") { _ = try resolve(bytes) }
        rejected("modified hardlinked GPX") { _ = try resolve(Data("different".utf8)) }
        rejected("deletion of hardlinked GPX") { _ = try RideArchiveStore.delete(row, storeURL: index, documentsURL: root) }
        check(try Data(contentsOf: file) == bytes && Data(contentsOf: alias) == bytes, "both names preserved")
        check(try RideArchiveStore.load(storeURL: index).map(\.rideID) == [id], "index preserved")
        try fm.removeItem(at: alias)
        check(!(try resolve(bytes)).needsWrite, "retry after hardlink removal")
        check(try resolve(Data("different".utf8)).needsWrite, "ordinary active update allowed")
        let indexAlias = root.appendingPathComponent("index-copy.json")
        try fm.linkItem(at: index, to: indexAlias)
        let saved = try Data(contentsOf: index)
        rejected("hardlinked archive index") { _ = try RideArchiveStore.load(storeURL: index) }
        rejected("hardlinked archive index update") { _ = try RideArchiveStore.upsert(row, storeURL: index) }
        check(try Data(contentsOf: index) == saved && Data(contentsOf: indexAlias) == saved, "both index names preserved")
        try fm.removeItem(at: indexAlias)
        check(try RideArchiveStore.delete(row, storeURL: index, documentsURL: root).isEmpty, "ordinary deletion works after explicit conflict removal")
        check(!fm.fileExists(atPath: file.path), "selected GPX removed")
        print("\(count)/\(count) archive single-link assertions passed")
    }
}
