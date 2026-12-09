import Foundation

@main struct HealthExportReconciliationSelfTest {
    static func main() throws {
        var n = 0
        func check(_ actual: Bool, _ label: String) { precondition(actual, label); n += 1 }
        let rideID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let workoutID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        let routeID = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!
        let wrongID = UUID(uuidString: "00000000-0000-4000-8000-000000000004")!
        let source = "de.p1337.LoRaLab"
        let ready = HealthExportCheckpoint(rideID: rideID, hasRoute: true)
        var wp = ready; wp.phase = .workoutPending
        var ws = wp; ws.phase = .workoutSaved; ws.workoutID = workoutID
        var rp = ws; rp.phase = .routePending
        var done = rp; done.phase = .complete; done.routeID = routeID
        var removed = ws; removed.phase = .removed
        let remoteWorkout = HealthExportRemoteObject(id: workoutID, sourceBundleID: source, syncID: ready.workoutSyncID, syncVersion: 1, parentWorkoutID: nil)
        let remoteRoute = HealthExportRemoteObject(id: routeID, sourceBundleID: source, syncID: ready.routeSyncID, syncVersion: 1, parentWorkoutID: workoutID)
        func plan(_ s: HealthExportCheckpoint, _ w: HealthExportObservation = .notFound, _ r: HealthExportObservation = .notFound, eligible: Bool = true, enabled: Bool = true, available: Bool = true, wa: Bool = true, ra: Bool = true) -> HealthExportDecision {
            HealthExportReconciliation.next(s, eligible: eligible, exportEnabled: enabled, healthAvailable: available, workoutWriteAuthorized: wa, routeWriteAuthorized: ra, workout: w, route: r)
        }
        check(ready.workoutSyncID != ready.routeSyncID, "distinct stable IDs")
        check(ready.workoutSyncID.hasSuffix(rideID.uuidString.lowercased()), "local identity")
        for s in [ready,wp,ws,rp,done,removed] {
            check(s.isValid, "valid checkpoint")
            let data = try JSONEncoder().encode(s)
            let restored = try JSONDecoder().decode(HealthExportCheckpoint.self, from: data)
            check(restored == s, "persistent checkpoint roundtrip")
        }
        check(plan(ready) == .saveWorkout(syncID: ready.workoutSyncID, version: 1, pending: wp), "initial workout")
        check(plan(wp, .found(workoutID)) == .persist(ws), "recover success after crash")
        check(plan(ready, .found(workoutID)) == .persist(ws), "recover old export")
        check(plan(wp) == .wait("workoutWriteUncertain"), "ambiguous write never duplicates")
        check(plan(ws, .found(workoutID)) == .saveRoute(workoutID: workoutID, syncID: ready.routeSyncID, version: 1, pending: rp), "route only")
        check(plan(rp, .found(workoutID), .found(routeID)) == .persist(done), "recover route after crash")
        check(plan(ws, .found(workoutID), .found(routeID)) == .persist(done), "adopt route")
        check(plan(rp, .found(workoutID)) == .wait("routeWriteUncertain"), "never blindly repeat route")
        check(plan(ws) == .persist(removed), "deleted workout not recreated")
        check(plan(rp) == .persist(removed), "deleted parent not recreated")
        check(plan(removed) == .noAction, "permanent no resurrection")
        check(plan(done) == .noAction, "complete no re-export")
        check(plan(ws, .found(wrongID)) == .wait("workoutIdentityConflict"), "wrong parent")
        check(plan(ready, eligible: false) == .wait("rideNotVerified"), "eligibility")
        check(plan(ready, enabled: false) == .wait("exportNotEnabled"), "import consent is not export consent")
        check(plan(ready, available: false) == .wait("healthUnavailable"), "locked/unsupported")
        check(plan(ready, wa: false) == .wait("workoutAuthorization"), "write denied")
        check(plan(ws, .found(workoutID), ra: false) == .wait("routeAuthorization"), "route denied")
        check(plan(ws, .found(workoutID), wa: false) == .saveRoute(workoutID: workoutID, syncID: ready.routeSyncID, version: 1, pending: rp), "separate route permission")
        check(plan(ready, .unavailable) == .wait("workoutLookupUncertain"), "query error")
        check(plan(wp, .ambiguous) == .wait("workoutLookupUncertain"), "query conflict")
        check(plan(ws, .found(workoutID), .unavailable) == .wait("routeLookupUncertain"), "route query error")
        check(plan(rp, .found(workoutID), .ambiguous) == .wait("routeLookupUncertain"), "route conflict")
        check(HealthExportReconciliation.definitelyNotSubmitted(wp) == ready, "proven preflight retry")
        check(HealthExportReconciliation.definitelyNotSubmitted(rp) == ws, "route retry only")
        check(HealthExportReconciliation.definitelyNotSubmitted(done) == nil, "no reset completed")
        var noRoute = HealthExportCheckpoint(rideID: rideID, hasRoute: false); noRoute.phase = .workoutSaved; noRoute.workoutID = workoutID
        var noRouteDone = noRoute; noRouteDone.phase = .complete
        check(plan(noRoute, .found(workoutID)) == .persist(noRouteDone), "real workout without GPS")
        var corrupt = ws; corrupt.workoutID = nil
        check(plan(corrupt) == .wait("invalidCheckpoint"), "corrupt state")
        func obs(_ items: [HealthExportRemoteObject]?, complete: Bool = true, parent: UUID? = nil, route: Bool = false) -> HealthExportObservation {
            HealthExportReconciliation.observation(items, completeOwnSourceLookup: complete, expectedSource: source, expectedSyncID: route ? ready.routeSyncID : ready.workoutSyncID, parent: parent)
        }
        check(obs(nil) == .unavailable, "no query")
        check(obs([], complete: false) == .unavailable, "incomplete lookup never proves absence")
        check(obs([]) == .notFound, "successful own lookup")
        check(obs([remoteWorkout]) == .found(workoutID), "own workout")
        check(obs([remoteWorkout, remoteWorkout]) == .ambiguous, "duplicate")
        check(obs([remoteRoute], parent: workoutID, route: true) == .found(routeID), "exact parent")
        check(obs([remoteRoute], parent: wrongID, route: true) == .ambiguous, "wrong route parent")
        let forged = HealthExportRemoteObject(id: wrongID, sourceBundleID: "com.other.app", syncID: ready.workoutSyncID, syncVersion: 1, parentWorkoutID: nil)
        let newer = HealthExportRemoteObject(id: wrongID, sourceBundleID: source, syncID: ready.workoutSyncID, syncVersion: 2, parentWorkoutID: nil)
        check(obs([forged]) == .ambiguous, "foreign collision never triggers write")
        check(obs([newer]) == .ambiguous, "unknown version not absence")
        check(obs([remoteWorkout,forged]) == .ambiguous, "foreign collision requires reconciliation")
        check(HealthExportReconciliation.isOwnImportEcho(remoteWorkout, expectedSource: source, localRideIDs: [rideID]), "own local echo")
        for object in [forged, newer, remoteRoute] { check(!HealthExportReconciliation.isOwnImportEcho(object, expectedSource: source, localRideIDs: [rideID]), "not own echo") }
        check(!HealthExportReconciliation.isOwnImportEcho(remoteWorkout, expectedSource: source, localRideIDs: []), "retain remote data if local absent")
        check(HealthExportReconciliation.ownImportRideID(remoteWorkout, expectedSource: source) == rideID, "canonical local identity")
        check(HealthExportReconciliation.ownImportRideID(remoteWorkout, expectedSource: "") == nil, "missing source")
        for object in [forged, newer, remoteRoute] {
            check(HealthExportReconciliation.ownImportRideID(object, expectedSource: source) == nil, "reject noncanonical source/version/route")
        }
        for syncID: String? in [nil, "", ready.workoutSyncID.uppercased(), ready.workoutSyncID + "-extra", ready.routeSyncID] {
            let object = HealthExportRemoteObject(id: workoutID, sourceBundleID: source, syncID: syncID, syncVersion: 1, parentWorkoutID: nil)
            check(HealthExportReconciliation.ownImportRideID(object, expectedSource: source) == nil, "malformed or route identifier")
        }
        let nilVersion = HealthExportRemoteObject(id: workoutID, sourceBundleID: source, syncID: ready.workoutSyncID, syncVersion: nil, parentWorkoutID: nil)
        check(HealthExportReconciliation.ownImportRideID(nilVersion, expectedSource: source) == nil, "missing version")
        // Model the two reads around an asynchronous route fetch: the second
        // must use current archive membership rather than the first snapshot.
        for before in [false, true] { for after in [false, true] {
            let initial: Set<UUID> = before ? [rideID] : []
            let latest: Set<UUID> = after ? [rideID] : []
            check(HealthExportReconciliation.isOwnImportEcho(remoteWorkout, expectedSource: source, localRideIDs: initial) == before, "initial archive state")
            check(HealthExportReconciliation.isOwnImportEcho(remoteWorkout, expectedSource: source, localRideIDs: latest) == after, "current archive state at save")
        } }
        // Combinatorial no-write checks: terminal, wrong permission, unavailable,
        // and unverified ride must never yield a HealthKit write action.
        let observations: [HealthExportObservation] = [.unavailable,.notFound,.ambiguous,.found(workoutID)]
        for s in [ready,wp,ws,rp,done,removed] {
            for w in observations { for r in observations {
                for e in [false,true] { for enabled in [false,true] { for a in [false,true] { for wa in [false,true] { for ra in [false,true] {
                    let d = plan(s,w,r,eligible:e,enabled:enabled,available:a,wa:wa,ra:ra)
                    switch d {
                    case .saveWorkout(_,_,let pending):
                        check(e && enabled && a && wa && s.phase == .ready && w == .notFound && pending == wp, "workout gate")
                    case .saveRoute(let parent,_,_,let pending):
                        check(e && enabled && a && ra && s.phase == .workoutSaved && w == .found(workoutID) && r == .notFound && parent == workoutID && pending == rp, "route gate")
                    default: check(true, "no write")
                    }
                } } } } }
            } }
        }
        print("\(n)/\(n) Health export reconciliation assertions passed")
    }
}
