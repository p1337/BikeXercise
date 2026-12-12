import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import COpenSSL
#endif

@main enum SelectedRideReplaySnapshotSelfTest {
    static func digest(_ data: Data) -> String {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        var result = [UInt8](repeating: 0, count: 32)
        data.withUnsafeBytes { bytes in
            _ = SHA256(bytes.bindMemory(to: UInt8.self).baseAddress, data.count, &result)
        }
        return result.map { String(format: "%02x", $0) }.joined()
        #endif
    }

    static func main() throws {
        var checks = 0
        func check(_ ok: Bool, _ why: String) { precondition(ok, why); checks += 1 }
        func reject(_ why: String, _ body: () throws -> Void) {
            do { try body(); fatalError("Expected rejection: " + why) } catch { checks += 1 }
        }
        let source = SelectedRideReplaySource.stored("health-example")
        let other = SelectedRideReplaySource.stored("health-other")
        func bytes(_ minute: Int, points: Int = 3, timed: Bool = true) -> Data {
            let body = (0..<points).map { i in
                let time = timed ? String(format: "<time>2026-01-01T00:%02d:00Z</time>", i * minute) : ""
                return "<trkpt lat=\"48.\(i)\" lon=\"9.0\">\(time)</trkpt>"
            }.joined()
            return Data("<gpx version=\"1.1\" creator=\"test\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><trkseg>\(body)</trkseg></trk></gpx>".utf8)
        }
        let a = bytes(1), b = bytes(2)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("route.gpx")
        try a.write(to: url, options: .atomic)
        var fingerprintCalls = 0
        let first = try SelectedRideReplaySnapshot.load(source: source, url: url) { data in
            fingerprintCalls += 1
            check(data == a, "fingerprint exact bytes")
            // Atomic cache refresh occurs between decoding and the fingerprint callback.
            // It must not change the already decoded revision or digest input.
            try! b.write(to: url, options: .atomic)
            return digest(data)
        }
        check(fingerprintCalls == 1, "fingerprint exactly once")
        check(first.source == source, "correct original source")
        check(first.revisionSHA256 == digest(a), "first revision hash")
        check(first.document.primaryRoutePoints.count == 3, "first geometry")
        let firstPoints = first.document.primaryRoutePoints
        check(firstPoints[1].timestamp!.timeIntervalSince(firstPoints[0].timestamp!) == 60, "original timestamps")
        let second = try SelectedRideReplaySnapshot.load(source: source, url: url, fingerprint: digest)
        check(second.revisionSHA256 == digest(b), "refreshed source revision")
        check(second.revisionSHA256 != first.revisionSHA256, "revision distinguishes equal geometry")
        let secondPoints = second.document.primaryRoutePoints
        check(secondPoints.map(\.latitude) == firstPoints.map(\.latitude), "same geometry")
        check(secondPoints[1].timestamp!.timeIntervalSince(secondPoints[0].timestamp!) == 120, "new timestamps")
        check(first.document.primaryRoutePoints == firstPoints, "previous snapshot remains immutable")
        let importedBytes = Data("another supported source format".utf8)
        let imported = try SelectedRideReplaySnapshot(source: source, data: importedBytes, decode: { bytes in
            check(bytes == importedBytes, "format decoder receives the exact original bytes")
            return first.document
        }, fingerprint: { bytes in
            check(bytes == importedBytes, "format hash receives the same original byte block")
            return digest(bytes)
        })
        check(imported.document == first.document && imported.revisionSHA256 == digest(importedBytes),
              "custom format decoder preserves one immutable source revision")
        let alternate = try SelectedRideReplaySnapshot.load(source: other, url: url, fingerprint: digest)
        check(alternate.source != second.source && alternate.revisionSHA256 == second.revisionSHA256, "identity distinct from bytes")
        let timeless = try SelectedRideReplaySnapshot(source: source, data: bytes(1, timed: false), fingerprint: digest)
        check(timeless.document.primaryRoutePoints.allSatisfy { $0.timestamp == nil }, "timeless route remains available")
        reject("one point") { _ = try SelectedRideReplaySnapshot(source: source, data: bytes(1, points: 1), fingerprint: digest) }
        reject("invalid digest") { _ = try SelectedRideReplaySnapshot(source: source, data: a, fingerprint: { _ in "bad" }) }
        reject("invalid digest characters") { _ = try SelectedRideReplaySnapshot(source: source, data: a, fingerprint: { _ in String(repeating: "z", count: 64) }) }
        reject("malformed GPX") { _ = try SelectedRideReplaySnapshot(source: source, data: Data("broken".utf8), fingerprint: digest) }
        reject("directory") { _ = try SelectedRideReplaySnapshot.load(source: source, url: root, fingerprint: digest) }
        try FileManager.default.removeItem(at: url)
        reject("missing selected file") { _ = try SelectedRideReplaySnapshot.load(source: source, url: url, fingerprint: digest) }
        check(first.revisionSHA256 == digest(a) && first.document.primaryRoutePoints == firstPoints, "deleted source cannot mutate snapshot")
        print("\(checks) selected history revision assertions passed")
    }
}
