import Foundation

@main struct RiderHealthExplicitImportSelfTest {
    static func main() throws {
        let now = Date()
        let today = RiderBirthDate.localDay(now)
        let sampleDate = now.addingTimeInterval(-60)
        func reading(_ kind: RiderHealthReading.Kind, _ value: Double, _ date: Date? = nil) -> RiderHealthReading {
            .init(kind: kind, value: value, measuredAt: date ?? sampleDate, sourceBundleID: "test.synthetic", sourceName: "Synthetic")
        }
        let birth = RiderHealthBirthReading(date: .init(year: 1992, month: 2, day: 29), retrievedAt: now)
        let fields: [RiderProfileInputField] = [.weight, .height, .ftp, .restingHeartRate, .birthDate]
        let samples = [reading(.weightKg,75.5), reading(.heightCm,180), reading(.cyclingFTPWatts,220.3), reading(.restingBPM,61.4)]
        var manual = RiderProfile()
        manual.name = "Synthetic profile"
        manual.weightKg = 82
        manual.heightCm = 177
        manual.ftpWatts = 300
        manual.restingHeartRate = 55
        manual.maximumHeartRate = 180
        manual.equipmentKg = 2
        manual.birthYear = 1985
        let blank = RiderProfile()
        let baseline = try RiderHealthPrefillPersistence.manualSave(expected: blank, current: blank, edited: manual, touched: Set(fields), now: now, today: today)
        var assertions = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); assertions += 1 }
        func importSelected(_ selected: Set<RiderProfileInputField>, _ readings: [RiderHealthReading], _ birthValue: RiderHealthBirthReading?, current: RiderProfile? = nil) throws -> RiderHealthPersistedMerge {
            let p = current ?? baseline
            return try RiderHealthPrefillPersistence.explicitImport(expected:p,current:p,transient:[],selected:selected,readings:readings,birth:birthValue,now:now,today:today)
        }
        // Every selection x every availability combination, including existing
        // manual values, legacy birth year and all absent/denied readings.
        for mask in 0..<32 {
            let selected = Set(fields.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
            for available in 0..<32 {
                let availableFields = Set(fields.enumerated().filter { available & (1 << $0.offset) != 0 }.map(\.element))
                let readings = samples.enumerated().filter { available & (1 << $0.offset) != 0 }.map(\.element)
                let m = try importSelected(selected,readings,availableFields.contains(.birthDate) ? birth : nil)
                let applied = selected.intersection(availableFields)
                let p = m.profile
                check(m.applied == applied,"selected and available only")
                check(p.weightKg == (applied.contains(.weight) ? 75.5 : 82),"weight")
                check(p.heightCm == (applied.contains(.height) ? 180 : 177),"height")
                check(p.ftpWatts == (applied.contains(.ftp) ? 220 : 300),"FTP raw rounding")
                check(p.restingHeartRate == (applied.contains(.restingHeartRate) ? 61 : 55),"rest")
                check(p.birthYear == (applied.contains(.birthDate) ? 1992 : 1985) && p.birthDate == (applied.contains(.birthDate) ? birth.date : nil),"legacy year preserved unless selected")
                check(p.name == manual.name && p.maximumHeartRate == manual.maximumHeartRate && p.equipmentKg == manual.equipmentKg,"unrelated fields")
                check(p.healthPrefill?.automaticRefreshFields == nil,"one-time import does not opt in")
                check(Set(p.healthPrefill?.manualFields ?? []) == Set(fields).subtracting(applied).map(\.rawValue).reduce(into:Set<String>()){$0.insert($1)},"only applied fields release manual lock")
                check(try JSONDecoder().decode(RiderProfile.self, from: JSONEncoder().encode(p)) == p,"provenance survives persistence")
                if applied.isEmpty { check(p == baseline,"no eligible measurements => no mutation") }
            }
        }
        check(try importSelected([.weight],[reading(.weightKg,72),reading(.weightKg,74)],nil).profile == baseline,"ambiguous latest")
        check(try importSelected([.weight],[reading(.weightKg,999)],nil).profile == baseline,"invalid measurement")
        check(try importSelected([.weight],[reading(.weightKg,72,now.addingTimeInterval(60))],nil).profile == baseline,"future measurement")
        var lowMax = baseline; lowMax.maximumHeartRate = 60
        check(try importSelected([.restingHeartRate],samples,nil,current:lowMax).profile == lowMax,"conflicting maximum remains protected")
        let imported = try importSelected(Set(fields),samples,birth).profile
        check(imported.resolvedMass(bikeWeight:10)?.kilograms == 87.5,"new mass on next profile read")
        check(try importSelected([.weight],[reading(.weightKg,80,now.addingTimeInterval(-1000))],nil,current:imported).profile == imported,"no downgrade of known Health value")
        let optIn = try RiderHealthPrefillPersistence.setAutomaticRefresh(expected:imported,current:imported,field:.weight,enabled:true,now:now,today:today)
        check(RiderHealthPrefillPersistence.automaticRefreshEnabled(current:optIn,field:.weight,now:now,today:today),"optional subsequent Health following")
        let updated = try RiderHealthPrefillPersistence.merge(expected:optIn,current:optIn,transient:[],readings:[reading(.weightKg,74.5,now.addingTimeInterval(-1))],birth:nil,now:now,today:today)
        check(updated.profile.weightKg == 74.5,"explicit Health following uses newer measurement")
        do { _ = try RiderHealthPrefillPersistence.explicitImport(expected:baseline,current:imported,transient:[],selected:[.weight],readings:samples,birth:birth,now:now,today:today); preconditionFailure("stale preview") } catch RiderHealthPrefillPersistenceError.staleSnapshot { assertions += 1 }
        do { _ = try RiderHealthPrefillPersistence.explicitImport(expected:baseline,current:baseline,transient:[.weight],selected:[.weight],readings:samples,birth:birth,now:now,today:today); preconditionFailure("unsaved draft overwritten") } catch RiderHealthPrefillPersistenceError.unsavedEdits { assertions += 1 }
        print("\(assertions)/\(assertions) explicit selected Health import assertions passed (1024 selection/availability combinations)")
    }
}
