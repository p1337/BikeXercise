import Foundation
import SQLite3
@main enum HealthOriginalInventoryDBSelfTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        var n = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); n += 1 }
        func fails(_ why: String, _ body: () throws -> Void) {
            do { try body() } catch { n += 1; return }; fatalError(why)
        }
        func create(_ url: URL, wal: Bool) throws -> HealthOriginalRemovalIdentity {
            var h: OpaquePointer?
            precondition(sqlite3_open(url.path, &h) == SQLITE_OK)
            guard let h else { fatalError() }; defer { sqlite3_close(h) }
            if wal { precondition(sqlite3_exec(h, "PRAGMA journal_mode=WAL", nil, nil, nil) == SQLITE_OK) }
            let id = HealthOriginalRemovalIdentity(rideID: UUID(), gpxFileName: "Fahrt-synthetic.gpx")
            try HealthOriginalSamplesChunkTable.beginRemoval(h, identity: id)
            return id
        }
        func contents() throws -> [String] { try fm.contentsOfDirectory(atPath: root.path).sorted() }
        let missing = root.appendingPathComponent("missing.sqlite3")
        fails("missing DB") { _ = try HealthOriginalInventoryDB.pending(at: missing) }
        check(try contents().isEmpty, "no new files")
        let valid = root.appendingPathComponent("valid.sqlite3")
        let id = try create(valid, wal: false)
        let validData = try Data(contentsOf: valid), validNames = try contents()
        check(try HealthOriginalInventoryDB.pending(at: valid) == [id], "rollback pending identity")
        check(try Data(contentsOf: valid) == validData && contents() == validNames, "valid DB and directory unchanged")
        let wal = root.appendingPathComponent("wal.sqlite3")
        _ = try create(wal, wal: true)
        let walData = try Data(contentsOf: wal), walNames = try contents()
        check(walData[18] == 2 && walData[19] == 2, "real WAL header")
        fails("WAL guard before sqlite open") { _ = try HealthOriginalInventoryDB.pending(at: wal) }
        check(try Data(contentsOf: wal) == walData && contents() == walNames, "no WAL or SHM created")
        let link = root.appendingPathComponent("alias.sqlite3")
        try fm.createSymbolicLink(at: link, withDestinationURL: valid)
        fails("symlink refused") { _ = try HealthOriginalInventoryDB.pending(at: link) }
        let sidecar = URL(fileURLWithPath: valid.path + "-journal")
        try Data("keep".utf8).write(to: sidecar)
        fails("journal presence refused") { _ = try HealthOriginalInventoryDB.pending(at: valid) }
        check(try Data(contentsOf: sidecar) == Data("keep".utf8), "existing journal unchanged")
        try fm.removeItem(at: sidecar)
        try fm.createSymbolicLink(at: sidecar, withDestinationURL: missing)
        fails("dangling journal symlink refused") { _ = try HealthOriginalInventoryDB.pending(at: valid) }
        let corrupt = root.appendingPathComponent("corrupt.sqlite3")
        try Data(repeating: 0, count: 100).write(to: corrupt)
        fails("invalid SQLite header refused") { _ = try HealthOriginalInventoryDB.pending(at: corrupt) }
        check(try Data(contentsOf: corrupt).count == 100, "corrupt bytes unchanged")
        try fm.removeItem(at: sidecar)
        let hard = root.appendingPathComponent("hard.sqlite3")
        try fm.linkItem(at: valid, to: hard)
        fails("hard-linked database refused") { _ = try HealthOriginalInventoryDB.pending(at: hard) }
        fails("original with multiple links refused") { _ = try HealthOriginalInventoryDB.pending(at: valid) }
        check(try Data(contentsOf: valid) == validData, "hardlink target unchanged")
        try fm.removeItem(at: hard)
        let realParent = root.appendingPathComponent("real", isDirectory: true)
        let realChild = realParent.appendingPathComponent("child", isDirectory: true)
        try fm.createDirectory(at: realChild, withIntermediateDirectories: true)
        let realDB = realChild.appendingPathComponent("valid.sqlite3")
        let childID = try create(realDB, wal: false)
        let parentAlias = root.appendingPathComponent("ancestorAlias", isDirectory: true)
        try fm.createSymbolicLink(at: parentAlias, withDestinationURL: realParent)
        let indirect = parentAlias.appendingPathComponent("child/valid.sqlite3")
        let before = try Data(contentsOf: realDB)
        check(try HealthOriginalInventoryDB.pending(at: indirect) == [childID], "real ancestor alias resolved")
        let rootAlias = root.appendingPathComponent("rootAlias", isDirectory: true)
        try fm.createSymbolicLink(at: rootAlias, withDestinationURL: realChild)
        fails("symlink database directory refused") { _ = try HealthOriginalInventoryDB.pending(at: rootAlias.appendingPathComponent("valid.sqlite3")) }
        check(try Data(contentsOf: realDB) == before && fm.contentsOfDirectory(atPath: realChild.path) == ["valid.sqlite3"], "canonical inventory left bytes and directory unchanged")
        print("\(n)/\(n) read-only database path guard assertions passed (real SQLite)")
    }
}
