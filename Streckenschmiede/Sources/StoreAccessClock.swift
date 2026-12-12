import Foundation

/// Device-local high-water clock, not a server-time or one-person claim.
/// Verified signing dates are time floors, not proof of a live server response.
/// A detected reboot plus wall-clock regression quarantines timed rights until
/// a subsequently observed signature exceeds both the recorded anomaly and the
/// continuing monotonic floor. Re-reading the same cached receipt cannot clear
/// that quarantine. Undetectable reboots/deleted device state still require a
/// server-side freshness/account design for stronger protection.
struct StoreAccessClockRecord: Codable, Equatable {
    let version: Int
    private(set) var highWaterDate: Date
    private(set) var lastUptime: TimeInterval
    private(set) var rollbackBarrier: Date?

    var requiresNewerVerifiedTime: Bool { rollbackBarrier != nil }

    struct Sample {
        let wallDate: Date
        let uptime: TimeInterval
        var isValid: Bool {
            wallDate.timeIntervalSince1970.isFinite && wallDate.timeIntervalSince1970 >= 0 && uptime.isFinite && uptime >= 0
        }
    }

    static func begin(_ sample: Sample) -> Self? {
        guard sample.isValid else { return nil }
        return Self(version: 1, highWaterDate: sample.wallDate, lastUptime: sample.uptime, rollbackBarrier: nil)
    }

    var isValid: Bool {
        version == 1 && highWaterDate.timeIntervalSince1970.isFinite && highWaterDate.timeIntervalSince1970 >= 0 &&
            lastUptime.isFinite && lastUptime >= 0 &&
            (rollbackBarrier.map { $0.timeIntervalSince1970.isFinite &&
                $0.timeIntervalSince1970 >= 0 && $0 <= highWaterDate } ?? true)
    }

    mutating func advance(_ sample: Sample, verifiedSigningDate: Date? = nil) -> Bool {
        guard isValid, sample.isValid else { return false }
        let suspiciousReset = sample.uptime < lastUptime && sample.wallDate < highWaterDate
        let elapsed = sample.uptime >= lastUptime ? sample.uptime - lastUptime : 0
        let monotonic = highWaterDate.addingTimeInterval(elapsed)
        guard monotonic.timeIntervalSince1970.isFinite else { return false }
        let floor = max(highWaterDate, max(monotonic, sample.wallDate))
        let signed = verifiedSigningDate.flatMap { value -> Date? in
            value.timeIntervalSince1970.isFinite && value.timeIntervalSince1970 >= 0 ? value : nil
        }
        if suspiciousReset {
            // The input available while detecting the anomaly may already be
            // cached. It becomes part of the barrier, never its own recovery.
            rollbackBarrier = max(highWaterDate, max(rollbackBarrier ?? highWaterDate, signed ?? highWaterDate))
        } else if let barrier = rollbackBarrier, let signed, signed > barrier, signed >= floor {
            rollbackBarrier = nil
        }
        highWaterDate = max(floor, signed ?? floor)
        lastUptime = sample.uptime
        return true
    }
}
