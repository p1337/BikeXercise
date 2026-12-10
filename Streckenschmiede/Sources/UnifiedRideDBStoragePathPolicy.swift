import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Preparatory path preflight for the existing serialized SQLite owner.
/// Does not create, unlink, change permissions, or read any ride data.
/// Existing sidecars are retained, including any needed for SQLite recovery.
enum UnifiedRideDBStoragePathPolicy {
    enum Failure: Error, Equatable { case invalidDirectory, invalidFile, orphanSidecar, pathEscapesDirectory }
    struct Evidence: Equatable {
        let databaseExists: Bool
        let sidecars: Set<String>
    }
    private static let suffixes = ["-journal", "-wal", "-shm"]

    private static func attributes(_ url: URL, fileManager: FileManager) throws -> [FileAttributeKey: Any]? {
        do { return try fileManager.attributesOfItem(atPath: url.path) }
        catch let e as NSError {
            guard e.domain == NSCocoaErrorDomain,
                  e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError else { throw e }
            return nil
        }
    }

    private static func regularSingleLink(_ url: URL, fileManager: FileManager) throws -> Bool {
        guard let a = try attributes(url, fileManager: fileManager) else { return false }
        guard a[.type] as? FileAttributeType == .typeRegular else { throw Failure.invalidFile }
        // lstat independently rejects symbolic links and hard-linked targets.
        // The serialized app owner is still required: preflight alone does not
        // eliminate time-of-check/time-of-use races with another process.
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_nlink == 1 else {
            throw Failure.invalidFile
        }
        return true
    }

    static func requireRealDirectory(_ directory: URL, fileManager: FileManager = .default) throws {
        // The exact app data root must be a real directory, not a symlink.
        guard directory.isFileURL, let a = try attributes(directory, fileManager: fileManager),
              a[.type] as? FileAttributeType == .typeDirectory else { throw Failure.invalidDirectory }
        var info = stat()
        guard directory.path.withCString({ lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else { throw Failure.invalidDirectory }
    }

    /// SQLite NOFOLLOW rejects symlinks in any path component. Foundation's
    /// URL normalization can remove /private on Darwin, reintroducing /var.
    /// Resolve the existing directory with POSIX realpath, retain its raw path,
    /// and never resolve the database filename itself.
    static func canonicalDirectoryPath(_ root: URL) throws -> String {
        try requireRealDirectory(root)
        var before = stat()
        guard root.path.withCString({ lstat($0, &before) }) == 0,
              (before.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              let resolved = root.path.withCString({ realpath($0, nil) }) else {
            throw Failure.invalidDirectory
        }
        defer { free(resolved) }
        var after = stat()
        guard lstat(resolved, &after) == 0,
              (after.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              before.st_dev == after.st_dev, before.st_ino == after.st_ino else {
            throw Failure.invalidDirectory
        }
        return String(cString: resolved)
    }

    static func verify(root: URL, database: URL, fileManager: FileManager = .default) throws -> Evidence {
        let directory = root.standardizedFileURL
        guard root.isFileURL, database.isFileURL,
              database.standardizedFileURL.deletingLastPathComponent().path == directory.path,
              database.lastPathComponent == "rides.sqlite3" else { throw Failure.pathEscapesDirectory }
        try requireRealDirectory(directory, fileManager: fileManager)
        let dbExists = try regularSingleLink(database, fileManager: fileManager)
        var sidecars = Set<String>()
        for suffix in suffixes {
            let url = directory.appendingPathComponent("rides.sqlite3" + suffix, isDirectory: false)
            if try regularSingleLink(url, fileManager: fileManager) { sidecars.insert(suffix) }
        }
        guard dbExists || sidecars.isEmpty else { throw Failure.orphanSidecar }
        return Evidence(databaseExists: dbExists, sidecars: sidecars)
    }
}
