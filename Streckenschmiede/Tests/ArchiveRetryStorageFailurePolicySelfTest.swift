import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@main enum StorageFailureSelfTest {
    static func main() {
        var n = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); n += 1 }
        func posix(_ code: Int32) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        func cocoa(_ code: Int, underlying: NSError? = nil) -> NSError {
            NSError(domain: NSCocoaErrorDomain, code: code, userInfo: underlying.map { [NSUnderlyingErrorKey: $0] } ?? [:])
        }
        func wrapped(_ domain: String, _ code: Int, _ inner: NSError) -> NSError {
            NSError(domain: domain, code: code, userInfo: [NSUnderlyingErrorKey: inner])
        }
        let allow = ArchiveRetryStorageFailurePolicy.allowsAutomaticRetry
        for code in [ENOSPC, EDQUOT, EAGAIN, EINTR, EBUSY] { check(allow(posix(code)), "typed temporary failure") }
        for code in [EACCES, EPERM, EIO, EROFS, ENOENT, EISDIR, ELOOP, EINVAL] { check(!allow(posix(code)), "not a proven temporary failure") }
        check(allow(cocoa(NSFileWriteOutOfSpaceError)), "Cocoa storage full")
        check(allow(cocoa(NSFileWriteUnknownError, underlying: posix(ENOSPC))), "typed underlying storage full")
        check(allow(wrapped("BikeXercise.SessionArchive", 2, posix(ENOSPC))), "durable snapshot wrapper")
        check(!allow(wrapped("BikeXercise.SessionArchive", 1, posix(ENOSPC))), "identity failure never retries")
        check(!allow(wrapped("BikeXercise.RideArchiveIdentity", 1, posix(ENOSPC))), "GPX identity never retries")
        check(!allow(cocoa(NSFileWriteNoPermissionError, underlying: posix(ENOSPC))), "permission conflict takes precedence")
        check(!allow(cocoa(NSFileWriteUnknownError)), "unknown error is not transient")
        check(!allow(NSError(domain: "fixture", code: 640)), "numeric code alone is not evidence")
        check(!allow(nil), "missing underlying error")
        var deep = posix(ENOSPC)
        for _ in 0..<4 { deep = cocoa(NSFileWriteUnknownError, underlying: deep) }
        check(!allow(deep), "bounded unwrap")
        print("\(n)/\(n) typed retry classification assertions passed")
    }
}
