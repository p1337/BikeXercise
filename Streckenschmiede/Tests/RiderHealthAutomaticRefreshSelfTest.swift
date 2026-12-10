import Foundation

@main struct RiderHealthAutomaticRefreshSelfTest {
    static func main() throws {
        let now = Date()
        let today = RiderBirthDate.localDay(now)
        let old = now.addingTimeInterval(-3600)
        let newer = now.addingTimeInterval(-60)
        func reading(_ kind: RiderHealthReading.Kind, _ value: Double, _ date: Date) -> RiderHealthReading {
            .init(kind: kind, value: value, measuredAt: date, sourceBundleID: "test.synthetic", sourceName: "Synthetic")
        }
        let initial = [reading(.weightKg,75.5,old), reading(.heightCm,180,old), reading(.cyclingFTPWatts,220.3,old), reading(.restingBPM,61.4,old)]
        let fresh = [reading(.weightKg,74.8,newer), reading(.heightCm,181,newer), reading(.cyclingFTPWatts,225.4,newer), reading(.restingBPM,59.8,newer)]
        let birth = RiderHealthBirthReading(date: .init(year:1992,month:2,day:29),retrievedAt:now)
        var count = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); count += 1 }
        func roundTrip(_ p: RiderProfile) throws -> RiderProfile { try JSONDecoder().decode(RiderProfile.self, from: JSONEncoder().encode(p)) }
        func merge(_ p: RiderProfile, _ samples: [RiderHealthReading], touched: Set<RiderProfileInputField> = []) throws -> RiderHealthPersistedMerge {
            try RiderHealthPrefillPersistence.merge(expected: p, current: p, transient:touched, readings:samples,birth:birth,now:now,today:today)
        }
        func select(_ p: RiderProfile, _ f: RiderProfileInputField, _ on: Bool = true) throws -> RiderProfile {
            try RiderHealthPrefillPersistence.setAutomaticRefresh(expected:p,current:p,field:f,enabled:on,now:now,today:today)
        }
        func enabled(_ p:RiderProfile,_ f:RiderProfileInputField) -> Bool {
            RiderHealthPrefillPersistence.automaticRefreshEnabled(current:p,field:f,now:now,today:today)
        }
        func manual(_ p:RiderProfile,_ edited:RiderProfile,_ touched:Set<RiderProfileInputField>) throws -> RiderProfile {
            try RiderHealthPrefillPersistence.manualSave(expected:p,current:p,edited:edited,touched:touched,now:now,today:today)
        }
        let base = try merge(RiderProfile(),initial).profile
        check(base.healthPrefill?.automaticRefreshFields == nil,"default off, including old profile data")
        check(try merge(base,fresh).applied.isEmpty,"no implicit ongoing update")
        let archived = try roundTrip(base)
        check(archived == base,"v1 without new key roundtrip")
        let fields = RiderHealthPrefillPersistence.refreshableFields.sorted{$0.rawValue < $1.rawValue}
        for mask in 0..<(1<<fields.count) {
            let selection = Set(fields.enumerated().filter{mask & (1<<$0.offset) != 0}.map(\.element))
            var p = base
            for f in selection { p = try select(p,f) }
            p = try roundTrip(p)
            check(try RiderHealthPrefillPersistence.fieldsToRead(current:p,now:now,today:today) == selection,"only selected measurements read")
            for f in fields { check(enabled(p,f) == selection.contains(f),"persisted field selection") }
            for touchMask in 0..<(1<<fields.count) {
                let touched = Set(fields.enumerated().filter{touchMask & (1<<$0.offset) != 0}.map(\.element))
                let m = try merge(p,fresh,touched:touched)
                let applied = selection.subtracting(touched)
                check(m.applied == applied,"refresh respects every transient edit combination")
                check(m.profile.weightKg == (applied.contains(.weight) ? 74.8:75.5),"weight")
                check(m.profile.heightCm == (applied.contains(.height) ? 181:180),"height")
                check(m.profile.ftpWatts == (applied.contains(.ftp) ? 225:220),"ftp")
                check(m.profile.restingHeartRate == (applied.contains(.restingHeartRate) ? 60:61),"rest")
                check(m.profile.birthDate == p.birthDate && m.profile.name == p.name && m.profile.equipmentKg == p.equipmentKg,"unrelated fields preserved")
                for f in applied { check(m.profile.healthPrefill?.readings[f.rawValue]?.measuredAt == newer,"raw provenance updated") }
                check(try roundTrip(m.profile) == m.profile,"refresh survives relaunch")
                check(try merge(m.profile,initial,touched:touched).applied.isEmpty,"no downgrade to older sample")
            }
        }
        let p = try select(base,.weight)
        let off = try select(p,.weight,false)
        check(!enabled(off,.weight) && off.weightKg == p.weightKg,"opt out retains current value")
        check(try merge(off,fresh).applied.isEmpty,"opt out persists")
        check(try merge(p,[]).profile == p,"empty/denied read unchanged")
        check(try merge(p,[reading(.weightKg,77,old)]).profile == p,"same time changed value not silently replaced")
        check(try merge(p,[reading(.weightKg,77,newer),reading(.weightKg,78,newer)]).profile == p,"ambiguous latest")
        check(try merge(p,[reading(.weightKg,300,newer)]).profile == p,"out of range")
        check(try merge(p,[reading(.weightKg,75,now.addingTimeInterval(60))]).profile == p,"future")
        var edit = p; edit.weightKg = nil
        let cleared = try manual(p,edit,[.weight])
        check(!enabled(cleared,.weight) && cleared.healthPrefill?.readings["weight"] == nil,"manual clear revokes refresh")
        check(try merge(cleared,fresh).profile == cleared,"manual clear not overwritten")
        let same = try manual(p,p,[.weight]);check(!enabled(same,.weight),"manual identical input revokes refresh")
        var stale = p; stale.weightKg = 82
        let staleMerged = try merge(stale,fresh); check(!enabled(stale,.weight) && staleMerged.profile == stale,"external edit protected")
        var unknown = p; unknown.healthPrefill?.automaticRefreshFields?.append("futureField")
        let preserved = try select(unknown,.height)
        check(preserved.healthPrefill?.automaticRefreshFields?.contains("futureField") == true,"unknown id retained")
        var max = try select(base,.restingHeartRate); max.maximumHeartRate = 65
        check(try merge(max,[reading(.restingBPM,65,newer)]).profile == max,"rounded pulse conflict blocked")
        check(try merge(max,fresh,touched:[.maximumHeartRate]).applied.isEmpty,"unsaved max protects rest")
        let ftp = try select(base,.ftp)
        let sameRounded = try merge(ftp,[reading(.cyclingFTPWatts,220.4,newer)])
        check(sameRounded.applied == [.ftp] && sameRounded.profile.ftpWatts == ftp.ftpWatts,"new measurement even if rounded unchanged")
        check(sameRounded.profile.healthPrefill?.readings["ftp"]?.value == 220.4,"raw value updated")
        let next = try merge(p,fresh).profile
        check(p.resolvedMass(bikeWeight:10)?.kilograms == 85.5 && next.resolvedMass(bikeWeight:10)?.kilograms == 84.8,"mass on next profile read")
        do { _ = try select(base,.birthDate); preconditionFailure("birth characteristic enabled") } catch RiderHealthPrefillPersistenceError.notHealthManaged { count += 1 }
        do { _ = try select(RiderProfile(),.weight); preconditionFailure("empty enabled") } catch RiderHealthPrefillPersistenceError.notHealthManaged { count += 1 }
        do { _ = try select(same,.weight); preconditionFailure("manual enabled") } catch RiderHealthPrefillPersistenceError.notHealthManaged { count += 1 }
        do { _ = try RiderHealthPrefillPersistence.setAutomaticRefresh(expected:base,current:p,field:.weight,enabled:false,now:now,today:today);preconditionFailure("stale baseline") } catch RiderHealthPrefillPersistenceError.staleSnapshot { count += 1 }
        print("\(count)/\(count) rider Health automatic refresh assertions passed")
    }
}
