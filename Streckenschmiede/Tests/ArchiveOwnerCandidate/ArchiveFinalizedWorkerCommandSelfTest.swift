import Foundation

@main enum ArchiveFinalizedWorkerCommandSelfTest {
    static func main() throws {
        let fm = FileManager.default
        guard let fixture = ProcessInfo.processInfo.environment["BX_FIXTURE_ROOT"], !fixture.isEmpty else { fatalError("isolated fixture required") }
        let root = URL(fileURLWithPath:fixture).appendingPathComponent("command",isDirectory:true)
        let docs = root.appendingPathComponent("Documents",isDirectory:true)
        try fm.createDirectory(at:docs,withIntermediateDirectories:true)
        let index = root.appendingPathComponent("index.json"), session = root.appendingPathComponent("session.json")
        let start = Date(timeIntervalSince1970:1_800_000_000.123456), end = start.addingTimeInterval(60)
        let p = RideSample(latitude:48,longitude:9,altitude:123,horizontalAccuracy:4,verticalAccuracy:-1,speedMetersPerSecond:2,courseDegrees:-1,timestamp:start.addingTimeInterval(1),cadenceRpm:0,powerWatts:0)
        #if BX_NATIVE_ARCHIVE_WORKER
        let data = try RideSampleGPXMapper.encode(samples: [p])
        #else
        let data = Data("synthetic-GPX-no-personal-data".utf8)
        #endif
        // The assertion compares byte sequences of separately encoded identical
        // synthetic snapshots. Canonical key ordering keeps that comparison deterministic.
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        var count=0
        func check(_ actual: @autoclosure () throws -> Bool,_ why:String) rethrows {
            guard try actual() else { fatalError(why) }; count += 1
        }
        func reject(_ why:String,_ run:() throws -> Void) {
            do { try run(); fatalError("must reject: \(why)") } catch { count += 1 }
        }
        func snapshot(_ id:UUID) -> RideSessionSnapshot {
            .init(schemaVersion:1,rideID:id,phase:.finished,startedAt:start,stateChangedAt:end,endedAt:end,accumulatedRidingSeconds:50,accumulatedPausedSeconds:10,distanceMeters:42,maximumSpeedKmh:10,latestSpeedKmh:0,ascentMeters:0,descentMeters:0,samples:[p])
        }
        func save(_ s:RideSessionSnapshot) throws { try encoder.encode(s).write(to:session,options:.atomic) }
        func command(_ input:ArchiveFinalizedSnapshotInput,_ lease:ArchiveCommitLeaseGate.Lease) -> ArchiveFinalizedWorkerCommand {
            .init(input:input,lease:lease,documents:docs,archiveURL:index,now:end,newDayIdentifier:"synthetic")
        }
        let a=snapshot(UUID()); try save(a)
        let frozen=try ArchiveFinalizedSnapshotInput(snapshot:a,storeURL:session)
        var gate=ArchiveCommitLeaseGate()
        let lease=gate.begin(owner:a.rideID,ownership:.verified([a.rideID]),durableSnapshotVerified:true)!
        let worker=command(frozen,lease)
        let before=try Data(contentsOf:session)
        var encodeCalls=0
        let receipt=try worker.execute { samples in
            check(samples == a.samples,"only frozen samples reach encoder"); encodeCalls+=1
            #if BX_NATIVE_ARCHIVE_WORKER
            return try RideSampleGPXMapper.encode(samples: samples)
            #else
            return data
            #endif
        }
        check(encodeCalls==1,"one encoding")
        check(receipt.lease==lease && receipt.commit.rideID==a.rideID,"exact lease receipt")
        try check(Data(contentsOf:receipt.commit.gpxURL)==data,"same GPX bytes")
        #if BX_NATIVE_ARCHIVE_WORKER
        let points = try GPXCodec.parse(data: data).primaryRoutePoints
        check(points.count == 1 && points[0].extensions.powerWatts == 0 && points[0].extensions.cadenceRpm == 0 && points[0].elevationMeters == nil, "production GPX preserves measured zeros and unknown altitude")
        #endif
        try check(Data(contentsOf:session)==before,"worker never clears or rewrites session")
        let rows=try RideArchiveStore.loadVerifiedForInventory(storeURL:index)
        check(rows.count==1 && rows[0].rideID==a.rideID && rows[0].totalSeconds==60 && rows[0].ridingSeconds==50 && rows[0].pausedSeconds==10,"correct archive metrics")
        try check(UnifiedRideStore.healthOriginalSamples(rideID:a.rideID) == .available(frozen.original),"real SQLite original readback")
        let again=try worker.execute { _ in data }
        check(again.commit.gpxURL==receipt.commit.gpxURL,"idempotent exact replay")
        try check(RideArchiveStore.loadVerifiedForInventory(storeURL:index).count==1,"no duplicate archive")
        check(!gate.permitsOtherArchiveMutation,"lease remains until main completion")
        check(gate.finish(lease,receipt:receipt,currentOwner:a.rideID,ownership:.verified([a.rideID]),sameDurableSnapshot:frozen.matchesCurrent(a)) == .clearAuthorized,"matching receipt authorizes only main owner")
        // A separate lease for another ride cannot encode or create any files.
        let b=snapshot(UUID()); try save(b)
        let inputB=try ArchiveFinalizedSnapshotInput(snapshot:b,storeURL:session)
        var wrongGate=ArchiveCommitLeaseGate(); let wrong=wrongGate.begin(owner:a.rideID,ownership:.verified([a.rideID]),durableSnapshotVerified:true)!
        var invalidEncodes=0
        reject("wrong lease") { _=try command(inputB,wrong).execute { _ in invalidEncodes+=1;return data } }
        check(invalidEncodes==0,"wrong lease rejected before encoding")
        let leaseB=gate.begin(owner:b.rideID,ownership:.verified([b.rideID]),durableSnapshotVerified:true)!
        let workerB=command(inputB,leaseB)
        var changed=b;changed.distanceMeters+=1;try save(changed)
        let altered=try Data(contentsOf:session)
        reject("stale snapshot before encoder") { _=try workerB.execute { _ in invalidEncodes+=1;return data } }
        check(invalidEncodes==0,"stale before encode")
        try check(Data(contentsOf:session)==altered,"stale data preserved")
        try save(b)
        reject("snapshot changes while encoding") { _=try workerB.execute { _ in try save(changed);return data } }
        try check(UnifiedRideStore.healthOriginalSamples(rideID:b.rideID) == .missing,"no sidecar for stale input")
        try check(RideArchiveStore.loadVerifiedForInventory(storeURL:index).count==1,"no stale archive row")
        try check(Data(contentsOf:session)==altered,"changed session not repaired")
        check(gate.finish(leaseB,receipt:nil,currentOwner:b.rideID,ownership:.verified([b.rideID]),sameDurableSnapshot:false) == .preserveSession,"failed worker retains main state")
        try save(b)
        let retry=gate.begin(owner:b.rideID,ownership:.verified([b.rideID]),durableSnapshotVerified:true)!
        let r=try command(inputB,retry).execute { _ in data }
        check(r.lease==retry,"fresh retry generation")
        try check(UnifiedRideStore.healthOriginalSamples(rideID:b.rideID) == .available(inputB.original),"retry persists original")
        check(gate.finish(retry,receipt:r,currentOwner:b.rideID,ownership:.verified([b.rideID]),sameDurableSnapshot:true) == .clearAuthorized,"retry permits clear")
        // Tombstone survives and blocks resurrection by an old snapshot.
        let adapter=HealthOriginalArchiveOwnerAdapter(documents:docs,archiveURL:index)
        let row=try RideArchiveStore.loadVerifiedForInventory(storeURL:index).first{$0.rideID==b.rideID}!
        _=try adapter.delete(row,ownership:.verified([]))
        try check(UnifiedRideStore.healthOriginalSamples(rideID:b.rideID) == .removed,"tombstone")
        let replay=gate.begin(owner:b.rideID,ownership:.verified([b.rideID]),durableSnapshotVerified:true)!
        reject("old snapshot after deletion") { _=try command(inputB,replay).execute{_ in data} }
        try check(RideArchiveStore.loadVerifiedForInventory(storeURL:index).count==1,"no resurrection")
        try check(UnifiedRideStore.healthOriginalSamples(rideID:b.rideID) == .removed,"tombstone preserved")
        check(fm.fileExists(atPath:session.path),"worker did not remove session")
        #if BX_NATIVE_ARCHIVE_WORKER
        print("\(count)/\(count) native frozen worker-command/SQLite assertions passed (synthetic ride; actual GPX codec; no iOS device or HealthKit)")
        #else
        print("\(count)/\(count) frozen worker-command/SQLite assertions passed (synthetic fixture; no Apple SDK or HealthKit)")
        #endif
    }
}
