import Foundation
import SQLite3
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Preparatory path-level guard: SQLITE_OPEN_READONLY alone can create WAL/SHM
/// sidecars. Require a quiescent rollback-format file, with no sidecars. Caller
/// must serialize all database connections/writers for the entire inventory.
/// Never change journal mode, use immutable=1 or skip uncheckpointed WAL data.
enum HealthOriginalInventoryDB {
    enum Failure: Error { case unsupportedOrUnverifiedFile, openFailed }
    static func pending(at url: URL, fileManager: FileManager = .default) throws -> [HealthOriginalRemovalIdentity] {
        let parent = url.deletingLastPathComponent()
        guard url.isFileURL, !url.lastPathComponent.isEmpty,
              url.lastPathComponent != ".", url.lastPathComponent != ".." else {
            throw Failure.unsupportedOrUnverifiedFile
        }
        let canonicalPath = try UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(parent) + "/" + url.lastPathComponent
        for suffix in ["-wal", "-shm", "-journal"] {
            do {
                _ = try fileManager.attributesOfItem(atPath: canonicalPath + suffix)
                throw Failure.unsupportedOrUnverifiedFile
            } catch let error as NSError {
                guard error.domain == NSCocoaErrorDomain,
                      error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError else { throw error }
            }
        }
        let fd = canonicalPath.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
        guard fd >= 0 else { throw Failure.unsupportedOrUnverifiedFile }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_nlink == 1,
              let header = try file.read(upToCount: 100), header.count == 100,
              header.prefix(16) == Data("SQLite format 3\0".utf8), header[18] == 1, header[19] == 1 else {
            throw Failure.unsupportedOrUnverifiedFile
        }
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(canonicalPath, &handle,
                                    SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
        defer { if let handle { sqlite3_close(handle) } }
        guard status == SQLITE_OK, let handle, sqlite3_db_readonly(handle, "main") == 1 else { throw Failure.openFailed }
        var after = stat()
        guard canonicalPath.withCString({ lstat($0, &after) }) == 0,
              (after.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), after.st_nlink == 1,
              info.st_dev == after.st_dev, info.st_ino == after.st_ino else {
            throw Failure.unsupportedOrUnverifiedFile
        }
        return try HealthOriginalSamplesChunkTable.readOnlyPendingRemovalIdentities(handle)
    }
}
