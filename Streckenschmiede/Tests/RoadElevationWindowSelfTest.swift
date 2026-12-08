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
        expect(state.nextWindow(at:90)==nil,"null cached, no hammering")
        expect(state.observations(at:90).first(where:{$0.meters==90})?.elevation==nil,"explicit gap")
        let old=state.revision
        expect(state.replace(points:[p(0),p(0.001),p(0.001,0.001)],distances:[0,100,145]),"same geometry")
        expect(state.revision==old,"same geometry stable")
        expect(state.replace(points:[p(0),p(0.001),p(0.001,0.001),p(0.002,0.001)],distances:[0,100,145,250]),"append")
        expect(state.revision != old,"new revision")
        let tail=state.nextWindow(at:120)!
        expect(tail.stations.map(\.meters)==[150,180,210,240,250],"only newly exposed distances")
        expect(state.observations(at:90).contains(where:{$0.meters==60 && $0.elevation==103}),"prefix preserved")
        expect(state.replace(points:[p(0),p(0.001),p(0.002)],distances:[0,100,210]),"branch replacement")
        expect(!state.install(reply(tail),for:tail),"late tail dropped")
        let branch=state.nextWindow(at:100)!
        expect(branch.stations.map(\.meters)==[120,150,180,210],"only shared prefix retained")
        state.fail(branch)
        expect(state.nextWindow(at:100) != nil,"failure retry possible, caller backoff required")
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
        print("\(checks) assertions passed")
    }
}
