import Foundation

@main enum RideSessionOwnershipEvidenceSelfTest {
    struct SnapshotFixture: Codable { let schemaVersion: Int; let rideID: UUID; let samples: [Double] }
    enum Invalid: Error { case schema }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("session-evidence-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let path = root.appendingPathComponent("active-ride.json")
        let a = UUID(), b = UUID()
        var n = 0
        func check(_ actual: Bool, _ why: String) { guard actual else { fatalError(why) }; n += 1 }
        func assess(_ memory: UUID? = nil, path: URL? = nil) -> RideSessionOwnershipEvidence {
            .assess(storeURL: path ?? root.appendingPathComponent("active-ride.json"), inMemoryRideID: memory, decodeRideID: { bytes in
                let snap = try JSONDecoder().decode(SnapshotFixture.self, from: bytes)
                guard snap.schemaVersion == 1, snap.samples.allSatisfy(\.isFinite) else { throw Invalid.schema }
                return snap.rideID
            })
        }
        check(assess() == .verified([]), "absent in known directory")
        check(assess(a) == .verified([a]), "protect in-memory even when no file")
        check(assess(a).allowsAutomaticReconciliation(for: b), "unrelated owner permitted")
        check(!assess(a).allowsAutomaticReconciliation(for: a), "live owner protected")
        try JSONEncoder().encode(SnapshotFixture(schemaVersion: 1, rideID: a, samples: [1,2,3])).write(to: path)
        check(assess() == .verified([a]), "recoverable disk owner even when memory is nil")
        check(assess(a) == .verified([a]), "matching memory and disk")
        check(assess(b) == .unknown, "different owners fail closed")
        check(!assess(b).allowsAutomaticReconciliation(for: a), "mismatch protects disk owner")
        check(!assess(b).allowsAutomaticReconciliation(for: b), "mismatch protects memory owner")
        try Data("{}".utf8).write(to: path)
        check(assess() == .unknown, "malformed file not absent")
        check(!assess().allowsAutomaticReconciliation(for: a), "unknown disk cannot authorize cleanup")
        try JSONEncoder().encode(SnapshotFixture(schemaVersion: 2, rideID: a, samples: [])).write(to: path)
        check(assess() == .unknown, "unknown version")
        try fm.removeItem(at: path)
        try fm.createDirectory(at: path, withIntermediateDirectories: false)
        check(assess() == .unknown, "directory not a session")
        try fm.removeItem(at: path)
        let foreign = root.appendingPathComponent("foreign.json")
        try JSONEncoder().encode(SnapshotFixture(schemaVersion: 1, rideID: a, samples: [1])).write(to: foreign)
        try fm.createSymbolicLink(at: path, withDestinationURL: foreign)
        check(assess() == .unknown, "symlink not session evidence")
        try fm.removeItem(at: foreign)
        check(assess() == .unknown, "dangling symlink not absence")
        try fm.removeItem(at: path)
        check(assess(path: root.appendingPathComponent("missing/session.json")) == .unknown, "missing parent unverified")
        let link = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        check(assess(path: link.appendingPathComponent("active-ride.json")) == .unknown, "symlink parent unverified")
        check(RideSessionOwnershipEvidence.verified([]).permitsPersistence(rideID: nil), "empty slot permits start")
        check(!RideSessionOwnershipEvidence.verified([a]).permitsPersistence(rideID: nil), "occupied slot blocks start")
        check(RideSessionOwnershipEvidence.verified([a]).permitsPersistence(rideID: a), "matching owner permits write")
        check(!RideSessionOwnershipEvidence.verified([a]).permitsPersistence(rideID: b), "foreign owner blocks write")
        check(!RideSessionOwnershipEvidence.unknown.permitsPersistence(rideID: nil), "unknown blocks start")
        check(!RideSessionOwnershipEvidence.unknown.permitsPersistence(rideID: a), "unknown blocks rewrite")
        print("\(n)/\(n) durable session-ownership assertions passed (synthetic files)")
    }
}
