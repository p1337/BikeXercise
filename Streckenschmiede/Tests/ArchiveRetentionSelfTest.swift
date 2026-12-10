import Foundation

@main enum ArchiveRetentionSelfTest {
    struct Envelope: Codable { let schemaVersion: Int; let entries: [RideArchiveEntry] }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("bx-retention-\(UUID())", isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        let store = root.appendingPathComponent("archive.json")
        let t=Date(timeIntervalSince1970:1_800_000_000)
        func entry(_ i:Int, id:UUID=UUID(), name:String?=nil, distance:Double=100) -> RideArchiveEntry {
            let start=t.addingTimeInterval(Double(i)*60)
            return .init(dayIdentifier:"synthetic",rideID:id,startedAt:start,updatedAt:start,
                         distanceMeters:distance,totalSeconds:0,ridingSeconds:0,pausedSeconds:0,
                         maximumSpeedKmh:0,ascentMeters:0,descentMeters:0,pointCount:0,
                         gpxFileName:name ?? "Fahrt-\(id.uuidString).gpx",finalizedAt:start)
        }
        let capacity=RideArchiveStore.maximumEntries
        let all=(0..<capacity).map{entry($0)}
        let oldest=all[0], newest=all[capacity-1], extra=entry(capacity), oldBackfill=entry(-1)
        let encoder=JSONEncoder();encoder.dateEncodingStrategy = .millisecondsSince1970;encoder.outputFormatting=[.sortedKeys]
        try encoder.encode(Envelope(schemaVersion:1,entries:all)).write(to:store,options:.atomic)
        let original=try Data(contentsOf:store)
        let oldGPX=root.appendingPathComponent(oldest.gpxFileName)
        let oldBytes=Data("synthetic oldest GPX".utf8);try oldBytes.write(to:oldGPX)
        var n=0
        func check(_ actual:Bool,_ why:String){guard actual else{fatalError(why)};n+=1}
        func fails(_ why:String,_ run:()throws->Void){do{try run()}catch{n+=1;return};fatalError(why)}
        if CommandLine.arguments.contains("--reproduce-old") {
            let result=try RideArchiveStore.upsert(extra,storeURL:store)
            check(result.count==capacity,"legacy capacity kept")
            check(!result.contains(where:{$0.rideID==oldest.rideID}),"oldest index silently removed")
            check(try Data(contentsOf:oldGPX)==oldBytes,"unindexed GPX survives")
            try encoder.encode(Envelope(schemaVersion:1,entries:all)).write(to:store,options:.atomic)
            let backfill=try RideArchiveStore.upsert(oldBackfill,storeURL:store)
            check(!backfill.contains(where:{$0.rideID==oldBackfill.rideID}),"older backfill silently lost")
            print("\(n)/\(n) baseline eviction reproduction assertions")
            return
        }
        check(try RideArchiveStore.load(storeURL:store).count==capacity,"full index loads")
        fails("new row at capacity must fail") {_ = try RideArchiveStore.upsert(extra,storeURL:store)}
        check(try Data(contentsOf:store)==original,"failed insertion leaves index byte-identical")
        fails("old backfill must fail rather than report success") {_ = try RideArchiveStore.upsert(oldBackfill,storeURL:store)}
        check(try Data(contentsOf:store)==original,"failed backfill leaves index byte-identical")
        check(try Data(contentsOf:oldGPX)==oldBytes,"existing GPX preserved")
        let payload=Data("synthetic new GPX".utf8)
        func resolve(_ e:RideArchiveEntry,_ records:[RideArchiveEntry])throws->RideArchiveGPXIdentity.Destination{
            try RideArchiveGPXIdentity.resolve(rideID:e.rideID,startedAt:e.startedAt,finalizedAt:e.finalizedAt,archive:records,documents:root,gpxData:payload)
        }
        fails("preflight blocks unindexable new GPX") {_ = try resolve(extra,all)}
        fails("preflight blocks unindexable older GPX") {_ = try resolve(oldBackfill,all)}
        check(try resolve(newest,all).fileName==newest.gpxFileName,"existing GPX identity still usable at capacity")
        let revised=entry(capacity-1,id:newest.rideID,name:newest.gpxFileName,distance:250)
        let updated=try RideArchiveStore.upsert(revised,storeURL:store)
        check(updated.count==capacity,"existing row updates at capacity")
        check(updated.first(where:{$0.rideID==newest.rideID})?.distanceMeters==250,"existing metadata updated")
        check(Set(updated.map(\.rideID))==Set(all.map(\.rideID)),"no indexed identity evicted")
        check(try Data(contentsOf:oldGPX)==oldBytes,"oldest GPX still preserved")
        let afterDelete=try RideArchiveStore.delete(newest,storeURL:store,documentsURL:root)
        check(afterDelete.count==capacity-1,"explicit selected deletion frees a slot")
        check(try resolve(extra,afterDelete).needsWrite,"new preflight allowed after explicit deletion")
        let final=try RideArchiveStore.upsert(extra,storeURL:store)
        check(final.count==capacity && final.contains(where:{$0.rideID==extra.rideID}),"new ride accepted only when slot exists")
        check(final.contains(where:{$0.rideID==oldest.rideID}),"oldest row remains indexed")
        check(try Data(contentsOf:oldGPX)==oldBytes,"oldest file remains byte-identical")
        print("\(n)/\(n) archive capacity safety assertions passed")
    }
}
