import Foundation

@main enum RideResetUnindexedFilePolicySelfTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("reset-policy-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let rideID = UUID(), otherID = UUID(), start = Date(timeIntervalSince1970: 1_800_000_000.123)
        let bytes = Data("synthetic current GPX".utf8)
        let destination = try RideArchiveGPXIdentity.resolve(rideID: rideID, startedAt: start, finalizedAt: nil, archive: [], documents: root, gpxData: bytes)
        let url = destination.url
        let backup = RideArchiveStore.deletionBackupURL(rideID: rideID, documents: root)
        var n = 0
        func check(_ actual: Bool, _ why: String) { guard actual else { fatalError(why) }; n += 1 }
        func fails(_ why: String, _ body: () throws -> Void) { do { try body() } catch { n += 1; return }; fatalError(why) }
        func remove(_ export: URL? = nil, expected: Data? = bytes, snapshot: UUID? = rideID, date: Date? = start, owners: RideSessionOwnershipEvidence = .verified([rideID]), rows: [RideArchiveEntry] = []) throws -> Bool {
            try RideResetUnindexedFilePolicy.removeIfVerified(rideID: rideID, snapshotRideID: snapshot, startedAt: date, ownership: owners, archive: rows, documents: root, uiExportURL: export, expectedGPXData: expected)
        }
        check(try RideArchiveGPXIdentity.generatedName(rideID: rideID, startedAt: start) == destination.fileName, "current production naming matches")
        check(try !remove(), "no file, no deletion")
        try bytes.write(to: url)
        let stale = root.appendingPathComponent("Tagesfahrt-legacy.gpx")
        try Data("other private track".utf8).write(to: stale)
        fails("stale UI URL not an authority") { _ = try remove(stale) }
        check(try Data(contentsOf: stale) == Data("other private track".utf8), "other track unchanged")
        fails("unknown ownership") { _ = try remove(owners: .unknown) }
        fails("wrong owner") { _ = try remove(snapshot: otherID, owners: .verified([otherID])) }
        fails("missing snapshot with stale export") { _ = try remove(stale, snapshot: nil, date: nil, owners: .verified([])) }
        fails("no GPX proof") { _ = try remove(expected: nil) }
        fails("different content") { _ = try remove(expected: Data("different".utf8)) }
        check(try Data(contentsOf: url) == bytes, "mismatch leaves original")
        try bytes.write(to: backup)
        fails("pending backup") { _ = try remove() }
        check(fm.fileExists(atPath: backup.path), "backup not removed")
        try fm.removeItem(at: backup)
        let foreignRow = RideArchiveEntry(dayIdentifier: "synthetic", rideID: otherID, startedAt: start, updatedAt: start, distanceMeters: 0, totalSeconds: 0, ridingSeconds: 0, pausedSeconds: 0, maximumSpeedKmh: 0, ascentMeters: 0, descentMeters: 0, pointCount: 0, gpxFileName: destination.fileName)
        fails("file indexed by another ride") { _ = try remove(rows: [foreignRow]) }
        let currentRow = RideArchiveEntry(dayIdentifier: "synthetic", rideID: rideID, startedAt: start, updatedAt: start, distanceMeters: 0, totalSeconds: 0, ridingSeconds: 0, pausedSeconds: 0, maximumSpeedKmh: 0, ascentMeters: 0, descentMeters: 0, pointCount: 0, gpxFileName: destination.fileName)
        fails("indexed current ride must use archive transaction") { _ = try remove(rows: [currentRow]) }
        check(try remove(url), "exact authorized unindexed current file removed")
        check(!fm.fileExists(atPath: url.path) && fm.fileExists(atPath: stale.path), "only current file gone")
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        let nested = url.appendingPathComponent("private.txt"); try bytes.write(to: nested)
        fails("directory is not GPX") { _ = try remove() }
        check(fm.fileExists(atPath: nested.path), "nested data retained")
        try fm.removeItem(at: url)
        try fm.createSymbolicLink(at: url, withDestinationURL: stale)
        fails("symlink is not GPX") { _ = try remove() }
        check(try Data(contentsOf: stale) == Data("other private track".utf8), "link target retained")
        try fm.removeItem(at: url)
        check(try !remove(snapshot: nil, date: nil, owners: .verified([])), "verified empty owner does not delete")
        print("\(n)/\(n) unindexed reset identity assertions passed (synthetic files)")
    }
}
