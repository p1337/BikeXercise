import Foundation

@main enum RiderBirthDateCommitSelfTest {
    static func main() throws {
        var checks = 0
        func check(_ condition: Bool) { precondition(condition); checks += 1 }
        let now = Date(), today = RiderBirthDate.localDay(now)
        let birth = RiderBirthDate(year: 1992, month: 2, day: 29)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bx-birth-\(UUID().uuidString)")
        let file = base.appendingPathComponent("rider-profile-v1.json")
        defer { try? FileManager.default.removeItem(at: base) }
        var original = RiderProfile()
        original.name = "Synthetic profile"
        original.birthYear = 1992
        original.weightKg = 82
        original.heightCm = 177
        original.ftpWatts = 220
        original.equipmentKg = 2
        try RiderProfileStore.save(original, to: file)
        let read = try RiderProfileStore.load(from: file)
        check(read == original && read.birthDate == nil)
        let updated = try RiderHealthPrefillPersistence.confirmedBirthDate(expected: original, current: read,
            date: birth, now: now, today: today)
        try RiderProfileStore.save(updated, to: file)
        let restored = try RiderProfileStore.load(from: file)
        check(restored.birthDate == birth && restored.birthYear == birth.year)
        check(restored == updated)
        check(restored.name == original.name && restored.weightKg == original.weightKg && restored.heightCm == original.heightCm)
        check(restored.ftpWatts == original.ftpWatts && restored.equipmentKg == original.equipmentKg)
        check(restored.healthPrefill?.manualFields.contains(RiderProfileInputField.birthDate.rawValue) == true)
        let fields = try RiderHealthPrefillPersistence.fieldsToRead(current: restored, now: now, today: today)
        check(!fields.contains(.birthDate))
        let staleBytes = try Data(contentsOf: file)
        do {
            _ = try RiderHealthPrefillPersistence.confirmedBirthDate(expected: original, current: restored,
                 date: nil, now: now, today: today)
            fatalError("stale baseline accepted")
        } catch RiderHealthPrefillPersistenceError.staleSnapshot { check(true) }
        check(try Data(contentsOf: file) == staleBytes)
        do {
            _ = try RiderHealthPrefillPersistence.confirmedBirthDate(expected: restored, current: restored,
                 date: RiderBirthDate(year: 1991, month: 2, day: 29), now: now, today: today)
            fatalError("invalid date accepted")
        } catch { check(true) }
        let cleared = try RiderHealthPrefillPersistence.confirmedBirthDate(expected: restored, current: restored,
             date: nil, now: now, today: today)
        try RiderProfileStore.save(cleared, to: file)
        let reread = try RiderProfileStore.load(from: file)
        check(reread.birthDate == nil && reread.birthYear == nil)
        check(reread.weightKg == original.weightKg && reread.name == original.name)
        check(!(try RiderHealthPrefillPersistence.fieldsToRead(current: reread, now: now, today: today)).contains(.birthDate))
        let profileDate = RiderBirthDate(year: 1993, month: 4, day: 5)
        let birthReading = RiderHealthBirthReading(date: profileDate, retrievedAt: now)
        let ignored = try RiderHealthPrefillPersistence.merge(expected: reread, current: reread, transient: [], readings: [],
            birth: birthReading, now: now, today: today)
        check(ignored.profile == reread && ignored.applied.isEmpty)
        let imported = try RiderHealthPrefillPersistence.explicitImport(expected: reread, current: reread, transient: [],
            selected: [.birthDate], readings: [], birth: birthReading, now: now, today: today)
        check(imported.profile.birthDate == profileDate && imported.applied == [.birthDate])
        try RiderProfileStore.save(imported.profile, to: file)
        check(try RiderProfileStore.load(from: file) == imported.profile)
        print("\(checks) birth date confirmation and disk regression assertions passed")
    }
}
