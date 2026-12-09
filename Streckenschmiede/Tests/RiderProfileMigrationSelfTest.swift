import Foundation
@main struct RiderProfileMigrationSelfTest {
    static func main() throws {
        var n = 0
        func check(_ ok: Bool, _ label: String) { precondition(ok, label); n += 1 }
        let old = Data(#"{"name":"Test","weightKg":75.5,"heightCm":180,"birthYear":1992,"ftpWatts":220,"restingHeartRate":60,"equipmentKg":2}"#.utf8)
        var p = try JSONDecoder().decode(RiderProfile.self, from: old)
        check(p.birthYear == 1992 && p.birthDate == nil && p.isValid, "legacy year, not invented date")
        check(p.totalMass(bikeWeight: 10) == 87.5, "mass preserved")
        let savedOld = try JSONEncoder().encode(p)
        check(try JSONDecoder().decode(RiderProfile.self, from: savedOld) == p, "legacy roundtrip")
        let dob = RiderBirthDate(year: 1992, month: 6, day: 15)
        try p.setBirthDate(dob)
        check(p.birthDate == dob && p.birthYear == 1992 && p.isValid, "full date explicit")
        let full = try JSONEncoder().encode(p)
        check(try JSONDecoder().decode(RiderProfile.self, from: full) == p, "full date roundtrip")
        check(p.totalMass(bikeWeight: 10) == 87.5, "mass unchanged after date change")
        let before = p
        do { try p.setBirthDate(RiderBirthDate(year: 2001, month: 2, day: 29)); preconditionFailure("bad date accepted") }
        catch { check(p == before, "invalid date never mutates profile") }
        try p.setBirthDate(nil)
        check(p.birthDate == nil && p.birthYear == nil && p.isValid, "explicit clear both")
        check(p.weightKg == 75.5 && p.ftpWatts == 220, "other fields retained")
        var mismatch = before; mismatch.birthYear = 1993
        check(!mismatch.isValid,"mismatched year rejected")
        let noYear = try JSONDecoder().decode(RiderProfile.self, from: Data(#"{"name":"No date"}"#.utf8))
        check(noYear.isValid && noYear.birthDate == nil && noYear.birthYear == nil,"optional date absent")
        let oldBad = try JSONDecoder().decode(RiderProfile.self, from: Data(#"{"name":"Legacy","birthYear":87}"#.utf8))
        check(!oldBad.isValid,"bad old year not silently converted")
        check(p.resolvedMass(bikeWeight: nil)?.usesAssumedBikeWeight == true,"model assumption preserved")
        print("\(n)/\(n) RiderProfile migration and mass assertions passed")
    }
}
