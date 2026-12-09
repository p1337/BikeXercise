import Foundation

@main
struct ValhallaRequestGateSelfTest {
    static func main() async throws {
        var checks = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            checks += 1
        }
        let interval = Duration.milliseconds(30)
        let gate = ValhallaRequestGate(minimumRequestInterval: interval)
        let grants = try await withThrowingTaskGroup(of: ContinuousClock.Instant.self) { group in
            for _ in 0..<24 { group.addTask { try await gate.waitForRequestSlot() } }
            var results: [ContinuousClock.Instant] = []
            for try await instant in group { results.append(instant) }
            return results.sorted()
        }
        check(grants.count == 24, "all callers complete")
        for (a, b) in zip(grants, grants.dropFirst()) {
            check(a.duration(to: b) >= interval, "concurrent grants are spaced")
        }
        let production = ValhallaRequestGate()
        let first = try await production.waitForRequestSlot()
        let cancelled = Task { try await production.waitForRequestSlot() }
        cancelled.cancel()
        do { _ = try await cancelled.value; preconditionFailure("cancelled caller granted") }
        catch is CancellationError { checks += 1 }
        let second = try await production.waitForRequestSlot()
        check(first.duration(to: second) >= .milliseconds(1100), "production spacing")
        let timestamp = Date(timeIntervalSince1970: 10000)
        let data = Data([1, 2, 3])
        await gate.store(data, for: "a", now: timestamp)
        let hit = await gate.cachedData(for: "a", now: timestamp.addingTimeInterval(3600))
        check(hit == data, "existing cache lifetime retained")
        let miss = await gate.cachedData(for: "a", now: timestamp.addingTimeInterval(3601))
        check(miss == nil, "expired cache removed")
        for i in 0..<65 {
            await gate.store(data, for: "key-\(i)", now: timestamp.addingTimeInterval(Double(i)))
        }
        let oldest = await gate.cachedData(for: "key-0", now: timestamp.addingTimeInterval(65))
        let latest = await gate.cachedData(for: "key-64", now: timestamp.addingTimeInterval(65))
        check(oldest == nil && latest == data, "existing cache capacity retained")
        print("\(checks)/\(checks) production request gate assertions passed")
    }
}
