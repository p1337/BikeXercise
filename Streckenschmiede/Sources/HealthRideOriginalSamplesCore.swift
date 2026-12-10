import Foundation

/// Private archival copy of the exact accepted recording samples. Not a raw-fix
/// log, not a reconstruction from GPX, not proof of real bicycle activity.
/// No HealthKit calls. The archive and the positive origin/speed evidence are
/// independent prerequisites for future export.
struct HealthRideOriginalSamples: Codable, Equatable {
    let schemaVersion: Int
    let rideID: UUID
    let startedAt: Date
    let finalizedAt: Date
    let samples: [RideSample]

    init(rideID: UUID, startedAt: Date, finalizedAt: Date, samples: [RideSample]) {
        schemaVersion = 1
        self.rideID = rideID
        self.startedAt = startedAt
        self.finalizedAt = finalizedAt
        self.samples = samples
    }

    private static func finite(_ date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite
    }

    /// Structural checks for preservation, not eligibility. Keep original
    /// finite values, including negative accuracy/speed sentinels. Do not
    /// normalize, sort, trim, interpolate or invent samples.
    var isPreservable: Bool {
        schemaVersion == 1 && Self.finite(startedAt) && Self.finite(finalizedAt)
            && finalizedAt >= startedAt && !samples.isEmpty
            && samples.allSatisfy { s in
                [s.latitude, s.longitude, s.altitude, s.horizontalAccuracy,
                 s.verticalAccuracy, s.speedMetersPerSecond, s.courseDegrees].allSatisfy(\.isFinite)
                && Self.finite(s.timestamp)
                && [s.temperatureCelsius, s.speedAccuracyMetersPerSecond, s.courseAccuracyDegrees]
                    .compactMap { $0 }.allSatisfy(\.isFinite)
            }
    }

    // The existing active snapshot and ride archive encode dates as Unix ms.
    // That conversion is not bit-exact for every Date. Match only that specific
    // roundtrip (no tolerance window); retain the original sidecar unchanged.
    private static func archiveDate(_ date: Date) -> Date? {
        let milliseconds = date.timeIntervalSince1970 * 1000
        guard milliseconds.isFinite else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    func matchesArchiveIdentity(rideID: UUID, start: Date, end: Date) -> Bool {
        guard self.rideID == rideID,
              let a = Self.archiveDate(startedAt), let b = Self.archiveDate(finalizedAt),
              let c = Self.archiveDate(start), let d = Self.archiveDate(end) else { return false }
        return a == c && b == d
    }

    func equivalentAfterSnapshotRoundtrip(to other: Self) throws -> Bool {
        if self == other { return true }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self) == encoder.encode(other)
    }

    /// Only a route *candidate*. A caller must separately establish activity
    /// provenance, full raw-speed evidence, permissions and exact archive identity.
    /// Reject the whole candidate on invalid geometry/time instead of silently
    /// creating false connecting segments. Negative vertical/speed/course
    /// accuracy remains Apple's unavailable sentinel; never turn it into zero.
    func routeCandidate(rideID: UUID, start: Date, end: Date) -> [RideSample]? {
        guard isPreservable, matchesArchiveIdentity(rideID: rideID, start: start, end: end),
              finalizedAt > startedAt, samples.count >= 2 else { return nil }
        var previous: Date?
        for s in samples {
            guard (-90...90).contains(s.latitude), (-180...180).contains(s.longitude),
                  s.horizontalAccuracy >= 0, s.horizontalAccuracy < 40,
                  s.timestamp >= startedAt, s.timestamp <= finalizedAt,
                  previous.map({ s.timestamp > $0 }) ?? true,
                  s.isSimulatedBySoftware != true else { return nil }
            previous = s.timestamp
        }
        return samples
    }
}

