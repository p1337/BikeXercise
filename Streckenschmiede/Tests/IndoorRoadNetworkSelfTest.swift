import Foundation
import CoreLocation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data(("Indoor junction test failed: " + message + "\n").utf8))
        exit(1)
    }
}

@main
enum IndoorRoadNetworkSelfTest {
    static func main() throws {
        // Incoming northbound road ends at a T. The active GPX turns east,
        // but the cyclist must be able to choose west before that corner.
        let data = Data("""
        {"elements":[
          {"id":10,"nodes":[1,2],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":20,"nodes":[5,3,2,4,6],"geometry":[{"lat":48.001,"lon":8.980},{"lat":48.001,"lon":8.998},{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.002},{"lat":48.001,"lon":9.020}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let origin = CLLocationCoordinate2D(latitude: 48, longitude: 9)
        let graph = try IndoorRoadNetwork.decode(data, center: origin)
        let junction = CLLocationCoordinate2D(latitude: 48.001, longitude: 9)
        let east = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.002)
        let route = [origin, junction, east]
        let offRoad = CLLocationCoordinate2D(latitude: 48.0005, longitude: 9.0004)
        let snapped = graph.initialRoadPath(from: offRoad, heading: 0)
        expect(snapped != nil, "off-road initial location finds a legal edge")
        if let snapped, let start = snapped.first {
            expect(abs(start.longitude - 9) < 0.000001, "initial placement is on the road")
            expect(IndoorDeadEndRecovery.distance(offRoad, start) > 10, "off-road approach is not a traveled segment")
            expect(snapped.count > 1, "initial placement includes a forward path")
        }
        expect(graph.initialRoadPath(from: offRoad, heading: 0, maximumSnapDistance: 1) == nil,
               "initial placement obeys the distance limit")

        // Verify the access policy independently of route geometry.
        let accessCases: [([String: String], String, Bool)] = [
            ([:], "residential", true),
            (["vehicle":"no"], "residential", false),
            (["vehicle":"private"], "track", false),
            (["vehicle":"no","bicycle":"yes"], "residential", true),
            (["access":"private","vehicle":"yes"], "residential", true),
            (["access":"no","vehicle":"no","bicycle":"designated"], "cycleway", true),
            (["vehicle":"yes","bicycle":"no"], "residential", false),
            (["bicycle":"dismount"], "residential", false),
            (["bicycle":"customers"], "residential", false),
            (["motor_vehicle":"no"], "residential", true),
            ([:], "footway", false),
            (["bicycle":"yes"], "footway", true),
            (["access":"forestry"], "track", false),
            (["access":"private"], "track", false),
            (["vehicle":"destination","access":"private"], "track", false)
        ]
        for (tags, highway, expected) in accessCases {
            expect(IndoorRoadNetwork.bicycleAccessAllowed(tags, highway: highway) == expected,
                   "bicycle access hierarchy: \(tags)")
        }
        // Nearby prohibited road must not win the snap; one-way bicycle
        // access must select a legal direction even with opposing heading.
        let accessData = Data("""
        {"elements":[
          {"id":101,"nodes":[101,102],"geometry":[{"lat":48.0,"lon":9.0004},{"lat":48.001,"lon":9.0004}],"tags":{"highway":"residential","vehicle":"no"}},
          {"id":102,"nodes":[103,104],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential","oneway":"yes"}}
        ]}
        """.utf8)
        let accessGraph = try IndoorRoadNetwork.decode(accessData, center: origin)
        let legalSnap = accessGraph.initialRoadPath(from: offRoad, heading: 180)
        expect(accessGraph.roads.count == 1, "prohibited road is not routable")
        expect(legalSnap?.first.map { abs($0.longitude - 9) < 0.000001 } == true,
               "snap skips the closer prohibited road")
        expect(legalSnap?.last.map { $0.latitude > offRoad.latitude } == true,
               "one-way road wins over opposing requested heading")
        let contraflowData = Data("""
        {"elements":[
          {"id":103,"nodes":[105,106],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential","oneway":"yes","oneway:bicycle":"no"}}
        ]}
        """.utf8)
        let contraflow = try IndoorRoadNetwork.decode(contraflowData, center: origin)
        let southbound = contraflow.initialRoadPath(from: offRoad, heading: 180)
        expect(southbound?.last.map { $0.latitude < offRoad.latitude } == true,
               "explicit bicycle contraflow is honored")

        expect(!IndoorRouteCommitPolicy.isTurnConfirmed(hasRequest: true, completionDistance: nil, completionIndex: nil),
               "an armed turn is not confirmed or green")
        expect(!IndoorRouteCommitPolicy.isTurnConfirmed(hasRequest: false, completionDistance: 20, completionIndex: nil),
               "stale completion cannot confirm a missing request")
        expect(IndoorRouteCommitPolicy.isTurnConfirmed(hasRequest: true, completionDistance: 20, completionIndex: nil),
               "only installed geometry confirms the requested turn")
        // Same connected road bends right while a minor fork heads almost straight.
        let forkData = Data("""
        {"elements":[
          {"id":901,"nodes":[9011,9012,9013],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0},{"lat":48.003,"lon":9.000635}],"tags":{"highway":"residential"}},
          {"id":902,"nodes":[9012,9014,9015],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.003,"lon":8.999896},{"lat":48.020,"lon":8.999}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let forkGraph = try IndoorRoadNetwork.decode(forkData, center: origin)
        let minor = CLLocationCoordinate2D(latitude:48.003, longitude:8.999896)
        let main = CLLocationCoordinate2D(latitude:48.003, longitude:9.000635)
        let fork = forkGraph.junctions(on:[origin,junction,minor],approachHeading:0).first
        expect(fork?.verifiedStraight?.entryNodeID == 9013, "known road beats shallower side fork")
        let verifiedEnd = forkGraph.verifiedForwardPath(from:junction,previousRoute:[origin,junction])
        expect(verifiedEnd?.contains(where:{ IndoorDeadEndRecovery.distance($0,main)<1 }) == true,
               "rolling endpoint follows proven incoming way rather than nearer angle")
        expect(forkGraph.verifiedForwardPath(from:junction,previousRoute:[junction]) == nil,
               "rolling endpoint without incoming proof stays unchanged")
        expect(graph.verifiedForwardPath(from:junction,previousRoute:[origin,junction]) == nil,
               "unresolved T holds instead of an automatic lateral turn")
        let shortCommon = CLLocationCoordinate2D(latitude:48.00141,longitude:9)
        let longStraight = CLLocationCoordinate2D(latitude:48.0028,longitude:9)
        let longLeft = CLLocationCoordinate2D(latitude:48.0028,longitude:8.9995)
        expect(!IndoorRouteCommitPolicy.matchesDeparture(route:[origin,junction,shortCommon,longLeft],
            junctionAhead:IndoorDeadEndRecovery.distance(origin,junction),branch:[junction,shortCommon,longStraight]),
            "45-meter common prefix does not confirm wrong branch")
        let junctionDistance = IndoorDeadEndRecovery.distance(origin, junction)
        let north = CLLocationCoordinate2D(latitude: 48.003, longitude: 9)
        expect(IndoorRouteCommitPolicy.matchesDeparture(route: route, junctionAhead: junctionDistance,
                                                       branch: [junction, east]),
               "the exact OSM departure is recognized")
        expect(!IndoorRouteCommitPolicy.matchesDeparture(route: [origin, junction, north], junctionAhead: junctionDistance,
                                                        branch: [junction, east]),
               "a straight route cannot confirm the selected right turn")
        let sharedEntrance = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.00013)
        expect(!IndoorRouteCommitPolicy.matchesDeparture(route: [origin, junction, sharedEntrance, north],
                                                        junctionAhead: junctionDistance, branch: [junction, east]),
               "an exit sharing its first few meters must not confirm a different branch")
        let choices = graph.junctions(on: route, approachHeading: 0)
        expect(choices.first?.isT == true, "detect the T junction")
        expect(choices.first?.planned == .right, "planned route goes right")
        expect((choices.first?.branches[.left]?.coordinates.last?.longitude ?? 10) < 9,
               "left request must take westbound road, not the planned right road")
        expect((choices.first?.branches[.right]?.coordinates.last?.longitude ?? 0) > 9,
               "right branch must go east")
        expect(choices.first?.branches[.straight] == nil, "no invented straight road")
        let atJunction = graph.junctions(on: [junction, east], approachHeading: 0)
        expect(atJunction.first?.branches[.left] != nil, "a late input at the junction uses incoming heading")
        // A junction just passed must not be offered again as zero
        // meters ahead due to clamped segment projection.
        let pastJunction = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.00008)
        expect(IndoorRouteCommitPolicy.junctionBehindRider(junction, rider: pastJunction,
                   approachHeading: 90, distanceAhead: 0), "reject junction behind eastbound rider")
        expect(!IndoorRouteCommitPolicy.junctionBehindRider(junction, rider: junction,
                   approachHeading: 0, distanceAhead: 0), "exact junction input remains valid")
        expect(!IndoorRouteCommitPolicy.junctionBehindRider(junction, rider: pastJunction,
                   approachHeading: 270, distanceAhead: 0), "junction genuinely ahead remains valid")
        expect(!graph.junctions(on: [pastJunction, east], approachHeading: 90).contains(where: { $0.id == 2 }),
               "passed T junction is not projected into future route")
        let t: Set<IndoorTurnDirection> = [.left, .right]
        expect(IndoorTurnDirection.automatic(available: t, hasDestination: true, planned: .right, randomRight: false) == .right,
               "destination route overrides random choice")
        expect(IndoorTurnDirection.automatic(available: t, hasDestination: false, planned: .right, randomRight: false) == .right &&
               IndoorTurnDirection.automatic(available: t, hasDestination: false, planned: .left, randomRight: true) == .left,
               "a displayed free-ride T junction must never randomly change sides")
        expect(IndoorTurnDirection.automatic(available: Set(IndoorTurnDirection.allCases), hasDestination: false, planned: .left, randomRight: false) == .straight,
               "free riding overrides provisional turns when a straight exit is available")
        expect(IndoorTurnDirection.automatic(available: [.straight, .right], hasDestination: false,
                                              planned: .left, randomRight: true) == .straight,
               "missing OSM geometry cannot authorize a different free-ride exit")
        expect(IndoorTurnDirection.automatic(available: t, hasDestination: false, planned: nil, randomRight: true) == nil,
               "unknown plan does not authorize an automatic direction")
        for direction in IndoorTurnDirection.allCases {
            expect(!IndoorRouteCommitPolicy.permitsBranchReplacement(requested: direction, explicitInput: false, candidate: direction),
                   "background OSM events cannot authorize a route replacement")
            expect(IndoorRouteCommitPolicy.permitsBranchReplacement(requested: direction, explicitInput: true, candidate: direction),
                   "explicit rider input permits its matching branch")
        }
        expect(!IndoorRouteCommitPolicy.permitsBranchReplacement(requested: .straight, explicitInput: true, candidate: .right),
               "explicit straight cannot be overridden by a planned right turn")
        expect(IndoorRouteCommitPolicy.guidedBufferMeters(speedKmh: 144) >= 1_200,
               "a 144 km/h demo needs at least 30 seconds of committed road")
        expect(IndoorRouteCommitPolicy.guidedBufferMeters(speedKmh: 0) == 260,
               "standstill retains a modest buffer")
        let goal = CLLocationCoordinate2D(latitude: 48.003, longitude: 9)
        let farEast = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.006)
        let farNorth = CLLocationCoordinate2D(latitude: 48.003, longitude: 9.006)
        let rejoin = [east, farEast, farNorth, north, junction, goal]
        expect(IndoorRouteCommitPolicy.validGoalContinuation(prefix: route, candidate: rejoin, goal: goal),
               "a forward detour may legally rejoin or cross earlier roads")
        expect(!IndoorRouteCommitPolicy.validGoalContinuation(prefix: route,
               candidate: [east, junction, goal], goal: goal),
               "an immediate return along the selected branch must not override the turn")
        expect(!IndoorRouteCommitPolicy.validGoalContinuation(prefix: route,
               candidate: [junction, goal], goal: goal),
               "a disconnected continuation cannot be installed")
        expect(!IndoorRouteCommitPolicy.validGoalContinuation(prefix: route,
               candidate: [east, farEast], goal: goal),
               "a route that ends before the destination is not complete")
        let turnRider = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.001)
        let originalForward = [turnRider, east, farEast]
        let firstReverse = IndoorRouteCommitPolicy.reversalPrefix(rider: turnRider,
            route: route, index: 1, previousForward: [], history: [], heading: 270, meters: 80)
        expect(firstReverse.count > 1 && IndoorRouteCommitPolicy.departureMatches(firstReverse, heading: 270),
               "manual U-turn takes the known reverse road")
        let doubleReverse = IndoorRouteCommitPolicy.reversalPrefix(rider: turnRider,
            route: firstReverse, index: 0, previousForward: originalForward, history: [],
            heading: 90, meters: 80)
        expect(doubleReverse.count > 1 && IndoorRouteCommitPolicy.departureMatches(doubleReverse, heading: 90),
               "two immediate U-turns restore the previous forward direction")
        expect(IndoorRouteCommitPolicy.validGoalContinuation(prefix: [turnRider],
            candidate: [turnRider, east, farEast, farNorth, goal], goal: goal, departureHeading: 90),
               "a reversal with no known prefix can request the complete goal route")
        expect(!IndoorRouteCommitPolicy.validGoalContinuation(prefix: [turnRider],
            candidate: [turnRider, junction, goal], goal: goal, departureHeading: 90),
               "a stale direction must not undo the latest U-turn")
        expect(graph.confirmedDeadEndReturn(at: junction, incomingHeading: 0) == nil,
               "a connected junction is not an automatic U-turn")
        expect(graph.confirmedDeadEndReturn(at: turnRider, incomingHeading: 90) == nil,
               "a buffer endpoint in the middle of a road is not a terminal")
        let lockedTail = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.004)
        let extendedRoute = IndoorRouteCommitPolicy.appendContinuation(
            current: route, requestedPrefix: route, start: east,
            continuation: [east, lockedTail], maximumJoinGap: 15)
        expect(extendedRoute?.count == 4 && IndoorRouteCommitPolicy.sameRoute(Array((extendedRoute ?? []).prefix(3)), route),
               "automatic extension must preserve the entire published prefix")
        let differentJunction = CLLocationCoordinate2D(latitude: 48.0005, longitude: 9.001)
        expect(IndoorRouteCommitPolicy.appendContinuation(
            current: [origin, differentJunction, east], requestedPrefix: route, start: east,
            continuation: [east, lockedTail], maximumJoinGap: 15) == nil,
               "a stale routing response must not be accepted even when the endpoint matches")
        expect(IndoorRouteCommitPolicy.appendContinuation(
            current: route, requestedPrefix: route, start: east,
            continuation: [junction, lockedTail], maximumJoinGap: 15) == nil,
               "a continuation must start at the actual route end")
        expect(IndoorTurnDirection.automatic(available: Set(IndoorTurnDirection.allCases), hasDestination: true, planned: .left, randomRight: true) == .left,
               "guided ride follows the planned turn, even with a straight road")
        expect(IndoorTurnDirection.automatic(available: [.straight, .right], hasDestination: true,
                                              planned: .left, randomRight: true) == nil,
               "a missing planned branch must not silently change a destination route")
        if let intersection = choices.first {
            let left = graph.bufferedBranch(at: intersection, direction: .left, length: 1_150)
            let right = graph.bufferedBranch(at: intersection, direction: .right, length: 1_150)
            expect((left?.coordinates.last?.longitude ?? 10) < 9 &&
                   (right?.coordinates.last?.longitude ?? 0) > 9,
                   "both preloaded branches retain their respective first turn")
            expect(graph.bufferedBranch(at: intersection, direction: .straight) == nil,
                   "preloading never invents a road through a T junction")
        }
        let longData = Data("""
        {"elements":[
          {"id":10,"nodes":[1,2],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":20,"nodes":[5,3,2,4,6],"geometry":[{"lat":48.001,"lon":8.980},{"lat":48.001,"lon":8.998},{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.002},{"lat":48.001,"lon":9.020}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let longGraph = try IndoorRoadNetwork.decode(longData, center: origin)
        if let intersection = longGraph.junctions(on: route, approachHeading: 0, branchLength: 100).first {
            let left = longGraph.bufferedBranch(at: intersection, direction: .left, length: 1_150)
            let right = longGraph.bufferedBranch(at: intersection, direction: .right, length: 1_150)
            expect((left?.coordinates.last?.longitude ?? 10) < 8.99 &&
                   (right?.coordinates.last?.longitude ?? 0) > 9.01,
                   "both available kilometre routes are prepared beyond the initial intersection")
        } else {
            expect(false, "long T-junction fixture must resolve")
        }
        let forward = graph.forwardPath(from: origin, heading: 0)
        expect((forward?.count ?? 0) >= 3, "rolling route follows connected roads through T")
        let exitData = Data("""
        {"elements":[
          {"id":10,"nodes":[1,2],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":20,"nodes":[2,3,5],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":8.998},{"lat":48.001,"lon":8.980}],"tags":{"highway":"residential"}},
          {"id":21,"nodes":[2,7,8],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.0018,"lon":8.998},{"lat":48.012,"lon":8.980}],"tags":{"highway":"residential"}},
          {"id":30,"nodes":[2,4],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.001}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let exitGraph = try IndoorRoadNetwork.decode(exitData, center: origin)
        let options = exitGraph.junctions(on: [origin, junction], approachHeading: 0).first
        expect(options?.branches[.right] == nil, "known cul-de-sac is not offered")
        expect(options?.allBranches.filter { $0.direction == .left }.count == 2,
               "two exits on the same side are preserved")
        let terminal = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.001)
        expect(exitGraph.isDeadEnd(at: terminal, heading: 90), "terminal node requires return")
        let confirmedReturn = exitGraph.confirmedDeadEndReturn(at: terminal, incomingHeading: 90)
        expect(confirmedReturn?.count == 2 &&
               IndoorRouteCommitPolicy.departureMatches(confirmedReturn ?? [], heading: 270),
               "confirmed terminal provides the actual reverse OSM edge")
        // The route builder must not prefer a viable side road over an
        // existing straight street just because its ID or length differs.
        let straightData = Data("""
        {"elements":[
          {"id":11,"nodes":[1,2],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":12,"nodes":[2,3],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.002,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":13,"nodes":[2,4,5],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.003},{"lat":48.001,"lon":9.03}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let straightGraph = try IndoorRoadNetwork.decode(straightData, center: origin)
        let straightTerminal = CLLocationCoordinate2D(latitude: 48.002, longitude: 9)
        let straightPath = straightGraph.forwardPath(from: origin, heading: 0, length: 1_000)
        expect(straightPath?.last.map { IndoorDeadEndRecovery.distance($0, straightTerminal) < 1 } == true,
               "straight remains the default even when the street ends later")
        let straightJunction = straightGraph.junctions(on: [origin, junction, east], approachHeading: 0).first
        expect(straightJunction?.branches[.straight] != nil,
               "a legal straight exit cannot disappear merely because it ends later")
        expect(straightGraph.confirmedDeadEndReturn(at: straightTerminal, incomingHeading: 0) != nil,
               "a straight cul-de-sac is recovered at its true end")
        let a = IndoorTurnChoiceID(junction: 2, entry: 3)
        let b = IndoorTurnChoiceID(junction: 2, entry: 7)
        expect(IndoorTurnSelection.next(current: nil, candidates: [a,b]) == a, "first press")
        expect(IndoorTurnSelection.next(current: a, candidates: [a,b]) == b, "cycle")
        expect(IndoorTurnSelection.next(current: b, candidates: [a,b]) == a, "wrap")
        expect(IndoorTurnSelection.shouldCancel(current: .left, input: .right), "opposite cancels")
        expect(IndoorTurnSelection.shouldCancel(current: .left, input: .straight), "straight cancels")
        expect(!IndoorTurnSelection.shouldCancel(current: .left, input: .left), "same side cycles")
        let midway = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.0005)
        let onward = CLLocationCoordinate2D(latitude: 48.002, longitude: 9)
        let back = IndoorDeadEndRecovery.returnLeg(branch: [junction, midway, terminal], onward: [junction, onward])
        expect(back.count == 4, "reverse leg plus onward path")
        expect(IndoorDeadEndRecovery.distance(back[0], terminal) < 0.1 &&
               IndoorDeadEndRecovery.distance(back[1], midway) < 0.1 &&
               IndoorDeadEndRecovery.distance(back[2], junction) < 0.1 &&
               IndoorDeadEndRecovery.distance(back[3], onward) < 0.1,
               "recovery goes back to junction and then toward goal")
        // A 12 m provider-centerline offset must not erase a real junction.
        // The connected incoming and outgoing OSM edges corroborate the match.
        let offsetData = Data("""
        {"elements":[
          {"id":101,"nodes":[100,200,300],"geometry":[{"lat":47.995,"lon":9.0},{"lat":48.001,"lon":9.0},{"lat":48.020,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":102,"nodes":[200,400],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":8.970}],"tags":{"highway":"cycleway"}},
          {"id":103,"nodes":[200,500],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.030}],"tags":{"highway":"cycleway"}}
        ]}
        """.utf8)
        let offsetGraph = try IndoorRoadNetwork.decode(offsetData, center: origin)
        let shifted = [
            CLLocationCoordinate2D(latitude: 48.0, longitude: 9.00016),
            CLLocationCoordinate2D(latitude: 48.004, longitude: 9.00016)
        ]
        let shiftedJunction = offsetGraph.junctions(on: shifted, approachHeading: 0).first
        expect(shiftedJunction?.id == 200 && shiftedJunction?.branches[.left] != nil &&
               shiftedJunction?.branches[.right] != nil, "offset provider route retains real OSM exits")
        expect(offsetGraph.displayRoads(around: junction).count >= 3,
               "base map renders neighborhood independently of active route")
        let far = CLLocationCoordinate2D(latitude: 49, longitude: 10)
        expect(offsetGraph.displayRoads(around: far).isEmpty,
               "no unrelated street geometry rendered")
        // Disconnected crossing ways do not share an OSM node and therefore
        // must never appear as an available junction.
        let bridgeData = Data("""
        {"elements":[
          {"id":201,"nodes":[10,11,12],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0},{"lat":48.004,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":202,"nodes":[13,14,15],"geometry":[{"lat":48.001,"lon":8.97},{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.03}],"tags":{"highway":"cycleway","bridge":"yes"}}
        ]}
        """.utf8)
        let bridge = try IndoorRoadNetwork.decode(bridgeData, center: origin)
        expect(bridge.junctions(on: [origin, CLLocationCoordinate2D(latitude: 48.004, longitude: 9)], approachHeading: 0).isEmpty,
               "bridge crossing is not a connected turning option")
        expect(bridge.displayRoads(around: junction).count == 2,
               "bridge and road still appear as real neighborhood geometry")
        // Pedestrian-only ways are cached/displayed, never promoted to
        // bicycle-routing edges merely because they exist in the database.
        let pedestrianData = Data("""
        {"elements":[
          {"id":401,"nodes":[41,42],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"track"}},
          {"id":402,"nodes":[42,43],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.001}],"tags":{"highway":"footway","bicycle":"no"}}
        ]}
        """.utf8)
        let pedestrianGraph = try IndoorRoadNetwork.decode(pedestrianData, center: origin)
        expect(pedestrianGraph.roadCount == 2 && pedestrianGraph.roads.count == 1,
               "store and display footway, but do not use prohibited way in bicycle graph")
        expect(pedestrianGraph.displayRoads(around: junction).count == 2,
               "both field road and footpath appear in minimap")
        // Test the durable region store with a tiny limit; no network needed.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BikeXercise-OSM-Test-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = OSMRegionDiskStore(directory: directory, limitBytes: 120)
        let second = CLLocationCoordinate2D(latitude: 48.02, longitude: 9)
        let third = CLLocationCoordinate2D(latitude: 48.04, longitude: 9)
        let dataA = Data(repeating: 1, count: 40)
        let dataB = Data(repeating: 2, count: 40)
        let dataC = Data(repeating: 3, count: 70)
        let firstURL = try store.store(dataA, center: origin, radius: 600)
        let secondURL = try store.store(dataB, center: second, radius: 600)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: firstURL.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: secondURL.path)
        let reopened = OSMRegionDiskStore(directory: directory, limitBytes: 120)
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 2, bytes: 80),
               "cache survives a new store instance and reports actual bytes")
        let nearby = CLLocationCoordinate2D(latitude: 48.001, longitude: 9)
        let covering = reopened.covering(center: nearby, radius: 300)
        expect(!covering.isEmpty, "nearby area has complete required coverage")
        expect(covering.first?.url.resolvingSymlinksInPath().standardizedFileURL.path ==
               firstURL.resolvingSymlinksInPath().standardizedFileURL.path,
               "reuse the correct nearby area, independent of temporary-directory URL aliases")
        let boundary = CLLocationCoordinate2D(latitude: 48.004, longitude: 9)
        expect(reopened.covering(center: boundary, radius: 300).isEmpty,
               "partial coverage is not sufficient")
        reopened.touch(firstURL)
        _ = try reopened.store(dataC, center: third, radius: 600)
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 2, bytes: 110),
               "LRU eviction stays within byte budget")
        expect(FileManager.default.fileExists(atPath: firstURL.path) &&
               !FileManager.default.fileExists(atPath: secondURL.path),
               "least recently used region removed, recently revisited region retained")
        let savedData = try Data(contentsOf: firstURL)
        expect(savedData == dataA, "raw stored payload is unchanged")
        _ = try reopened.store(Data(repeating: 4, count: 20), center: origin, radius: 600)
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 2, bytes: 90),
               "same query area is replaced, not duplicated")
        do {
            _ = try reopened.store(Data(repeating: 9, count: 121), center: origin, radius: 600)
            expect(false, "oversized region must be refused")
        } catch { }
        try reopened.clear()
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 0, bytes: 0),
               "only dedicated region cache can be cleared")
        // OSM request construction, provider fallback, and strict HUD bounds.
        let attempts = OSMRequestPolicy.attempts(center: origin, radius: 950)
        expect(attempts.count == 3 && attempts[0].host == "overpass.private.coffee",
               "independent global and European providers")
        expect(attempts[1].host == "ovp.dresel.systems" && attempts[1].radius == 450 &&
               attempts[2].radius == 450, "fallback queries request a smaller area")
        let foreign = CLLocationCoordinate2D(latitude: -33.8, longitude: 151.2)
        expect(!OSMRequestPolicy.attempts(center: foreign, radius: 600).contains {
            $0.host == "ovp.dresel.systems"
        }, "European extract never claims global coverage")
        let request = try OSMRequestPolicy.request(center: origin, attempt: attempts[0])
        expect(request.httpMethod == "POST", "form-encoded Overpass POST")
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        var form = URLComponents()
        form.percentEncodedQuery = body
        let query = form.queryItems?.first(where: { $0.name == "data" })?.value ?? ""
        expect(query.contains("way(around:950,48.000000,9.000000)[\"highway\"]") &&
               query.hasSuffix("out body geom qt;"), "valid locale-independent Overpass query")
        expect(request.value(forHTTPHeaderField: "Content-Type")?.contains("application/x-www-form-urlencoded") == true,
               "form content type")
        expect(OSMRequestPolicy.startupRadius(hasCoverage: false, speedKmh: 75) == 300,
               "fast initial local request, even at demo speed")
        expect(OSMRequestPolicy.startupRadius(hasCoverage: true, speedKmh: 75) > 700,
               "faster travel prefetches greater coverage")
        expect(OSMRequestPolicy.cooldown(status: 429, retryAfter: "5") == 30 &&
               OSMRequestPolicy.cooldown(status: 429, retryAfter: "120") == 120,
               "honor rate limit and Retry-After")
        expect(OSMRequestPolicy.minimapWidth(screenWidth: 390) == 195 &&
               OSMRequestPolicy.minimapWidth(screenWidth: 844) == 422,
               "entire HUD limited to half screen width")
        let incomplete = Data("""
        {"elements":[
          {"id":601,"nodes":[61,62,63],"geometry":[{"lat":48.0,"lon":9.0},null,{"lat":48.002,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":602,"nodes":[62,64],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.002}],"tags":{"highway":"cycleway"}}
        ]}
        """.utf8)
        let validRemainder = try IndoorRoadNetwork.decode(incomplete, center: origin)
        expect(validRemainder.roadCount == 1, "null geometry does not break all valid roads or invent a connection")
        do {
            _ = try IndoorRoadNetwork.decode(Data("{\"elements\":[],\"remark\":\"runtime error: Query timed out\"}".utf8), center: origin)
            expect(false, "partial timeout response is not complete coverage")
        } catch {
            expect(OSMDownloadFailure.reason(error).contains("Abfragezeit"), "diagnose Overpass timeout")
        }
        expect(OSMDownloadFailure.reason(URLError(.notConnectedToInternet)) == "Keine Internetverbindung",
               "offline diagnosis is not a blanket OSM outage")
        // BX-026: decoded OSM split-way ring, directed bicycle access,
        // full exit path and completion beyond the circle.
        func circleGraph(reverse: Bool = false, missing: Bool = false,
                         prohibitedLeft: Bool = false,
                         shortIncoming: Bool = false) throws -> IndoorRoadNetwork {
            let positions: [Int: [String: Double]] = [
                1:["lat":48.0000,"lon":9.0000], 2:["lat":48.0001,"lon":9.00015],
                3:["lat":48.0002,"lon":9.0000], 4:["lat":48.0001,"lon":8.99985],
                11:["lat":47.9997,"lon":9.0000], 12:["lat":48.0001,"lon":9.0005],
                13:["lat":48.0005,"lon":9.0000], 14:["lat":48.0001,"lon":8.9995],
                15:["lat":47.9999892,"lon":9.0000]]
            func way(_ id: Int, _ nodes: [Int], _ tags: [String: String]) -> [String: Any] {
                ["id":id, "nodes":nodes, "geometry":nodes.map { positions[$0]! }, "tags":tags]
            }
            let ring = ["highway":"residential", "junction":"roundabout", "oneway":reverse ? "-1" : "yes"]
            var ways = [way(10,[1,2,3],ring), way(11,shortIncoming ? [11,15,1] : [11,1],["highway":"residential"]),
                        way(12,[2,12],["highway":"residential"]), way(13,[3,13],["highway":"residential"]),
                        way(14,[4,14],["highway":"residential","bicycle":prohibitedLeft ? "no" : "yes"])]
            if !missing { ways.append(way(15,[3,4,1],ring)) }
            return try IndoorRoadNetwork.decode(JSONSerialization.data(withJSONObject:["elements":ways]), center:origin)
        }
        let circle = try circleGraph()
        let exits = circle.roundaboutBranches(entry:1, incoming:11, approachHeading:0)
        let right = IndoorRoadNetwork.selectRoundaboutBranch(.right, from: exits)
        let straight = IndoorRoadNetwork.selectRoundaboutBranch(.straight, from: exits)
        let left = IndoorRoadNetwork.selectRoundaboutBranch(.left, from: exits)
        expect(right?.nodeIDs == [1,2,12], "ring right keeps exact exit")
        expect(straight?.nodeIDs == [1,2,3,13], "ring straight keeps full arc")
        expect(left?.nodeIDs == [1,2,3,4,14], "ring left keeps full directed arc")
        expect(exits.count == 3 && exits.allSatisfy {
            $0.completionMeters > $0.ringMeters && Set($0.nodeIDs).count == $0.nodeIDs.count
        }, "ring completion outside and no full lap")
        expect(right?.exitRingNodeID == 2 && left?.exitRingNodeID == 4, "distinct exit identities")
        expect(circle.roundaboutBranches(entry:2, incoming:1, approachHeading:0).isEmpty,
               "ring interior cannot become a new entry")
        let opposite = try circleGraph(reverse:true)
        expect(IndoorRoadNetwork.selectRoundaboutBranch(.right,
            from:opposite.roundaboutBranches(entry:1,incoming:11,approachHeading:0))?.nodeIDs == [1,4,3,2,12],
            "reverse one-way ring uses legal directed arc")
        let incompleteCircle = try circleGraph(missing:true)
        expect(incompleteCircle.roundaboutBranches(entry:1,incoming:11,approachHeading:0).isEmpty,
               "incomplete ring cannot prove exit")
        let restrictedCircle = try circleGraph(prohibitedLeft:true)
        expect(IndoorRoadNetwork.selectRoundaboutBranch(.left,from:
            restrictedCircle.roundaboutBranches(entry:1,incoming:11,approachHeading:0)) == nil,
            "bicycle-prohibited exit never offered")
        let approachRoute = [CLLocationCoordinate2D(latitude:47.9997, longitude:9.0000),
            CLLocationCoordinate2D(latitude:48.0000, longitude:9.0000),
            CLLocationCoordinate2D(latitude:48.0001, longitude:9.00015),
            CLLocationCoordinate2D(latitude:48.0002, longitude:9.0000),
            CLLocationCoordinate2D(latitude:48.0001, longitude:8.99985),
            CLLocationCoordinate2D(latitude:48.0001, longitude:8.9995)]
        let shortApproach = try circleGraph(shortIncoming:true)
        let shortJunctions = shortApproach.junctions(on: approachRoute, approachHeading:0)
        expect(shortJunctions.filter { $0.isRoundabout }.map { $0.id } == [1],
               "short final OSM edge still proves outside entry")
        expect(shortJunctions.first(where: { $0.isRoundabout })?.branches[.left]?.roundabout?.nodeIDs == [1,2,3,4,14],
               "short entry keeps complete selected arc")
        let shortInside = shortApproach.junctions(on:Array(approachRoute.dropFirst(2)), approachHeading:-45)
        expect(!shortInside.contains { [Int64(2),3,4].contains($0.id) },
               "short-entry fix never opens internal ring decisions")
        let shortIncomplete = try circleGraph(missing:true,shortIncoming:true)
        expect(shortIncomplete.junctions(on:approachRoute,approachHeading:0).contains {
            $0.id == 1 && $0.isRoundabout && $0.allBranches.isEmpty
        }, "short entry on incomplete graph stays unconfirmed")
        let ringJunctions = circle.junctions(on: approachRoute, approachHeading: 0)
        expect(ringJunctions.filter { $0.isRoundabout }.map { $0.id } == [1],
               "only directed outside entry becomes a ring junction")
        expect(!ringJunctions.contains { [Int64(2),3,4].contains($0.id) },
               "internal ring nodes never become ordinary decisions")
        if let entry = ringJunctions.first(where: { $0.isRoundabout }),
           let leftBranch = entry.branches[.left],
           let buffered = circle.bufferedBranch(at: entry, branch: leftBranch) {
            expect(leftBranch.roundabout?.nodeIDs == [1,2,3,4,14], "junction offers complete left arc")
            expect(buffered.roundabout?.nodeIDs == leftBranch.roundabout?.nodeIDs,
                   "buffer never reconstructs selected ring exit")
            expect(entry.branches[.right]?.entryNodeID != leftBranch.entryNodeID,
                   "distinct exit choice identities")
            expect(!entry.isT, "ring cannot enter ordinary T preload")
        } else { expect(false, "ring entry and buffered exit available") }
        let incompleteApproaches = incompleteCircle.junctions(on: approachRoute, approachHeading:0)
        expect(incompleteApproaches.contains { $0.id == 1 && $0.isRoundabout && $0.allBranches.isEmpty },
               "incomplete graph retains proven entry without invented exit")
        let inside = circle.junctions(on: Array(approachRoute.dropFirst(2)), approachHeading: -45)
        expect(!inside.contains { [Int64(2),3,4].contains($0.id) },
               "starting inside ring does not create false exit decision")
        let eastEntry = circle.roundaboutBranches(entry:2,incoming:12,approachHeading:-90)
        expect(IndoorRoadNetwork.selectRoundaboutBranch(.straight,from:eastEntry)?.exitNodeID == 14,
               "exit relative to original approach")
        print("Indoor road network, OSM request policy, HUD width and persistent cache self-test passed")
    }
}
