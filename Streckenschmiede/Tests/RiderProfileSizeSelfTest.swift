import Foundation

@main struct RiderProfileSizeSelfTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bx-size-fixture-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("profile.json")
        var n = 0
        func check(_ ok: Bool, _ why: String) { precondition(ok, why); n += 1 }
        let now = Date()
        let today = RiderBirthDate.localDay(now)
        let empty = RiderProfile()
        func profile(withSourceSize size: Int) throws -> RiderProfile {
            let reading = RiderHealthReading(kind: .weightKg, value: 75.5, measuredAt: now,
                sourceBundleID: "test.fixture", sourceName: String(repeating: "a", count: size))
            return try RiderHealthPrefillPersistence.merge(expected: empty, current: empty, transient: [], readings: [reading], birth: nil, now: now, today: today).profile
        }
        let normal = try profile(withSourceSize: 20)
        try RiderProfileStore.save(normal, to: url)
        check(try RiderProfileStore.load(from: url) == normal, "normal round trip")
        let huge = try profile(withSourceSize: 17000)
        check(huge.isValid, "valid numeric profile with oversized provenance")
        check(try JSONEncoder().encode(huge).count > 16384, "oversized file really exceeds reader bound")
        let before = try Data(contentsOf: url)
        let baseline = try profile(withSourceSize: 1)
        let overhead = try JSONEncoder().encode(baseline).count - 1
        let exact = try profile(withSourceSize: 16384 - overhead)
        check(try JSONEncoder().encode(exact).count == 16384, "exact limit")
        if CommandLine.arguments.contains("--reproduce-old") {
            try RiderProfileStore.save(huge, to: url)
            check(try Data(contentsOf: url).count > 16384, "old writer creates unreadable file")
            do { _ = try RiderProfileStore.load(from: url); preconditionFailure("reader unexpectedly accepted") }
            catch { n += 1 }
            print("Old writer: oversized provenance accepted and reader rejects it. \(n)/\(n) reproduction checks passed")
            return
        }
        do { try RiderProfileStore.save(huge, to: url); preconditionFailure("oversized profile saved") }
        catch { n += 1 }
        check(try Data(contentsOf: url) == before, "previous bytes preserved")
        check(try RiderProfileStore.load(from: url) == normal, "original still readable")
        try RiderProfileStore.save(exact, to: url)
        check(try Data(contentsOf: url).count == 16384, "limit accepted")
        check(try RiderProfileStore.load(from: url) == exact, "limit round trip")
        let oneOver = try profile(withSourceSize: 16385 - overhead)
        let exactBytes = try Data(contentsOf: url)
        do { try RiderProfileStore.save(oneOver, to: url); preconditionFailure("one byte over saved") }
        catch { n += 1 }
        check(try Data(contentsOf: url) == exactBytes, "one-byte overflow preserves previous profile")
        print("\(n)/\(n) RiderProfile writer/reader size-bound assertions passed")
    }
}
