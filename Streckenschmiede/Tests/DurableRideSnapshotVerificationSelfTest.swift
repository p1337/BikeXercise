import Foundation

@main
struct DurableRideSnapshotVerificationSelfTest {
    struct Snapshot: Codable, Equatable {
        let id: UUID
        let phase: String
        let timestamp: Date
        let points: [Double]
    }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let url = root.appendingPathComponent("session.json")
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let expected = Snapshot(id: UUID(), phase: "finished", timestamp: Date(timeIntervalSince1970: 1785000000.123456), points: [1, 2, 3])
        var count = 0
        func check(_ result: Bool, _ message: String) {
            precondition(result, message); count += 1
        }
        func verify(_ at: URL = url) -> Bool {
            DurableRideSnapshotVerification.verify(expected: expected, storeURL: at, encoder: encoder, decoder: decoder)
        }
        check(!verify(), "missing file is not proof")
        let valid = try encoder.encode(expected)
        try valid.write(to: url, options: .atomic)
        check(verify(), "exact snapshot including date roundtrip")
        let unchanged = try Data(contentsOf: url)
        check(unchanged == valid, "verification is read only")
        for variant in [Snapshot(id: UUID(), phase: expected.phase, timestamp: expected.timestamp, points: expected.points),
                        Snapshot(id: expected.id, phase: "recording", timestamp: expected.timestamp, points: expected.points),
                        Snapshot(id: expected.id, phase: expected.phase, timestamp: expected.timestamp.addingTimeInterval(1), points: expected.points),
                        Snapshot(id: expected.id, phase: expected.phase, timestamp: expected.timestamp, points: [1, 2])] {
            try encoder.encode(variant).write(to: url, options: .atomic)
            check(!verify(), "different durable snapshot rejected")
        }
        try Data("broken".utf8).write(to: url, options: .atomic)
        check(!verify(), "corrupt file rejected")
        try fm.removeItem(at: url)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        check(!verify(), "directory rejected")
        try fm.removeItem(at: url)
        let other = root.appendingPathComponent("other.json")
        try valid.write(to: other)
        try fm.createSymbolicLink(at: url, withDestinationURL: other)
        check(!verify(), "symbolic link rejected")
        try fm.removeItem(at: url)
        try valid.write(to: url)
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        check(!verify(alias.appendingPathComponent("session.json")), "symlink parent rejected")
        check(verify(), "valid original still present")
        print("DurableRideSnapshotVerification: \(count)/\(count) passed")
    }
}
