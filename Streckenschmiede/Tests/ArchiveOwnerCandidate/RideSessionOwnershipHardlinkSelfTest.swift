import Foundation

@main enum RideSessionOwnershipHardlinkSelfTest {
    struct Snapshot: Codable, Equatable { let rideID: UUID; let distance: Double }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("session.json")
        let alias = root.appendingPathComponent("alias.json")
        let saved = Snapshot(rideID: UUID(), distance: 42)
        let e = JSONEncoder(), d = JSONDecoder()
        let bytes = try e.encode(saved)
        var n = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw NSError(domain: label, code: 1) }
            n += 1
        }
        func evidence() -> RideSessionOwnershipEvidence {
            .assess(storeURL: file, inMemoryRideID: saved.rideID, decodeRideID: {
                try d.decode(Snapshot.self, from: $0).rideID
            })
        }
        func verified() -> Bool {
            DurableRideSnapshotVerification.verify(expected: saved, storeURL: file, encoder: e, decoder: d)
        }
        try bytes.write(to: file, options: .atomic)
        try check(evidence() == .verified([saved.rideID]), "regular owner")
        try check(verified(), "regular durability")
        try fm.linkItem(at: file, to: alias)
        try check(evidence() == .unknown, "hardlinked session owner must be unknown")
        try check(!verified(), "hardlinked session must not prove durability")
        try check(!evidence().permitsPersistence(rideID: saved.rideID), "no overwrite of shared session")
        try check(!evidence().allowsAutomaticReconciliation(for: UUID()), "no reconciliation on ambiguous owner")
        try check(Data(contentsOf: file) == bytes, "session bytes unchanged")
        try check(Data(contentsOf: alias) == bytes, "alias bytes unchanged")
        try fm.removeItem(at: alias)
        try check(evidence() == .verified([saved.rideID]), "owner recovered when alias removed")
        try check(verified(), "durability recovered")
        try check(evidence().permitsPersistence(rideID: saved.rideID), "normal persistence restored")
        try fm.moveItem(at: file, to: alias)
        try fm.createSymbolicLink(at: file, withDestinationURL: alias)
        try check(evidence() == .unknown, "symlink remains rejected")
        try check(!verified(), "symlink not durable")
        try check(Data(contentsOf: alias) == bytes, "symlink target unchanged")
        print("\(n)/\(n) session ownership hardlink assertions passed")
    }
}
