import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Positive allowlist only. Ownership, file identity, decoding, permission and
/// unclassified errors never schedule unattended writes. Keep the explicit
/// retry available. The caller must additionally prove the pending owner.
enum ArchiveRetryStorageFailurePolicy {
    static func allowsAutomaticRetry(_ error: Error?) -> Bool {
        guard let error else { return false }
        return classify(error as NSError, depth: 0)
    }

    private static func classify(_ error: NSError, depth: Int) -> Bool {
        guard depth < 4 else { return false }
        if error.domain == NSPOSIXErrorDomain {
            return [ENOSPC, EDQUOT, EAGAIN, EINTR, EBUSY].contains { Int($0) == error.code }
        }
        if error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError { return true }
        let supportedWrapper = (error.domain == NSCocoaErrorDomain &&
            [NSFileWriteUnknownError, NSFileReadUnknownError].contains(error.code)) ||
            (error.domain == "BikeXercise.SessionArchive" && error.code == 2)
        guard supportedWrapper, let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
        return classify(underlying, depth: depth + 1)
    }
}
