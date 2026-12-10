import Foundation

/// Stored atomically in the existing profile, not in an independent preference
/// that could diverge from the saved value. Unknown versions fail closed.
struct RiderHealthPrefillState: Codable, Equatable {
    var schemaVersion = 1
    var manualFields: [String] = []
    var readings: [String: RiderHealthReading] = [:]
    var birth: RiderHealthBirthReading?
    // Optional additive v1 field: existing profiles never opt in implicitly.
    var automaticRefreshFields: [String]? = nil
}

struct RiderHealthPersistedMerge {
    let profile: RiderProfile
    let applied: Set<RiderProfileInputField>
}

enum RiderHealthPrefillPersistenceError: LocalizedError {
    case unsupportedSchema, staleSnapshot, invalidProfile, notHealthManaged, unsavedEdits
    var errorDescription: String? {
        switch self {
        case .unsupportedSchema: return "Die gespeicherte Health-Quelleninformation hat eine unbekannte Version. Sie wurde nicht überschrieben."
        case .staleSnapshot: return "Das Fahrerprofil wurde inzwischen geändert. Bitte erneut öffnen."
        case .invalidProfile: return "Das Fahrerprofil ist ungültig und wurde nicht überschrieben."
        case .notHealthManaged: return "Nur ein bestätigter Health-Messwert kann automatisch aktualisiert werden."
        case .unsavedEdits: return "Bitte speichere oder verwerfe deine offenen Eingaben vor der ausdrücklichen Health-Übernahme."
        }
    }
}

enum RiderHealthPrefillPersistence {
    static let healthFields: Set<RiderProfileInputField> = [.weight, .height, .ftp, .restingHeartRate, .birthDate]

    // Birth is a characteristic, not a repeatedly dated measurement. Its
    // existing prefill/explicit edit behavior is unchanged.
    static let refreshableFields: Set<RiderProfileInputField> = [.weight, .height, .ftp, .restingHeartRate]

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
        if let configured = state.automaticRefreshFields {
            let retained = Set(configured).filter { raw in
                guard let f = RiderProfileInputField(rawValue: raw) else { return true }
                return refreshableFields.contains(f) && !manual.contains(raw) && state.readings[raw] != nil
            }
            state.automaticRefreshFields = retained.sorted()
        }
        return state
    }

    /// Read only empty unprotected fields and explicitly selected, verified
    /// Health-managed measurements. Existing/legacy values remain protected.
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
            return value(current, f) == nil ||
                (refreshableFields.contains(f) && state.automaticRefreshFields?.contains(f.rawValue) == true && state.readings[f.rawValue] != nil)
        })
    }

    static func automaticRefreshEnabled(current: RiderProfile, field: RiderProfileInputField, now: Date, today: RiderBirthDate) -> Bool {
        guard refreshableFields.contains(field), let state = try? normalized(current, now: now, today: today) else { return false }
        return state.automaticRefreshFields?.contains(field.rawValue) == true
    }

    /// Explicit per-field opt-in/out, saved by the owning actor atomically with
    /// the profile. A stale baseline or manual/legacy value cannot gain access.
    static func setAutomaticRefresh(expected: RiderProfile, current: RiderProfile,
                                    field: RiderProfileInputField, enabled: Bool,
                                    now: Date, today: RiderBirthDate) throws -> RiderProfile {
        guard expected == current else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
        guard current.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        var state = try normalized(current, now: now, today: today)
        guard refreshableFields.contains(field), state.readings[field.rawValue] != nil,
              !state.manualFields.contains(field.rawValue) else { throw RiderHealthPrefillPersistenceError.notHealthManaged }
        var selected = Set(state.automaticRefreshFields ?? [])
        if enabled { selected.insert(field.rawValue) } else { selected.remove(field.rawValue) }
        state.automaticRefreshFields = selected.sorted()
        var result = current
        result.healthPrefill = state
        return result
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
        // The prefill core only touches empty fields. For previously imported
        // measurements, require explicit opt-in and a strictly newer valid
        // measurement; a same-time correction/conflict is not silently chosen.
        for f in eligible.intersection(refreshableFields) {
            guard state.automaticRefreshFields?.contains(f.rawValue) == true,
                  let prior = state.readings[f.rawValue], let k = kind(f),
                  let next = RiderHealthPrefillCore.latest(k, readings: readings, now: now),
                  next.measuredAt > prior.measuredAt else { continue }
            switch f {
            case .weight: result.weightKg = next.value
            case .height: result.heightCm = next.value
            case .ftp: result.ftpWatts = Int(next.value.rounded())
            case .restingHeartRate:
                let bpm = Int(next.value.rounded())
                guard result.maximumHeartRate.map({ bpm < $0 }) ?? true else { continue }
                result.restingHeartRate = bpm
            default: continue
            }
            state.readings[f.rawValue] = next
            applied.insert(f)
        }
        // No real reading => no automatic disk modification or fabricated source.
        guard !applied.isEmpty else { return RiderHealthPersistedMerge(profile: current, applied: []) }
        result.healthPrefill = state
        guard result.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        return RiderHealthPersistedMerge(profile: result, applied: applied)
    }

    /// Explicit, field-selected import. The caller first previews this result
    /// on the saved baseline without writing, then calls it again with the
    /// user's confirmed fields and the current disk snapshot. It intentionally
    /// does not use the empty-only prefill gate: selected valid measurements
    /// may replace saved manual values. Missing/ambiguous results never clear
    /// an existing value or its provenance. No write or authorization here.
    static func explicitImport(expected: RiderProfile, current: RiderProfile,
                               transient: Set<RiderProfileInputField>, selected: Set<RiderProfileInputField>,
                               readings: [RiderHealthReading], birth: RiderHealthBirthReading?,
                               now: Date, today: RiderBirthDate) throws -> RiderHealthPersistedMerge {
        guard expected == current else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
        guard transient.isEmpty else { throw RiderHealthPrefillPersistenceError.unsavedEdits }
        guard current.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        var state = try normalized(current, now: now, today: today)
        guard now.timeIntervalSinceReferenceDate.isFinite, today.dateUTC != nil else {
            return RiderHealthPersistedMerge(profile: current, applied: [])
        }
        var result = current
        var applied = Set<RiderProfileInputField>()
        for f in selected.intersection(healthFields) {
            if f == .birthDate {
                guard let b = birth, b.retrievedAt.timeIntervalSinceReferenceDate.isFinite,
                      b.retrievedAt <= now, b.date.isValid(on: today) else { continue }
                if let prior = state.birth, b.retrievedAt < prior.retrievedAt { continue }
                result.birthDate = b.date
                result.birthYear = b.date.year
                state.birth = b
            } else {
                guard let k = kind(f), let r = RiderHealthPrefillCore.latest(k, readings: readings, now: now) else { continue }
                // Do not downgrade known, newer Health provenance merely
                // because a previous sample is temporarily inaccessible.
                if let prior = state.readings[f.rawValue], r.measuredAt < prior.measuredAt { continue }
                switch f {
                case .weight: result.weightKg = r.value
                case .height: result.heightCm = r.value
                case .ftp: result.ftpWatts = Int(r.value.rounded())
                case .restingHeartRate:
                    let bpm = Int(r.value.rounded())
                    guard result.maximumHeartRate.map({ bpm < $0 }) ?? true else { continue }
                    result.restingHeartRate = bpm
                default: continue
                }
                state.readings[f.rawValue] = r
            }
            state.manualFields.removeAll { $0 == f.rawValue }
            applied.insert(f)
        }
        guard !applied.isEmpty else { return RiderHealthPersistedMerge(profile: current, applied: []) }
        result.healthPrefill = state
        guard result.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        // Explicit one-time import never implicitly opts a new field into
        // recurring updates; existing, valid per-field opt-ins are retained.
        return RiderHealthPersistedMerge(profile: result, applied: applied)
    }

    /// Called on explicit successful profile save. A touched field is manual,
    /// including a blank or a value identical to the former Health measurement.
    /// Changed values are protected even if an input event was missed.
    static func confirmedBirthDate(expected: RiderProfile, current: RiderProfile,
                                   date: RiderBirthDate?, now: Date, today: RiderBirthDate) throws -> RiderProfile {
        guard expected == current else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
        try RiderProfileInputCore.validateBirth(date: date, legacyYear: date?.year, today: today)
        var edited = current
        edited.birthDate = date
        edited.birthYear = date?.year
        // Only the confirmed birth date is saved. Unrelated unsaved editor
        // fields must never leak into a date-only disk transaction.
        return try manualSave(expected: expected, current: current, edited: edited,
                              touched: [.birthDate], now: now, today: today)
    }

    static func manualSave(expected: RiderProfile, current: RiderProfile, edited: RiderProfile,
                           touched: Set<RiderProfileInputField>, now: Date, today: RiderBirthDate) throws -> RiderProfile {
        guard expected == current else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
        guard edited.isValid else { throw RiderHealthPrefillPersistenceError.invalidProfile }
        var state = try normalized(current, now: now, today: today)
        var manual = Set(state.manualFields)
        for f in healthFields where touched.contains(f) || differs(current, edited, f) {
            manual.insert(f.rawValue)
            erase(f, in: &state)
            state.automaticRefreshFields?.removeAll { $0 == f.rawValue }
        }
        state.manualFields = manual.sorted()
        var result = edited
        result.healthPrefill = current.healthPrefill != nil || !manual.isEmpty ? state : nil
        return result
    }
}
