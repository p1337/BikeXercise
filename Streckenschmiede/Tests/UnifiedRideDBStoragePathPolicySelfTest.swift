import Foundation
import SQLite3

@main enum StoragePathSelfTest {
    static func main() throws {
        let fm = FileManager.default
        let temporaryRoot = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: false)
        // Darwin's temporary directory can use the /var -> /private/var OS alias.
        // Resolve only the test directory, not the database filename under test.
        let root = temporaryRoot
        let rootPath = try UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(root)
        defer { try? fm.removeItem(at: root) }
        let db = root.appendingPathComponent("rides.sqlite3")
        let other = root.appendingPathComponent("synthetic-other.sqlite3")
        let journal = root.appendingPathComponent("rides.sqlite3-journal")
        let wal = root.appendingPathComponent("rides.sqlite3-wal")
        let shm = root.appendingPathComponent("rides.sqlite3-shm")
        var count = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); count += 1 }
        func rejected(_ why: String, _ operation: () throws -> Void) {
            do { try operation(); fatalError("must reject: \(why)") } catch { count += 1 }
        }
        func verify() throws -> UnifiedRideDBStoragePathPolicy.Evidence { try UnifiedRideDBStoragePathPolicy.verify(root: root, database: db) }
        func sqlite(_ url: URL, flags: Int32, sql: String) throws {
            var handle: OpaquePointer?
            defer { if let handle { sqlite3_close(handle) } }
            let openStatus = sqlite3_open_v2(rootPath + "/" + url.lastPathComponent, &handle, flags, nil)
            guard openStatus == SQLITE_OK, let h = handle else {
                throw NSError(domain: "fixture.sqlite.open", code: Int(openStatus),
                              userInfo: [NSLocalizedDescriptionKey: "SQLite synthetic open failed for \(url.lastPathComponent), flags \(flags)"])
            }
            let execStatus = sqlite3_exec(h, sql, nil, nil, nil)
            guard execStatus == SQLITE_OK else {
                throw NSError(domain: "fixture.sqlite.exec", code: Int(execStatus),
                              userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(h))])
            }
        }
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        check(try verify() == .init(databaseExists: false, sidecars: []), "new clean database allowed")
        check(try fm.contentsOfDirectory(atPath: root.path).isEmpty, "preflight does not create")
        try Data("orphan".utf8).write(to: journal)
        rejected("orphan journal") { _ = try verify() }
        check(try Data(contentsOf: journal) == Data("orphan".utf8), "orphan retained")
        try fm.removeItem(at: journal)
        try sqlite(other, flags: flags, sql: "CREATE TABLE baseline(x); INSERT INTO baseline VALUES(42);")
        let baseline = try Data(contentsOf: other)
        try fm.createSymbolicLink(at: db, withDestinationURL: other)
        rejected("symlink db") { _ = try verify() }
        check(try Data(contentsOf: other) == baseline, "preflight leaves symlink target unchanged")
        // Demonstrate existing open flags actually follow a symlink on this
        // platform. Only synthetic files are used, not the user's archive.
        do {
            try sqlite(db, flags: flags, sql: "CREATE TABLE unexpected_write(x);")
            check(try Data(contentsOf: other) != baseline, "ordinary SQLite open followed symlink")
        } catch {
            // Some platform VFS implementations may already reject this path.
            check(try Data(contentsOf: other) == baseline, "ordinary SQLite open refused symlink without change")
        }
        let afterProbe = try Data(contentsOf: other)
        rejected("SQLITE_OPEN_NOFOLLOW rejects symbolic DB path") { try sqlite(db, flags: flags | SQLITE_OPEN_NOFOLLOW, sql: "CREATE TABLE forbidden(x);") }
        check(try Data(contentsOf: other) == afterProbe, "nofollow did not write target")
        try fm.removeItem(at: db)
        try fm.linkItem(at: other, to: db)
        rejected("hardlink database") { _ = try verify() }
        try fm.removeItem(at: db)
        try fm.createDirectory(at: db, withIntermediateDirectories: false)
        rejected("directory database") { _ = try verify() }
        try fm.removeItem(at: db)
        try sqlite(db, flags: flags | SQLITE_OPEN_NOFOLLOW, sql: "CREATE TABLE ride(x); INSERT INTO ride VALUES(7);")
        let original = try Data(contentsOf: db)
        check(try verify() == .init(databaseExists: true, sidecars: []), "regular existing database")
        try fm.createSymbolicLink(at: wal, withDestinationURL: other)
        rejected("symlink WAL") { _ = try verify() }
        try fm.removeItem(at: wal)
        try fm.createDirectory(at: shm, withIntermediateDirectories: false)
        rejected("directory SHM") { _ = try verify() }
        try fm.removeItem(at: shm)
        try fm.linkItem(at: other, to: journal)
        rejected("hardlink journal") { _ = try verify() }
        try fm.removeItem(at: journal)
        try Data("synthetic-existing-sidecar".utf8).write(to: journal)
        check(try verify() == .init(databaseExists: true, sidecars: ["-journal"]), "existing regular recovery sidecar retained")
        check(try Data(contentsOf: journal) == Data("synthetic-existing-sidecar".utf8), "journal not touched")
        check(try Data(contentsOf: db) == original, "main database unchanged")
        try fm.removeItem(at: journal)
        let otherDir = root.appendingPathComponent("other", isDirectory: true)
        try fm.createDirectory(at: otherDir, withIntermediateDirectories: false)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: otherDir)
        rejected("canonical path rejects symlink root") { _ = try UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(alias) }
        let child = otherDir.appendingPathComponent("child", isDirectory: true)
        try fm.createDirectory(at: child, withIntermediateDirectories: false)
        let childViaAlias = alias.appendingPathComponent("child", isDirectory: true)
        check(try UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(childViaAlias) == UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(child), "real ancestor alias resolved without changing directory identity")
        rejected("symlink root") { _ = try UnifiedRideDBStoragePathPolicy.verify(root: alias, database: alias.appendingPathComponent("rides.sqlite3")) }
        rejected("escaped database path") { _ = try UnifiedRideDBStoragePathPolicy.verify(root: root, database: otherDir.appendingPathComponent("rides.sqlite3")) }
        rejected("wrong database basename") { _ = try UnifiedRideDBStoragePathPolicy.verify(root: root, database: other) }
        let missing = root.appendingPathComponent("absent", isDirectory: true)
        rejected("missing root") { _ = try UnifiedRideDBStoragePathPolicy.verify(root: missing, database: missing.appendingPathComponent("rides.sqlite3")) }
        rejected("canonical path rejects absent directory") { _ = try UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(missing) }
        check(!fm.fileExists(atPath: missing.path), "missing root remains absent")
        check(try Data(contentsOf: db) == original, "all path tests preserve ordinary DB")
        print("\(count)/\(count) SQLite path preflight assertions passed (synthetic files)")
    }
}
