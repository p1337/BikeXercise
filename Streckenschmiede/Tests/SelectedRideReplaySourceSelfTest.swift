import Foundation

@main struct SelectedRideReplaySourceSelfTest {
    static func main() throws {
        var checks = 0
        func check(_ condition: Bool) {
            precondition(condition, "Selected replay assertion \(checks + 1)")
            checks += 1
        }
        let a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let c = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let aID = "local-" + a.uuidString
        let cID = "local-" + c.uuidString
        let bID = "health-00000000-0000-0000-0000-000000000002"
        let aURL = URL(fileURLWithPath: "/synthetic/A.gpx")
        let bURL = URL(fileURLWithPath: "/synthetic/B.gpx")
        let cURL = URL(fileURLWithPath: "/synthetic/C.gpx")
        let sA = SelectedRideReplaySource(recordID: aID, localRideID: a)!
        let sB = SelectedRideReplaySource(recordID: bID, localRideID: nil)!
        let sC = SelectedRideReplaySource(recordID: cID, localRideID: c)!
        check(sA.recordID == aID && sA.localRideID == a)
        check(sB.recordID == bID && sB.localRideID == nil)
        check(sC.recordID == cID && sC.localRideID == c)
        check(SelectedRideReplaySource(recordID: aID, localRideID: c) == nil)
        check(SelectedRideReplaySource(recordID: aID, localRideID: nil) == nil)
        check(SelectedRideReplaySource(recordID: bID, localRideID: a) == nil)
        for id in ["", "../A", "a/b", "a.b", "ä", "a\u{0}b"] {
            check(SelectedRideReplaySource(recordID: id, localRideID: nil) == nil)
        }
        var calls: [String] = []
        var localFiles = [a: aURL, c: cURL]
        var storedFiles = [bID: bURL]
        func local(_ id: UUID) -> URL? { calls.append("local-" + id.uuidString); return localFiles[id] }
        func stored(_ id: String) throws -> URL {
            calls.append(id)
            guard let url = storedFiles[id] else { throw SelectedRideReplaySource.Failure.unavailable }
            return url
        }
        check(try sA.resolve(local: local, stored: stored) == aURL)
        check(try sB.resolve(local: local, stored: stored) == bURL)
        check(try sC.resolve(local: local, stored: stored) == cURL)
        check(calls == [aID, bID, cID])
        localFiles.removeValue(forKey: c)
        storedFiles.removeValue(forKey: bID)
        for source in [sB, sC] {
            do { _ = try source.resolve(local: local, stored: stored); preconditionFailure("fallback") }
            catch { check(true) }
        }
        check(calls == [aID, bID, cID, bID, cID])
        check(try sA.resolve(local: local, stored: stored) == aURL)
        let eID = "gpx-timeless"
        let e = SelectedRideReplaySource(recordID: eID, localRideID: nil)!
        storedFiles[eID] = URL(fileURLWithPath: "/synthetic/E.gpx")
        check(try e.resolve(local: local, stored: stored) == storedFiles[eID])
        print("\(checks)/\(checks) selected history source assertions passed")
    }
}
