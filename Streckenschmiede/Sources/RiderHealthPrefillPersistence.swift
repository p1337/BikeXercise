import Foundation

/// Stored atomically in the existing profile, not in an independent preference
/// that could diverge from the saved value. Unknown versions fail closed.
struct RiderHealthPrefillState: Codable, Equatable {
    var schemaVersion = 1
    var manualFields: [String] = []
    var readings: [String: RiderHealthReading] = [:]
    var birth: RiderHealthBirthReading?
}

struct RiderHealthPersistedMerge {
    let profile: RiderProfile
    let applied: Set<RiderProfileInputField>
}

enum RiderHealthPrefillPersistenceError: LocalizedError {
    case unsupportedSchema, staleSnapshot, invalidProfile
    var errorDescription: String? {
        switch self {
        case .unsupportedSchema: return "Die gespeicherte Health-Quelleninformation hat eine unbekannte Version. Sie wurde nicht überschrieben."
        case .staleSnapshot: return "Das Fahrerprofil wurde inzwischen geändert. Bitte erneut öffnen."
        case .invalidProfile: return "Das Fahrerprofil ist ungültig und wurde nicht überschrieben."
        }
    }
}

enum RiderHealthPrefillPersistence {
    static let healthFields: Set<RiderProfileInputField> = [.weight, .height, .ftp, .restingHeartRate, .birthDate]

    private static func kind(_ field: RiderProfileInputField) -> RiderHealthReading.Kind? {
        switch field {
        case .weight: return .weightKg
        case .height: return .heightCm
        case .ftp: return .cyclingFTPWatts
        case .restingHeartRate: return .restingBPM
        default: return nil
        }
    }

    private static func value(_ p: RiderProfile, _ f: RiderProfileInputField) -> Double? {
        switch f {
        case .weight: return p.weightKg
        case .height: return p.heightCm
        case .ftp: return p.ftpWatts.map(Double.init)
        case .restingHeartRate: return p.restingHeartRate.map(Double.init)
        default: return nil
        }
    }

    private static func differs(_ a: RiderProfile, _ b: RiderProfile, _ f: RiderProfileInputField) -> Bool {
        if f == .birthDate { return a.birthDate != b.birthDate || a.birthYear != b.birthYear }
        return value(a, f) != value(b, f)
    }

    private static func erase(_ f: RiderProfileInputField, in state: inout RiderHealthPrefillState) {
        state.readings.removeValue(forKey: f.rawValue)
        if f == .birthDate { state.birth = nil }
    }

    /// Inconsistent legacy/source metadata cannot re-enable an explicitly
    /// cleared or externally edited field. Preserve unknown field identifiers.
    private static func normalized(_ p: RiderProfile, now: Date, today: RiderBirthDate) throws -> RiderHealthPrefillState {
        var state = p.healthPrefill ?? RiderHealthPrefillState()
        guard state.schemaVersion == 1 else { throw RiderHealthPrefillPersistenceError.unsupportedSchema }
        var manual = Set(state.manualFields)
        for f in healthFields {
            if manual.contains(f.rawValue) { erase(f, in: &state); continue }
            if f == .birthDate {
                if let b = state.birth,
                   p.birthDate != b.date || p.birthYear != b.date.year || !b.date.isValid(on: today) || !b.retrievedAt.timeIntervalSinceReferenceDate.isFinite || b.retrievedAt > now {
                    manual.insert(f.rawValue); erase(f, in: &state)
                }
            } else if let r = state.readings[f.rawValue] {
                let expected = (f == .ftp || f == .restingHeartRate) ? r.value.rounded() : r.value
                if r.kind != kind(f) || value(p, f) != expected || RiderHealthPrefillCore.latest(r.kind, readings: [r], now: now) == nil {
                    manual.insert(f.rawValue); erase(f, in: &state)
                }
            }
        }
        state.manualFields = manual.sorted()
        return state
    }

    /// Only fill currently empty, unprotected fields; do not request data for
    /// other fields. Legacy saved non-empty values are implicitly protected.
    static func fieldsToRead(current: RiderProfile, transient: Set<RiderProfileInputField> = [], now: Date, today: RiderBirthDate) throws -> Set<RiderProfileInputField> {
        guard current.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        let state = try normalized(current, now: now, today: today)
        var protected = Set(state.manualFields.compactMap(RiderProfileInputField.init(rawValue:))).union(transient)
        // An unsaved maximum-pulse edit may conflict with a newly imported
        // resting pulse. Wait until the manual edit is saved or discarded.
        if transient.contains(.maximumHeartRate) { protected.insert(.restingHeartRate) }
        return Set(healthFields.filter { f in
            guard !protected.contains(f) else { return false }
            if f == .birthDate { return current.birthDate == nil && current.birthYear == nil }
            return value(current, f) == nil
        })
    }

    /// Only expose provenance that still matches the value in the profile.
    static func sourceReading(current: RiderProfile, field: RiderProfileInputField, now: Date, today: RiderBirthDate) -> RiderHealthReading? {
        guard healthFields.contains(field), field != .birthDate,
              let state = try? normalized(current, now: now, today: today) else { return nil }
        return state.readings[field.rawValue]
    }

    static func sourceBirth(current: RiderProfile, now: Date, today: RiderBirthDate) -> RiderHealthBirthReading? {
        (try? normalized(current, now: now, today: today))?.birth
    }

    /// Called synchronously on the owning actor after a query. `expected` is
    /// the editor's last saved baseline; a newer disk snapshot is never replaced.
    /// Unsaved edits are transient protections, not silently persisted edits.
    static func merge(expected: RiderProfile, current: RiderProfile,
                      transient: Set<RiderProfileInputField>, readings: [RiderHealthReading], birth: RiderHealthBirthReading?,
                      now: Date, today: RiderBirthDate) throws -> RiderHealthPersistedMerge {
        guard expected == current else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
        let eligible = try fieldsToRead(current: current, transient: transient, now: now, today: today)
        var state = try normalized(current, now: now, today: today)
        let merged = RiderHealthPrefillCore.merge(current: current, protectedFields: healthFields.subtracting(eligible),
                                                  readings: readings, birth: birth, now: now, today: today)
        var result = merged.profile
        var applied = Set<RiderProfileInputField>()
        for (f, reading) in merged.applied {
            guard eligible.contains(f) else { continue }
            state.readings[f.rawValue] = reading
            applied.insert(f)
        }
        if let b = merged.appliedBirth { state.birth = b; applied.insert(.birthDate) }
        // No real reading => no automatic disk modification or fabricated source.
        guard !applied.isEmpty else { return RiderHealthPersistedMerge(profile: current, applied: []) }
        result.healthPrefill = state
        guard result.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        return RiderHealthPersistedMerge(profile: result, applied: applied)
    }

    /// Called on explicit successful profile save. A touched field is manual,
    /// including a blank or a value identical to the former Health measurement.
    /// Changed values are protected even if an input event was missed.
    static func manualSave(expected: RiderProfile, current: RiderProfile, edited: RiderProfile,
                           touched: Set<RiderProfileInputField>, now: Date, today: RiderBirthDate) throws -> RiderProfile {
        guard expected == current else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
        guard edited.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        var state = try normalized(current, now: now, today: today)
        var manual = Set(state.manualFields)
        for f in healthFields where touched.contains(f) || differs(current, edited, f) {
            manual.insert(f.rawValue)
            erase(f, in: &state)
        }
        state.manualFields = manual.sorted()
        var result = edited
        result.healthPrefill = current.healthPrefill != nil || !manual.isEmpty ? state : nil
        return result
    }
}
