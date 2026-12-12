import Foundation

@main
struct RoadElevationWindowSelfTest {
    static func main() {
        var checks=0
        func expect(_ condition:@autoclosure ()->Bool,_ message:String){guard condition() else{fatalError(message)};checks+=1}
        func p(_ x:Double,_ y:Double=0)->RoadElevationCoordinate{.init(lat:y,lon:x)}
        func reply(_ w:RoadElevationWindow,heights:[Double?]?=nil,reverse:Bool=false,id:UUID?=nil)->Data{
            let ps=reverse ? Array(w.stations.reversed()):w.stations
            let hs=heights ?? w.stations.map{100+$0.meters*0.05}
            return try! JSONSerialization.data(withJSONObject:["id":(id ?? w.id).uuidString,"shape":ps.map{["lat":$0.coordinate.lat,"lon":$0.coordinate.lon]},"height":hs.map{h in h.map{ $0 as Any } ?? NSNull()}])
        }
        var state=RoadElevationWindowState()
        expect(state.replace(points:[p(0),p(0.001),p(0.001,0.001)],distances:[0,100,145]),"initial")
        let w=state.nextWindow(at:0)!
        expect(w.stations.map(\.meters)==[0,30,60,90,120,145],"exact end")
        expect(abs(w.stations[4].coordinate.lon-0.001)<1e-10 && abs(w.stations[4].coordinate.lat-(20.0/45*0.001))<1e-10,"actual bend geometry")
        expect(state.nextWindow(at:0)==nil,"one pending")
        expect(!state.install(reply(w,reverse:true),for:w),"reject reordered echo")
        let second=state.nextWindow(at:0)!
        expect(!state.install(reply(second,id:UUID()),for:second),"wrong request ID")
        let third=state.nextWindow(at:0)!
        expect(!state.install(reply(third,heights:[100]),for:third),"wrong count")
        let fourth=state.nextWindow(at:0)!
        expect(state.install(reply(fourth,heights:[100,101.5,103,nil,106,107.25]),for:fourth),"null accepted")
        let profileRevision = state.revision
        let profile = state.observations(from: 0, to: 145)
        expect(profile.map(\.meters) == [0,30,60,90,120,145], "HUD reads existing route-distance stations")
        expect(profile.first(where: { $0.meters == 90 })?.elevation == nil, "HUD preserves the same explicit gap")
        expect(state.revision == profileRevision, "HUD cannot mutate the route generation")
        expect(state.observations(from: .nan, to: 100).isEmpty &&
               state.observations(from: 100, to: 20).isEmpty &&
               state.observations(from: 0, to: 3000).isEmpty, "HUD query is finite ordered and bounded")
        expect(state.nextWindow(at:90)==nil,"null cached, no hammering")
        expect(state.observations(at:90).first(where:{$0.meters==90})?.elevation==nil,"explicit gap")
        let old=state.revision
        expect(state.replace(points:[p(0),p(0.001),p(0.001,0.001)],distances:[0,100,145]),"same geometry")
        expect(state.revision==old,"same geometry stable")
        expect(state.replace(points:[p(0),p(0.001),p(0.001,0.001),p(0.002,0.001)],distances:[0,100,145,250]),"append")
        expect(state.revision == old,"exact append retains request epoch")
        let tail=state.nextWindow(at:120)!
        expect(tail.stations.map(\.meters)==[150,180,210,240,250],"only newly exposed distances")
        expect(state.observations(at:90).contains(where:{$0.meters==60 && $0.elevation==103}),"prefix preserved")
        expect(state.replace(points:[p(0),p(0.001),p(0.002)],distances:[0,100,210]),"branch replacement")
        expect(!state.install(reply(tail),for:tail),"late tail dropped")
        let branch=state.nextWindow(at:100)!
        expect(branch.stations.map(\.meters)==[120,150,180,210],"only shared prefix retained")
        state.fail(branch)
        expect(state.nextWindow(at:100) != nil,"failure retry possible, caller backoff required")
        // Provider documentation: https://valhalla.github.io/valhalla/api/elevation/api-reference/
        let input = [[40.712431,-76.504916],[40.712275,-76.605259],[40.712122,-76.805694],[40.722431,-76.884916],[40.812275,-76.905259],[40.912122,-76.965694]]
        let echo = [[40.712433,-76.504913],[40.712276,-76.605263],[40.712124,-76.805695],[40.722431,-76.884918],[40.812275,-76.905258],[40.912121,-76.965691]]
        let rounded = RoadElevationWindow(revision: UUID(), id: UUID(), stations: input.enumerated().map { i, c in
            .init(meters: Double(i)*30, coordinate: .init(lat:c[0],lon:c[1]))
        })
        let documented: [Double?] = [307,272,204,204,180,198]
        func echoReply(_ coords:[[Double]], _ heights:[Double?] = documented, _ id:UUID? = nil)->Data {
            try! JSONSerialization.data(withJSONObject:["id":(id ?? rounded.id).uuidString,"shape":coords.map{["lat":$0[0],"lon":$0[1]]},"height":heights.map{$0.map{$0 as Any} ?? NSNull()}])
        }
        expect(rounded.decode(echoReply(echo)) == documented,"documented rounded echo accepted")
        expect(rounded.decode(echoReply(input)) == documented,"exact echo accepted")
        expect(rounded.decode(echoReply(Array(echo.reversed()))) == nil,"reordered rounded echo rejected")
        expect(rounded.decode(echoReply(echo,documented,UUID())) == nil,"wrong rounded echo ID")
        expect(rounded.decode(echoReply(Array(echo.dropLast()))) == nil,"wrong echo count")
        expect(rounded.decode(echoReply(echo,Array(documented.dropLast()))) == nil,"wrong heights count")
        var shifted = echo; shifted[2][0] += 0.000020
        expect(rounded.decode(echoReply(shifted)) == nil,"unrelated coordinate rejected")
        var absent = documented; absent[2] = nil
        expect(rounded.decode(echoReply(echo,absent)) == absent,"rounded null stays unknown")
        var invalid = documented; invalid[2] = -9999
        expect(rounded.decode(echoReply(echo,invalid))?[2] == nil,"invalid DEM stays unknown")
        let antiEcho = RoadElevationWindow(revision:UUID(),id:rounded.id,stations:[.init(meters:0,coordinate:p(179.999999))])
        expect(antiEcho.decode(echoReply([[0,-179.999999]],[12])) == [12],"rounded dateline echo accepted")
        var append = RoadElevationWindowState()
        expect(append.replace(points:[p(0),p(0.001)],distances:[0,80]),"append base")
        let inFlight=append.nextWindow(at:0)!, epoch=append.revision
        expect(append.replace(points:[p(0),p(0.001),p(0.002)],distances:[0,80,160]),"extend while pending")
        expect(append.revision == epoch && append.nextWindow(at:80) == nil,"one pending same epoch")
        expect(append.install(reply(inFlight),for:inFlight),"unchanged stations still accepted")
        expect(append.observations(at:40).contains(where:{$0.meters==30 && $0.elevation==101.5}),"prefix heights installed")
        let newTail=append.nextWindow(at:80)!
        expect(newTail.stations.map(\.meters)==[90,120,150,160],"only newly exposed stations")
        expect(append.replace(points:[p(0),p(0.001),p(0.003)],distances:[0,80,240]),"diverging suffix")
        expect(append.revision != epoch && !append.install(reply(newTail),for:newTail),"branch rejects stale reply")
        let pendingBranch=append.nextWindow(at:80)!, branchEpoch=append.revision
        expect(append.replace(points:[p(0),p(0.001)],distances:[0,80]),"truncate pending")
        expect(append.revision != branchEpoch && !append.install(reply(pendingBranch),for:pendingBranch),"truncation rejects stale reply")
        let truncatedEpoch=append.revision
        expect(append.replace(points:[p(0),p(0.001),p(0.002)],distances:[0,81,160]),"change prefix distance")
        expect(append.revision != truncatedEpoch,"changed distance is not append")
        var long=RoadElevationWindowState()
        expect(long.replace(points:[p(0),p(0.1)],distances:[0,10000]),"long route")
        let near=long.nextWindow(at:5000)!
        expect(near.stations.count<=120 && near.stations.first!.meters>=4890 && near.stations.last!.meters<=6830,"bounded request")
        var anti=RoadElevationWindowState()
        expect(anti.replace(points:[p(179.999),p(-179.999)],distances:[0,200]),"dateline")
        let across=anti.nextWindow(at:0)!
        expect(across.stations.allSatisfy{abs($0.coordinate.lon)>179.99},"short dateline arc")
        expect(!anti.replace(points:[p(0),p(1)],distances:[0,0]),"reject bad distances")
        expect(anti.nextWindow(at:0)==nil,"no old geometry after invalid")
        let body=try! JSONSerialization.jsonObject(with:w.requestData()) as! [String:Any]
        expect(body["range"] as? Bool == false && body["id"] as? String == w.id.uuidString,"distance bound locally")
        expect(body["height_precision"] as? Int == 1,"decimeter precision")
        var rolling = RoadElevationWindowState()
        expect(rolling.replace(points:[p(0),p(0.1)],distances:[0,10000]),"rolling geometry")
        expect(rolling.needsCoverage(at:0),"initial coverage needed")
        let initial=rolling.nextWindow(at:0)!
        expect(rolling.install(reply(initial),for:initial),"coverage install")
        expect(!rolling.needsCoverage(at:30),"no request after 30 m")
        expect(!rolling.needsCoverage(at:900),"still covered at 900 m")
        expect(rolling.needsCoverage(at:931),"refill before boundary")
        let refill=rolling.nextWindow(at:931)!
        rolling.cancelPending()
        expect(!rolling.install(reply(refill),for:refill),"cancelled response cannot apply")
        expect(rolling.needsCoverage(at:931),"cancel releases request")
        func grade(_ s:RoadElevationWindowState,_ d:Double)->Double? {
            IndoorGradeProfile.grade(at:d,observations:s.observations(at:d).map{.init(meters:$0.meters,elevation:$0.elevation)})
        }
        expect(abs((grade(rolling,600) ?? -1)-0.05)<1e-8,"actual grade integration")
        expect(grade(rolling,3000)==nil,"unknown height is nil")
        expect(grade(state,170)==nil,"branch has no stale grade")
        expect(grade(rolling,1799) != nil,"known boundary before missing section")
        var empty=RoadElevationWindowState(), emptyPolicy=RoadElevationRequestPolicy()
        expect(empty.replace(points:[p(0),p(0.001)],distances:[0,80]),"empty recovery route")
        let e1=empty.nextWindow(at:0)!
        let nils=[Double?](repeating:nil,count:e1.stations.count)
        expect(emptyPolicy.reserve(at:100),"initial coverage request")
        expect(empty.installOutcome(reply(e1,heights:nils),for:e1) == .noCoverage,"all-null reply stays retryable")
        emptyPolicy.noCoverage(at:100)
        expect(empty.needsCoverage(at:0),"empty reply not permanently cached")
        expect(empty.observations(at:40).allSatisfy{$0.elevation == nil},"no fabricated height")
        expect(!emptyPolicy.canRequest(at:399.9) && emptyPolicy.reserve(at:400),"five minute retry")
        let e2=empty.nextWindow(at:0)!
        expect(empty.installOutcome(reply(e2,heights:nils),for:e2) == .noCoverage,"second empty")
        emptyPolicy.noCoverage(at:400)
        expect(!emptyPolicy.canRequest(at:999) && emptyPolicy.reserve(at:1000),"ten minute retry")
        let e3=empty.nextWindow(at:0)!
        var mixed=e3.stations.map{Optional(100+$0.meters*0.05)}; mixed[1]=nil
        expect(empty.installOutcome(reply(e3,heights:mixed),for:e3) == .installed,"recovered DEM")
        emptyPolicy.installedCoverage()
        expect(emptyPolicy.consecutiveEmptyWindows == 0 && !empty.needsCoverage(at:0),"partial null cached, backoff reset")
        expect(empty.observations(at:30).first(where:{$0.meters==30})?.elevation == nil,"gap stays unknown")
        expect(empty.replace(points:[p(0),p(0.001),p(0.002)],distances:[0,80,150]),"extend recovered route")
        let e4=empty.nextWindow(at:80)!
        expect(empty.installOutcome(reply(e4,heights:Array(repeating:nil,count:e4.stations.count)),for:e4) == .noCoverage,"empty tail retryable")
        expect(empty.observations(at:60).contains{$0.meters==60 && $0.elevation==103},"existing valid height retained")
        let e5=empty.nextWindow(at:80)!
        expect(empty.installOutcome(reply(e5,id:UUID()),for:e5) == .rejected,"wrong echo remains rejected")
        let e6=empty.nextWindow(at:80)!
        expect(empty.replace(points:[p(0),p(0.003)],distances:[0,180]),"diverge before response")
        expect(empty.installOutcome(reply(e6,heights:Array(repeating:nil,count:e6.stations.count)),for:e6) == .rejected,"stale empty rejected")
        for (index,delay) in [300.0,600,1200,1800,1800].enumerated() {
            let time=10000+Double(index)*2000
            emptyPolicy.noCoverage(at:time)
            expect(emptyPolicy.nextAllowed==time+delay,"bounded empty retry delay")
        }
        emptyPolicy.failed(at:30000,status:429,retryAfter:7200)
        emptyPolicy.noCoverage(at:30001)
        expect(emptyPolicy.nextAllowed==37200,"empty reply does not shorten server throttle")
        emptyPolicy.resetProvider()
        expect(emptyPolicy.consecutiveEmptyWindows==0 && !emptyPolicy.canRequest(at:37199),"reset retains throttle")
        var throttle=RoadElevationRequestPolicy()
        expect(throttle.reserve(at:100),"first request")
        expect(!throttle.reserve(at:129.9),"no early repeated request")
        expect(throttle.reserve(at:130),"30s interval")
        throttle.failed(at:135,status:429,retryAfter:600)
        expect(!throttle.canRequest(at:734.9),"respect retry after")
        expect(throttle.reserve(at:735),"retry after delay")
        throttle.failed(at:736,status:404)
        expect(!throttle.canRequest(at:100000),"unsupported endpoint disabled")
        throttle.resetProvider()
        expect(throttle.canRequest(at:100000),"explicit provider reset")
        expect(!throttle.canRequest(at:.nan),"invalid time rejected")
        expect(RoadElevationEndpoint.url(from:URL(string:"https://example.test/valhalla/route")!)?.absoluteString=="https://example.test/valhalla/height","same host and prefix")
        expect(RoadElevationEndpoint.url(from:URL(string:"http://example.test/route")!)==nil,"HTTPS only")
        expect(RoadElevationEndpoint.url(from:URL(string:"https://example.test/route?x=1")!)==nil,"no query")
        expect(RoadElevationEndpoint.url(from:URL(string:"https://a:b@example.test/route")!)==nil,"no credentials")

        // Retry only absent elevations, including former exact route endpoints.
        do {
            var partial = RoadElevationWindowState()
            func partialReply(_ w: RoadElevationWindow, _ missing: Set<Double> = [30,145]) -> Data {
                reply(w, heights: w.stations.map { missing.contains($0.meters) ? nil : 100+$0.meters*0.05 })
            }
            expect(partial.replace(points:[p(0),p(0.001)],distances:[0,145]),"partial initial")
            let first=partial.nextWindow(at:0,uptime:100)!
            expect(partial.install(partialReply(first),for:first,uptime:100),"partial mixed")
            expect(!partial.needsCoverage(at:0,uptime:399.999),"partial cooldown")
            expect(partial.nextWindow(at:0,uptime:399.999)==nil,"partial no early request")
            expect(partial.observations(at:30).first{$0.meters==30}?.elevation==nil,"partial unknown")
            expect(partial.replace(points:[p(0),p(0.001),p(0.002)],distances:[0,145,250]),"partial append")
            let tail=partial.nextWindow(at:100,uptime:200)!
            expect(tail.stations.map(\.meters)==[150,180,210,240,250],"new coverage not blocked")
            expect(partial.install(partialReply(tail,[]),for:tail,uptime:200),"valid tail")
            expect(!partial.needsCoverage(at:100,uptime:399.999),"old exact endpoint not due")
            expect(partial.needsCoverage(at:100,uptime:400),"old missing due")
            let retry=partial.nextWindow(at:100,uptime:400)!
            expect(retry.stations.map(\.meters)==[30,145],"retry missing former endpoint")
            expect(partial.nextWindow(at:100,uptime:400)==nil,"single pending")
            expect(partial.installOutcome(partialReply(retry),for:retry,uptime:400) == .retryDeferred,"retry-only null deferred")
            expect(!partial.needsCoverage(at:100,uptime:999.999),"second cooldown")
            expect(partial.replace(points:[p(0),p(0.001),p(0.002),p(0.003)],distances:[0,145,250,300]),"extend after null")
            var partialPolicy=RoadElevationRequestPolicy()
            expect(partialPolicy.reserve(at:400),"reserve retry-only")
            expect(!partialPolicy.canRequest(at:429.999) && partialPolicy.reserve(at:430),"normal request interval")
            let fresh=partial.nextWindow(at:100,uptime:430)!
            expect(fresh.stations.map(\.meters)==[270,300],"fresh not delayed")
            expect(partial.install(partialReply(fresh,[]),for:fresh,uptime:430),"new geometry installed")
            let again=partial.nextWindow(at:100,uptime:1000)!
            expect(again.stations.map(\.meters)==[30,145],"second delay elapsed")
            expect(partial.install(partialReply(again,[]),for:again,uptime:1000),"recovered missing")
            expect(partial.observations(at:100).contains{$0.meters==145 && $0.elevation==107.25},"old endpoint recovered")
            expect(partial.observations(at:30).contains{$0.meters==30 && $0.elevation==101.5},"grid recovered")
            expect(partial.observations(at:60).contains{$0.meters==60 && $0.elevation==103},"known retained")
            expect(!partial.needsCoverage(at:100,uptime:100000),"known not refetched")
            expect(partial.nextWindow(at:100,uptime:.nan)==nil,"invalid time")
            expect(partial.replace(points:[p(0),p(0.004)],distances:[0,250]),"partial branch")
            let branch=partial.nextWindow(at:0,uptime:2000)!
            expect(!partial.install(partialReply(again,[]),for:again,uptime:2000),"stale response")
            expect(partial.install(partialReply(branch,[]),for:branch,uptime:2000),"new branch installs")
            var freshState=RoadElevationWindowState()
            expect(freshState.replace(points:[p(0),p(0.001)],distances:[0,60]),"empty fresh route")
            let empty=freshState.nextWindow(at:0,uptime:100)!
            expect(freshState.installOutcome(partialReply(empty,Set(empty.stations.map(\.meters))),for:empty,uptime:100) == .noCoverage,"fresh all null")
            expect(freshState.needsCoverage(at:0,uptime:100),"global policy retains all-null retry")
        }

        // Preserve the existing cancellation API and verify retry timing after cancellation.
        do {
            var retryState=RoadElevationWindowState()
            func retryReply(_ w:RoadElevationWindow,_ missing:Set<Double>)->Data {
                reply(w, heights:w.stations.map{ missing.contains($0.meters) ? nil : 100+$0.meters*0.05 })
            }
            expect(retryState.replace(points:[p(0),p(0.001)],distances:[0,90]),"retry setup")
            let first=retryState.nextWindow(at:0,uptime:100)!
            expect(retryState.install(retryReply(first,[30]),for:first,uptime:100),"partial reply")
            let canceled=retryState.nextWindow(at:0,uptime:400)!
            retryState.cancelPending()
            expect(!retryState.install(retryReply(canceled,[]),for:canceled,uptime:400),"cancel rejects old response")
            expect(retryState.needsCoverage(at:0,uptime:400),"cancel frees station")
            let replacement=retryState.nextWindow(at:0,uptime:400)!
            expect(replacement.id != canceled.id,"distinct retry identity")
            expect(!retryState.install(retryReply(canceled,[]),for:canceled,uptime:401),"old response cannot clear replacement")
            expect(retryState.nextWindow(at:0,uptime:401)==nil,"replacement pending")
            expect(retryState.installOutcome(retryReply(replacement,[30]),for:replacement,uptime:401) == .retryDeferred,"retry null")
            var time=401.0
            for delay in [600.0,1200,1800,1800] {
                expect(!retryState.needsCoverage(at:0,uptime:time+delay-0.001),"bounded cooldown not early")
                time += delay
                expect(retryState.needsCoverage(at:0,uptime:time),"retry due")
                let r=retryState.nextWindow(at:0,uptime:time)!
                expect(r.stations.map(\.meters)==[30],"only missing station")
                expect(retryState.installOutcome(retryReply(r,[30]),for:r,uptime:time) == .retryDeferred,"retry-only all-null")
            }
            expect(retryState.observations(at:30).contains{$0.meters==30 && $0.elevation==nil},"unknown persists")
            expect(retryState.observations(at:30).contains{$0.meters==60 && $0.elevation==103},"known retained")
            let r=retryState.nextWindow(at:0,uptime:time+1800)!
            expect(retryState.install(retryReply(r,[]),for:r,uptime:time+1800),"recovery")
            expect(!retryState.needsCoverage(at:0,uptime:time+3600),"no refetch known")
        }
        // RFC 9110: both Retry-After forms and existing monotonic backoff.
        do {
            let now=Date(timeIntervalSince1970:784110577)
            let date="Sun, 06 Nov 1994 08:49:37 GMT"
            func delay(_ header:String?,_ server:String?=nil,_ time:Date=now)->Double? {
                RoadElevationRetryAfter.delay(header,responseDate:server,now:time)
            }
            expect(delay("0")==0,"zero seconds")
            expect(delay("120")==120,"delay seconds")
            expect(delay(" 7200 ")==7200,"trim")
            expect(delay(date)==1200,"IMF-fixdate")
            expect(delay("Sunday, 06-Nov-94 08:49:37 GMT")==1200,"RFC850")
            expect(delay("Sun Nov  6 08:49:37 1994")==1200,"asctime")
            expect(delay(date,"Sun, 06 Nov 1994 08:19:37 GMT")==1800,"server clock precedence")
            expect(delay(date,"Sun, 06 Nov 1994 08:39:37 GMT")==1200,"local delay not shortened")
            expect(delay(date,nil,now.addingTimeInterval(1300))==0,"past date")
            for invalid in ["", "-1", "1.5", "NaN", "Infinity", "+10", "1e3", "xyz", "Sun, 06 Nov 1994 08:49:37 GMT garbage", "Mon, 06 Nov 1994 08:49:37 GMT", String(repeating:"9",count:129)] {
                expect(delay(invalid)==nil,"invalid \(invalid)")
            }
            expect(delay(nil)==nil,"missing")
            var p=RoadElevationRequestPolicy()
            expect(p.reserve(at:100),"reserve")
            p.failed(at:110,status:503,retryAfter:7200)
            expect(p.nextAllowed==7310,"503 honors longer retry")
            expect(!p.canRequest(at:7309.9) && p.canRequest(at:7310),"503 boundary")
            p.failed(at:120,status:429,retryAfter:20)
            expect(p.nextAllowed==7310,"old long throttle not shortened")
            p.noCoverage(at:120)
            expect(p.nextAllowed==7310,"empty coverage not shorten")
            var q=RoadElevationRequestPolicy()
            q.failed(at:100,status:429,retryAfter:20)
            expect(q.nextAllowed==400,"429 baseline")
            q.failed(at:500,status:503,retryAfter:20)
            expect(q.nextAllowed==590,"503 baseline")
            q.failed(at:600,status:503,retryAfter:.nan)
            expect(q.nextAllowed==690,"invalid retry fallback")
            q.failed(at:700,status:404,retryAfter:5000)
            expect(q.disabled && !q.canRequest(at:100000),"unsupported endpoint still disabled")
            q.resetProvider()
            expect(!q.disabled && !q.canRequest(at:5699) && q.canRequest(at:5700),"reset retains server throttle")
        }
        print("\(checks) assertions passed")
    }
}
