import Foundation

/// Every application-owned connection must enter this same gate before opening
/// the database and leave only after close. Inventory is opportunistic, not a
/// reason to block an existing writer or to change the database journal mode.
final class UnifiedRideDBAccessGate: @unchecked Sendable {
    enum Failure: Error, Equatable { case busy }
    private let lock = NSLock()

    func withConnection<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    func tryInventory<T>(_ work: () throws -> T) throws -> T {
        guard lock.try() else { throw Failure.busy }
        defer { lock.unlock() }
        return try work()
    }
}
