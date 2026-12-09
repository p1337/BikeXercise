import Foundation

/// Values in the units of the existing RiderProfile. Only actual successful
/// HealthKit query results may be supplied. An empty result is not a read grant.
struct RiderHealthReading: Codable, Equatable {
    enum Kind: String, CaseIterable, Codable { case weightKg, heightCm, restingBPM, cyclingFTPWatts }
    let kind: Kind
    let value: Double
    let measuredAt: Date
    let sourceBundleID: String
    let sourceName: String
}

/// A characteristic has no measurement date. The time below is the time of
/// the successful read, and must be displayed as such, not as a sample date.
struct RiderHealthBirthReading: Codable, Equatable {
    let date: RiderBirthDate
    let retrievedAt: Date
}

struct RiderHealthPrefillResult {
    let profile: RiderProfile
    let applied: [RiderProfileInputField: RiderHealthReading]
    let appliedBirth: RiderHealthBirthReading?
}

enum RiderHealthPrefillCore {
    private static func valid(_ r: RiderHealthReading, now: Date) -> Bool {
        guard r.value.isFinite, r.measuredAt.timeIntervalSinceReferenceDate.isFinite,
              r.measuredAt <= now,
              !r.sourceBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !r.sourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch r.kind {
        case .weightKg: return (20...250).contains(r.value)
        case .heightCm: return (80...250).contains(r.value)
        case .restingBPM: return (20...220).contains(r.value)
        case .cyclingFTPWatts: return (1...1500).contains(r.value)
        }
    }

    /// Same-time conflicting readings are ambiguous, not an arbitrary winner.
    /// A valid older measurement is used only if newer readings are invalid,
    /// not if two valid latest readings disagree.
    static func latest(_ kind: RiderHealthReading.Kind, readings: [RiderHealthReading], now: Date) -> RiderHealthReading? {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return nil }
        let validReadings = readings.filter { $0.kind == kind && valid($0, now: now) }
        guard let date = validReadings.map(\.measuredAt).max() else { return nil }
        let newest = validReadings.filter { $0.measuredAt == date }
        guard let first = newest.first, newest.allSatisfy({ $0.value == first.value }) else { return nil }
        // Same value/time is not a measurement conflict; choose a reproducible provenance.
        return newest.sorted { lhs, rhs in
            if lhs.sourceBundleID != rhs.sourceBundleID { return lhs.sourceBundleID < rhs.sourceBundleID }
            return lhs.sourceName < rhs.sourceName
        }.first
    }

    /// Called against the CURRENT draft after the async request returns. The
    /// caller must include unsaved edits and explicit clears in protectedFields.
    /// Persist manual field protection in the adapter before supporting relaunch.
    /// This does not save profiles, change a running ride, or request permission.
    static func merge(current: RiderProfile, protectedFields: Set<RiderProfileInputField>,
                      readings: [RiderHealthReading], birth: RiderHealthBirthReading?,
                      now: Date, today: RiderBirthDate) -> RiderHealthPrefillResult {
        var profile = current
        var applied: [RiderProfileInputField: RiderHealthReading] = [:]
        var appliedBirth: RiderHealthBirthReading?
        guard now.timeIntervalSinceReferenceDate.isFinite, today.dateUTC != nil else {
            return RiderHealthPrefillResult(profile: current, applied: [:], appliedBirth: nil)
        }
        if profile.weightKg == nil, !protectedFields.contains(.weight),
           let r = latest(.weightKg, readings: readings, now: now) {
            profile.weightKg = r.value; applied[.weight] = r
        }
        if profile.heightCm == nil, !protectedFields.contains(.height),
           let r = latest(.heightCm, readings: readings, now: now) {
            profile.heightCm = r.value; applied[.height] = r
        }
        if profile.ftpWatts == nil, !protectedFields.contains(.ftp),
           let r = latest(.cyclingFTPWatts, readings: readings, now: now) {
            // Profile fields are whole numbers; preserve the raw value in provenance.
            profile.ftpWatts = Int(r.value.rounded()); applied[.ftp] = r
        }
        if profile.restingHeartRate == nil, !protectedFields.contains(.restingHeartRate),
           let r = latest(.restingBPM, readings: readings, now: now) {
            let resting = Int(r.value.rounded())
            if profile.maximumHeartRate.map({ resting < $0 }) ?? true {
                profile.restingHeartRate = resting; applied[.restingHeartRate] = r
            }
        }
        // Never invent a date from a legacy year or override that manually saved year.
        if profile.birthDate == nil, profile.birthYear == nil, !protectedFields.contains(.birthDate),
           let b = birth, b.retrievedAt.timeIntervalSinceReferenceDate.isFinite,
           b.retrievedAt <= now, b.date.isValid(on: today) {
            profile.birthDate = b.date; profile.birthYear = b.date.year; appliedBirth = b
        }
        // Name, equipment and maximumHeartRate are intentionally untouched.
        return RiderHealthPrefillResult(profile: profile, applied: applied, appliedBirth: appliedBirth)
    }
}
