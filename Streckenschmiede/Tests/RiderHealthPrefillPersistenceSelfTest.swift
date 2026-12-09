import Foundation

@main struct RiderHealthPrefillPersistenceSelfTest {
    static func main() throws {
        let today = RiderBirthDate.localDay()
        let now = Date()
        let old = now.addingTimeInterval(-3600)
        let birth = RiderHealthBirthReading(date: RiderBirthDate(year: 1992, month: 2, day: 29), retrievedAt: now)
        func r(_ kind: RiderHealthReading.Kind, _ value: Double, at date: Date? = nil) -> RiderHealthReading {
            RiderHealthReading(kind: kind, value: value, measuredAt: date ?? old, sourceBundleID: "test.synthetic", sourceName: "Synthetic")
        }
        let readings = [r(.weightKg,75.5),r(.heightCm,180),r(.restingBPM,61.4),r(.cyclingFTPWatts,220.3)]
        var count = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); count += 1 }
        func roundTrip(_ p: RiderProfile) throws -> RiderProfile { try JSONDecoder().decode(RiderProfile.self, from: JSONEncoder().encode(p)) }
        func merge(_ p: RiderProfile, transient: Set<RiderProfileInputField> = [], samples: [RiderHealthReading]? = nil, birthReading: RiderHealthBirthReading? = nil) throws -> RiderHealthPersistedMerge {
            try RiderHealthPrefillPersistence.merge(expected: p, current: p, transient: transient, readings: samples ?? readings, birth: birthReading, now: now, today: today)
        }
        func manual(_ p: RiderProfile, _ edit: RiderProfile, _ touched: Set<RiderProfileInputField>) throws -> RiderProfile {
            try RiderHealthPrefillPersistence.manualSave(expected: p, current: p, edited: edit, touched: touched, now: now, today: today)
        }
        let empty = RiderProfile()
        check(try RiderHealthPrefillPersistence.fieldsToRead(current: empty, now: now, today: today).count == 5,"empty fields")
        let all = try merge(empty, birthReading: birth)
        check(all.applied.count == 5,"all permitted fields")
        check(all.profile.weightKg == 75.5 && all.profile.heightCm == 180 && all.profile.ftpWatts == 220 && all.profile.restingHeartRate == 61,"actual values and rounding")
        check(all.profile.maximumHeartRate == nil && all.profile.name.isEmpty && all.profile.equipmentKg == nil,"do not invent manual fields")
        check(all.profile.healthPrefill?.readings["restingHeartRate"]?.value == 61.4,"raw provenance")
        check(all.profile.healthPrefill?.birth == birth,"birth read date")
        check(try roundTrip(all.profile) == all.profile,"atomic payload round trip")
        check(try merge(all.profile, birthReading: birth).applied.isEmpty,"no overwrite of nonempty values")
        check(try merge(empty,samples:[]).profile == empty,"no results no disk change")
        let legacy = try JSONDecoder().decode(RiderProfile.self,from: Data(#"{"name":"Synthetic","birthYear":1985,"weightKg":82}"#.utf8))
        let legacyMerged = try merge(legacy,birthReading:birth)
        check(legacyMerged.profile.birthYear == 1985 && legacyMerged.profile.birthDate == nil && legacyMerged.profile.weightKg == 82,"legacy manual values")
        // Exhaustively verify every combination of fields manually touched during an async query.
        let f = Array(RiderHealthPrefillPersistence.healthFields).sorted { $0.rawValue < $1.rawValue }
        for mask in 0..<(1 << f.count) {
            let touched = Set(f.enumerated().filter { (mask & (1 << $0.offset)) != 0 }.map { $0.element })
            let pending = try merge(empty,transient:touched,birthReading:birth)
            check(pending.applied == Set(f).subtracting(touched),"transient edit protection")
            check(pending.profile.healthPrefill?.manualFields.isEmpty ?? true,"unsaved touches not persisted")
            let saved = try manual(empty,empty,touched)
            let restored = try roundTrip(saved)
            check(try merge(restored,birthReading:birth).applied == Set(f).subtracting(touched),"explicit blank persisted across restart")
        }
        var edit = all.profile; edit.weightKg = nil; try edit.setBirthDate(nil)
        let cleared = try manual(all.profile,edit,[.weight,.birthDate])
        check(cleared.healthPrefill?.readings["weight"] == nil && cleared.healthPrefill?.birth == nil,"clear provenance")
        check(cleared.healthPrefill?.manualFields == ["birthDate","weight"],"manual clear protection")
        check(try merge(roundTrip(cleared),birthReading:birth).applied.isEmpty,"cleared values never refill")
        let same = try manual(all.profile,all.profile,[.ftp])
        check(same.healthPrefill?.manualFields.contains("ftp") == true && same.healthPrefill?.readings["ftp"] == nil,"same-value explicit manual override")
        var externallyEdited = all.profile; externallyEdited.weightKg = nil
        check(try !RiderHealthPrefillPersistence.fieldsToRead(current:externallyEdited,now:now,today:today).contains(.weight),"stale provenance protects an external clear")
        var malformed = all.profile; malformed.healthPrefill?.readings["weight"] = r(.heightCm,75.5); malformed.weightKg = nil
        check(try !RiderHealthPrefillPersistence.fieldsToRead(current:malformed,now:now,today:today).contains(.weight),"mismatched type fails closed")
        var future = empty; future.healthPrefill = RiderHealthPrefillState(schemaVersion:2)
        do { _ = try merge(future); preconditionFailure("accepted unknown schema") } catch RiderHealthPrefillPersistenceError.unsupportedSchema { count += 1 }
        do { _ = try RiderHealthPrefillPersistence.merge(expected:empty,current:all.profile,transient:[],readings:readings,birth:birth,now:now,today:today); preconditionFailure("stale merge") } catch RiderHealthPrefillPersistenceError.staleSnapshot { count += 1 }
        do { _ = try RiderHealthPrefillPersistence.manualSave(expected:empty,current:all.profile,edited:empty,touched:[],now:now,today:today); preconditionFailure("stale save") } catch RiderHealthPrefillPersistenceError.staleSnapshot { count += 1 }
        let conflict = try merge(empty,samples:[r(.weightKg,75),r(.weightKg,80)])
        check(conflict.applied.isEmpty && conflict.profile == empty,"ambiguous same-time data")
        let maxEdited = try merge(empty, transient: [.maximumHeartRate], birthReading: birth)
        check(!maxEdited.applied.contains(.restingHeartRate) && maxEdited.applied.count == 4,"unsaved max-pulse edit protects resting pulse")
        check(RiderHealthPrefillPersistence.sourceReading(current:all.profile,field:.weight,now:now,today:today)?.value == 75.5,"verified source visible")
        check(RiderHealthPrefillPersistence.sourceReading(current:externallyEdited,field:.weight,now:now,today:today) == nil,"stale source not shown")
        check(RiderHealthPrefillPersistence.sourceReading(current:same,field:.ftp,now:now,today:today) == nil,"manual source not shown")
        check(RiderHealthPrefillPersistence.sourceBirth(current:all.profile,now:now,today:today) == birth,"birth retrieval source")
        check(RiderHealthPrefillPersistence.sourceBirth(current:cleared,now:now,today:today) == nil,"cleared birth source")
        let futureSample = try merge(empty,samples:[r(.weightKg,75,at:now.addingTimeInterval(1)),r(.weightKg,70)])
        check(futureSample.profile.weightKg == 70,"invalid future measurement does not win")
        print("\(count)/\(count) rider Health provenance persistence assertions passed")
    }
}
