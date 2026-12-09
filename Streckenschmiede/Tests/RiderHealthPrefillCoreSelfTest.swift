import Foundation

@main struct RiderHealthPrefillCoreSelfTest {
    static func main() throws {
        var count = 0
        func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let today = RiderBirthDate(year: 2026, month: 12, day: 9)
        func r(_ kind: RiderHealthReading.Kind, _ value: Double, _ offset: Double = -10, _ source: String = "test.health", _ name: String = "Fixture") -> RiderHealthReading {
            RiderHealthReading(kind: kind, value: value, measuredAt: now.addingTimeInterval(offset), sourceBundleID: source, sourceName: name)
        }
        let weight = r(.weightKg, 75.5)
        let height = r(.heightCm, 180)
        let ftp = r(.cyclingFTPWatts, 220.4)
        let rest = r(.restingBPM, 60.6)
        let birth = RiderHealthBirthReading(date: RiderBirthDate(year: 1992, month: 2, day: 29), retrievedAt: now)
        let all = [weight,height,ftp,rest]
        func merge(_ p: RiderProfile = RiderProfile(), _ locked: Set<RiderProfileInputField> = [], _ data: [RiderHealthReading] = all, _ b: RiderHealthBirthReading? = birth) -> RiderHealthPrefillResult {
            RiderHealthPrefillCore.merge(current: p, protectedFields: locked, readings: data, birth: b, now: now, today: today)
        }
        let result = merge()
        check(result.profile.isValid, "filled profile valid")
        check(result.profile.weightKg == 75.5 && result.profile.heightCm == 180, "numeric units")
        check(result.profile.ftpWatts == 220 && result.profile.restingHeartRate == 61, "explicit whole-unit rounding")
        check(result.applied[.ftp] == ftp && result.applied[.restingHeartRate] == rest, "raw provenance retained")
        check(result.profile.birthDate == birth.date && result.profile.birthYear == 1992 && result.appliedBirth == birth, "complete authorized characteristic")
        check(result.profile.maximumHeartRate == nil && result.profile.equipmentKg == nil && result.profile.name.isEmpty, "manual-only fields untouched")
        check(result.profile.totalMass(bikeWeight: 10) == 85.5, "weight participates in next mass resolution")
        let empty = merge(RiderProfile(), [], [], nil)
        check(empty.profile == RiderProfile() && empty.applied.isEmpty && empty.appliedBirth == nil, "missing/denied no invented data")
        var manual = RiderProfile(); manual.weightKg = 82; manual.heightCm = 177; manual.restingHeartRate = 55; manual.ftpWatts = 300; manual.birthYear = 1985; manual.maximumHeartRate = 185; manual.name = "Manual"; manual.equipmentKg = 3
        let manualResult = merge(manual)
        check(manualResult.profile == manual && manualResult.applied.isEmpty && manualResult.appliedBirth == nil, "existing values and legacy year preserved")
        check(merge(RiderProfile(), Set(RiderProfileInputField.allCases)).profile == RiderProfile(), "explicit clears and dirty draft protected")
        for field in [RiderProfileInputField.weight, .height, .ftp, .restingHeartRate, .birthDate] {
            let partial = merge(RiderProfile(), [field])
            check(partial.applied[field] == nil, "locked field never updated")
            check(field != .birthDate || partial.appliedBirth == nil, "locked birth")
        }
        var editedDuringRead = RiderProfile(); editedDuringRead.weightKg = 91
        check(merge(editedDuringRead).profile.weightKg == 91, "current draft not stale pre-request snapshot")
        var maxConflict = RiderProfile(); maxConflict.maximumHeartRate = 60
        check(merge(maxConflict).profile.restingHeartRate == nil, "no resting/max conflict")
        let old = r(.weightKg, 80, -100)
        let invalid = [r(.weightKg, .nan, -1),r(.weightKg, .infinity, -1),r(.weightKg, 251, -1),r(.weightKg, 70, 1),r(.weightKg, 74, -1, "", "Fixture"),r(.weightKg, 74, -1, "test", " ")]
        for bad in invalid { check(RiderHealthPrefillCore.latest(.weightKg, readings: [old,weight,bad], now: now) == weight, "latest valid independent of invalid readings") }
        let conflict = r(.weightKg, 76.0)
        check(RiderHealthPrefillCore.latest(.weightKg, readings: [old,weight,conflict], now: now) == nil, "same-time conflict")
        let same = r(.weightKg, 75.5, -10, "a.source")
        check(RiderHealthPrefillCore.latest(.weightKg, readings: [weight,same], now: now) == same, "deterministic equal provenance")
        check(RiderHealthPrefillCore.latest(.weightKg, readings: [same,weight], now: now) == same, "order independent")
        for (kind,lo,hi) in [(RiderHealthReading.Kind.weightKg,20.0,250.0),(.heightCm,80,250),(.restingBPM,20,220),(.cyclingFTPWatts,1,1500)] {
            for x in [lo,hi,lo-0.01,hi+0.01] {
                check((RiderHealthPrefillCore.latest(kind, readings: [r(kind,x)], now: now) != nil) == (lo...hi).contains(x), "field limits")
            }
        }
        for badDate in [RiderBirthDate(year: 2026, month: 12, day: 10),RiderBirthDate(year: 1991, month: 2, day: 29)] {
            check(merge(RiderProfile(), [], [], RiderHealthBirthReading(date: badDate, retrievedAt: now)).appliedBirth == nil, "invalid/future birth date")
        }
        check(merge(RiderProfile(), [], [], RiderHealthBirthReading(date: birth.date, retrievedAt: now.addingTimeInterval(1))).appliedBirth == nil, "future retrieval timestamp")
        // Every combination of four numeric fields and birth protection, and
        // every subset of query results: partial permission and manual priority.
        let fields: [RiderProfileInputField] = [.weight,.height,.ftp,.restingHeartRate,.birthDate]
        for locks in 0..<32 { for available in 0..<32 {
            let protected = Set(fields.enumerated().filter { (locks & (1 << $0.offset)) != 0 }.map(\.element))
            let samples = all.enumerated().filter { (available & (1 << $0.offset)) != 0 }.map(\.element)
            let got = merge(RiderProfile(),protected,samples,(available & 16) != 0 ? birth : nil)
            for (i,field) in fields.enumerated() {
                let expected = (available & (1 << i)) != 0 && (locks & (1 << i)) == 0
                check((field == .birthDate ? got.appliedBirth != nil : got.applied[field] != nil) == expected, "partial access and protected field combination")
            }
        } }
        print("\(count)/\(count) Rider Health prefill assertions passed")
    }
}
