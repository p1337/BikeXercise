import Foundation
#if canImport(Darwin)
import Darwin
import CryptoKit
#elseif canImport(Glibc) && BX_FINGERPRINT_LINUX_SELFTEST
import Glibc
import COpenSSL
#endif

/// Durable local proof of the GPX bytes observed before a user-authorized
/// removal. Old path-only intents decode without this proof and cannot move
/// an unexplained backup. This is not a signature or evidence of real activity.
struct HealthOriginalGPXFingerprint: Codable, Equatable {
    enum Kind: String, Codable { case present, absent }
    enum Failure: Error { case unverifiedFile, sizeLimit, readChanged }
    let kind: Kind
    let byteCount: Int?
    let sha256: Data?
    static let maximumBytes = 64 * 1024 * 1024
    static let absent = Self(kind: .absent, byteCount: nil, sha256: nil)

    var isValid: Bool {
        switch kind {
        case .absent: return byteCount == nil && sha256 == nil
        case .present: return byteCount.map { (1...Self.maximumBytes).contains($0) } == true && sha256?.count == 32
        }
    }

    /// Caller must serialize filesystem operations with the existing ride
    /// owner. An inaccessible or changed file is not evidence of absence.
    /// A single-link regular file, bounded bytes and stable inode are required.
    static func capture(_ url: URL) throws -> Self {
        guard url.isFileURL, !url.lastPathComponent.isEmpty,
              url.lastPathComponent != ".", url.lastPathComponent != ".." else { throw Failure.unverifiedFile }
        let parent = url.deletingLastPathComponent()
        let root = try UnifiedRideDBStoragePathPolicy.canonicalDirectoryPath(parent)
        let parentFD = root.withCString { open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW) }
        guard parentFD >= 0 else { throw Failure.unverifiedFile }
        defer { _ = close(parentFD) }
        let name = url.lastPathComponent
        let fd = name.withCString { openat(parentFD, $0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
        if fd < 0 {
            let code = errno
            guard code == ENOENT else { throw Failure.unverifiedFile }
            // No symlink, including a dangling one, can count as absence.
            var entry = stat()
            let check = name.withCString { fstatat(parentFD, $0, &entry, AT_SYMLINK_NOFOLLOW) }
            guard check != 0, errno == ENOENT else { throw Failure.unverifiedFile }
            return .absent
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var before = stat()
        guard fstat(fd, &before) == 0, (before.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), before.st_nlink == 1 else {
            throw Failure.unverifiedFile
        }
        guard before.st_size > 0, before.st_size <= maximumBytes else { throw Failure.sizeLimit }
        let size = Int(before.st_size)
        #if canImport(Darwin)
        var hasher = SHA256()
        #elseif canImport(Glibc) && BX_FINGERPRINT_LINUX_SELFTEST
        var hasher = SHA256_CTX()
        guard SHA256_Init(&hasher) == 1 else { throw Failure.readChanged }
        #endif
        var count = 0
        while count < size {
            guard let chunk = try file.read(upToCount: min(size - count, 64 * 1024)), !chunk.isEmpty else { throw Failure.readChanged }
            #if canImport(Darwin)
            hasher.update(data: chunk)
            #elseif canImport(Glibc) && BX_FINGERPRINT_LINUX_SELFTEST
            guard chunk.withUnsafeBytes({ SHA256_Update(&hasher, $0.baseAddress, $0.count) }) == 1 else { throw Failure.readChanged }
            #endif
            count += chunk.count
        }
        guard (try file.read(upToCount: 1))?.isEmpty ?? true else { throw Failure.readChanged }
        var after = stat(), path = stat()
        guard fstat(fd, &after) == 0,
              name.withCString({ fstatat(parentFD, $0, &path, AT_SYMLINK_NOFOLLOW) }) == 0,
              sameFile(before, after), sameFile(after, path) else { throw Failure.readChanged }
        #if canImport(Darwin)
        let digest = Data(hasher.finalize())
        #elseif canImport(Glibc) && BX_FINGERPRINT_LINUX_SELFTEST
        var result = [UInt8](repeating: 0, count: 32)
        guard result.withUnsafeMutableBufferPointer({ SHA256_Final($0.baseAddress, &hasher) }) == 1 else { throw Failure.readChanged }
        let digest = Data(result)
        #endif
        return Self(kind: .present, byteCount: size, sha256: digest)
    }

    private static func sameFile(_ a: stat, _ b: stat) -> Bool {
        guard a.st_dev == b.st_dev, a.st_ino == b.st_ino, a.st_size == b.st_size,
              a.st_nlink == 1, b.st_nlink == 1, (b.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return false }
        #if canImport(Darwin)
        return a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec
            && a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
        #else
        return a.st_mtim.tv_sec == b.st_mtim.tv_sec && a.st_mtim.tv_nsec == b.st_mtim.tv_nsec
            && a.st_ctim.tv_sec == b.st_ctim.tv_sec && a.st_ctim.tv_nsec == b.st_ctim.tv_nsec
        #endif
    }

    func matches(_ url: URL) -> Bool { isValid && (try? Self.capture(url)) == self }
}
