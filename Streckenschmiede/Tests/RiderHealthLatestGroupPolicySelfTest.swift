import Foundation

@main struct RiderHealthLatestGroupPolicySelfTest {
    @MainActor static func main() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 10_000)
        let t1 = now.addingTimeInterval(-1), t2 = now.addingTimeInterval(-2)
        typealias P = RiderHealthLatestGroupPolicy
        var n = 0
        func check(_ ok: Bool, _ why: String) { precondition(ok, why); n += 1 }
        func r(_ value: Double, _ date: Date, source: String = "synthetic", kind: RiderHealthReading.Kind = .weightKg) -> RiderHealthReading {
            RiderHealthReading(kind: kind, value: value, measuredAt: date, sourceBundleID: source, sourceName: "Test")
        }
        func g(_ timestamp: Date, _ readings: [RiderHealthReading], count: Int? = nil, matches: Bool = true) -> P.Group {
            P.Group(timestamp: timestamp, receivedCount: count ?? readings.count, allTimestampsMatch: matches, readings: readings)
        }
        let noData = try await P.read(kind:.weightKg,now:now,head:{ _ in nil },ties:{ _ in preconditionFailure("unnecessary group query") })
        check(noData.isEmpty,"no visible data")
        var asked: [Date?] = []
        let newest = try await P.read(kind:.weightKg,now:now,head:{ older in asked.append(older); return t1 },ties:{ d in g(d,[r(70,d)]) })
        check(newest.first?.value == 70 && asked.count == 1,"one valid latest group")
        asked.removeAll()
        let fallback = try await P.read(kind:.weightKg,now:now,head:{ older in asked.append(older); return older == nil ? t1 : t2 },ties:{ d in g(d,[r(d==t1 ? 999 : 75,d)]) })
        check(fallback.first?.value == 75 && asked == [nil,t1],"strictly older after all-invalid group")
        let conflict = try await P.read(kind:.weightKg,now:now,head:{ _ in t1 },ties:{ d in g(d,[r(75,d),r(80,d)]) })
        check(conflict.count == 2 && RiderHealthPrefillCore.latest(.weightKg,readings:conflict,now:now) == nil,"never hide conflicting ties")
        let mixed = try await P.read(kind:.weightKg,now:now,head:{ _ in t1 },ties:{ d in g(d,[r(75,d),r(80,d,source:""),r(.nan,d)]) })
        check(mixed.count == 1 && mixed.first?.value == 75,"filter invalid measurements")
        let cases: [P.Group] = [g(t1,[],count:0),g(t1,[r(75,t1)],count:1025),g(t2,[r(75,t2)]),g(t1,[r(75,t1)],matches:false),g(t1,[r(75,t2)]),g(t1,[r(75,t1,kind:.heightCm)]),g(t1,[r(75,t1),r(76,t1)],count:1)]
        for invalid in cases {
            do { _ = try await P.read(kind:.weightKg,now:now,head:{ _ in t1 },ties:{ _ in invalid }); preconditionFailure("accepted incomplete group") }
            catch P.Failure.incomplete { n += 1 }
        }
        do { _ = try await P.read(kind:.weightKg,now:now,head:{ _ in now.addingTimeInterval(1) },ties:{ _ in preconditionFailure("future") }); preconditionFailure("future accepted") }
        catch P.Failure.incomplete { n += 1 }
        do { _ = try await P.read(kind:.weightKg,now:now,head:{ _ in t1 },ties:{ d in g(d,[r(999,d)]) }); preconditionFailure("non-progress") }
        catch P.Failure.incomplete { n += 1 }
        var groups=0
        do { _ = try await P.read(kind:.weightKg,now:now,head:{ older in (older ?? now).addingTimeInterval(-1) },ties:{ d in groups += 1; return g(d,[r(999,d)]) }); preconditionFailure("unbounded") }
        catch P.Failure.incomplete { check(groups == P.maximumGroups,"bounded malformed group scan") }
        let canceled = Task { @MainActor in
            try await P.read(kind:.weightKg,now:now,head:{ _ in preconditionFailure("canceled query") },ties:{ _ in preconditionFailure("canceled tie") })
        }
        canceled.cancel()
        do { _ = try await canceled.value; preconditionFailure("ignored cancellation") } catch is CancellationError { n += 1 }
        print("\(n)/\(n) HealthKit latest timestamp query policy assertions passed")
    }
}
