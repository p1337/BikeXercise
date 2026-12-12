import Foundation

@main enum LibraryRouteHighlightsSelfTest {
    static func main() {
        var checks = 0
        func check(_ value: Bool, _ why: String) { checks += 1; precondition(value, why) }
        check(LibraryRouteHighlights.localOutdoor(finalized: true, confirmedCycling: true, protected: false,
              distance: 1000, ridingSeconds: 100), "finalized positively identified outdoor ride counts")
        check(!LibraryRouteHighlights.localOutdoor(finalized: false, confirmedCycling: true, protected: false,
              distance: 1000, ridingSeconds: 100), "checkpoint is not a completion")
        check(!LibraryRouteHighlights.localOutdoor(finalized: true, confirmedCycling: false, protected: false,
              distance: 1000, ridingSeconds: 100), "test/demo/unknown outdoor origin does not count")
        check(!LibraryRouteHighlights.localOutdoor(finalized: true, confirmedCycling: true, protected: true,
              distance: 1000, ridingSeconds: 100), "active or recoverable ride does not count")
        let healthID = "health-00000000-0000-0000-0000-000000000001"
        check(LibraryRouteHighlights.importedOutdoor(id: healthID, source: "Apple Health", hasRoute: true,
              duration: 100, distance: 1000), "stored Health GPS workout retains explicit source identity")
        check(!LibraryRouteHighlights.importedOutdoor(id: "gpx-file", source: "GPX", hasRoute: true,
              duration: 100, distance: 1000), "route import does not become an activity")
        check(LibraryRouteHighlights.indoor(completed: true, closed: true, mode: "Video", seconds: 100,
              distance: 1000, realSensorEvidence: true), "completed measured video training counts")
        check(!LibraryRouteHighlights.indoor(completed: true, closed: true, mode: "Demo", seconds: 100,
              distance: 1000, realSensorEvidence: true), "demo mode stays out even if a passive sensor was nearby")
        check(!LibraryRouteHighlights.indoor(completed: true, closed: true, mode: "Indoor", seconds: 100,
              distance: 1000, realSensorEvidence: false), "no sensor evidence means no confirmed real training")
        check(!LibraryRouteHighlights.indoor(completed: false, closed: true, mode: "Indoor", seconds: 100,
              distance: 1000, realSensorEvidence: true), "closed partial training is not a completed route")
        typealias Completion = LibraryRouteHighlights.Completion
        let time = Date(timeIntervalSince1970: 100)
        let a = Completion(id: "outdoor-a", routeID: "a", kind: .outdoor, date: time)
        let b = Completion(id: "outdoor-b", routeID: "b", kind: .outdoor, date: time)
        let c = Completion(id: "indoor-c", routeID: "a", kind: .indoor, date: time.addingTimeInterval(10))
        let links = ["a": "group", "b": "group"]
        let result = LibraryRouteHighlights.rank([a, b, c, a], memberships: links, visibleRideIDs: ["a", "b"], now: time.addingTimeInterval(20))
        check(result.count == 1 && result[0].outdoor == 2 && result[0].indoor == 1,
              "membership groups genuine IDs once and preserves separate outdoor/indoor counts")
        check(result[0].lastUsedAt == c.date, "ranking retains real last activity date")
        let split = LibraryRouteHighlights.rank([a, b, c], memberships: ["a": "left", "b": "right"],
            visibleRideIDs: ["a", "b"], now: time.addingTimeInterval(20))
        check(split.count == 1 && split[0].id == "left" && split[0].total == 2,
              "manual split immediately changes highlights without rewriting activities")
        let conflicting = Completion(id: a.id, routeID: "b", kind: .indoor, date: time)
        check(LibraryRouteHighlights.rank([a, conflicting, c], memberships: links, visibleRideIDs: ["a", "b"],
              now: time.addingTimeInterval(20)).isEmpty, "contradictory duplicate identity cannot inflate the ranking")
        check(LibraryRouteHighlights.rank([a, b], memberships: links, visibleRideIDs: [], now: time).isEmpty,
              "removed routes are not replaced with an unrelated visible route")
        print("LibraryRouteHighlightsSelfTest: \(checks) production eligibility/ranking assertions passed")
    }
}
