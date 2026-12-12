import Foundation
@main struct RiderHealthProfileDiskSelfTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bx-profile-fixture-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("rider-profile-v1.json")
        let now = Date(), today = RiderBirthDate.localDay()
        let readings = [RiderHealthReading(kind:.weightKg,value:75.5,measuredAt:now,sourceBundleID:"test.fixture",sourceName:"Synthetic")]
        var n=0
        func check(_ ok: Bool, _ why: String) { precondition(ok,why); n+=1 }
        let p = try RiderProfileStore.load(from:url)
        check(p == RiderProfile(),"empty file")
        let merged = try RiderHealthPrefillPersistence.merge(expected:p,current:p,transient:[],readings:readings,birth:nil,now:now,today:today)
        try RiderProfileStore.save(merged.profile,to:url)
        let saved = try RiderProfileStore.load(from:url)
        check(saved == merged.profile && saved.healthPrefill?.readings["weight"] == readings[0],"saved profile and source")
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS)
        check(try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true,
              "profile with Health provenance is excluded from backup after save")
        let legacyBytes = try Data(contentsOf: url)
        var legacyURL = url
        var legacyValues = URLResourceValues()
        legacyValues.isExcludedFromBackup = false
        try legacyURL.setResourceValues(legacyValues)
        check(try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true,
              "legacy fixture actually has no backup exclusion")
        let protectedLegacy = try RiderProfileStore.load(from: url)
        let protectedLegacyBytes = try Data(contentsOf: url)
        check(protectedLegacy == saved && protectedLegacyBytes == legacyBytes,
              "protecting an existing profile preserves exact original bytes and values")
        check(try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true,
              "loading an existing profile repairs its backup exclusion")
        #endif
        check(saved.totalMass(bikeWeight:10) == 85.5,"mass uses saved value")
        var edited=saved; edited.weightKg=nil; edited.name="Synthetic"
        let manual=try RiderHealthPrefillPersistence.manualSave(expected:saved,current:saved,edited:edited,touched:[.weight],now:now,today:today)
        try RiderProfileStore.save(manual,to:url)
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS)
        check(try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true,
              "subsequent atomic replacement retains backup exclusion")
        #endif
        let reloaded=try RiderProfileStore.load(from:url)
        check(reloaded == manual && reloaded.healthPrefill?.manualFields.contains("weight") == true,"explicit clear persisted")
        let again=try RiderHealthPrefillPersistence.merge(expected:reloaded,current:reloaded,transient:[],readings:readings,birth:nil,now:now,today:today)
        check(again.applied.isEmpty && again.profile.weightKg == nil,"relaunch does not refill cleared value")
        let before=try Data(contentsOf:url)
        do { _ = try RiderHealthPrefillPersistence.merge(expected:saved,current:reloaded,transient:[],readings:readings,birth:nil,now:now,today:today); preconditionFailure("stale snapshot") }
        catch RiderHealthPrefillPersistenceError.staleSnapshot { n+=1 }
        check(try Data(contentsOf:url) == before,"stale attempt did not touch file")
        var invalid=reloaded; invalid.weightKg = -1
        do { try RiderProfileStore.save(invalid,to:url); preconditionFailure("invalid saved") } catch { n+=1 }
        check(try Data(contentsOf:url) == before,"invalid save preserves data")
        print("\(n)/\(n) profile disk transaction assertions passed")
    }
}
