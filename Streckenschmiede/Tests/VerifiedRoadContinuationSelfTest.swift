import Foundation
@main enum VerifiedRoadContinuationSelfTest {
    static func main() {
        typealias P = VerifiedRoadContinuation
        let incoming = P.Incoming(node: 1, way: 10)
        func c(_ n: Int64, _ w: Int64, _ a: Double, ring: Bool = false) -> P.Candidate {
            .init(node: n, way: w, angle: a, roundabout: ring)
        }
        var n = 0
        func check(_ actual: Bool, _ why: String) { guard actual else { fatalError(why) }; n += 1 }
        func preferred(_ choices: [P.Candidate]) -> Int64? { P.preferredStraight(incoming: incoming, candidates: choices) }
        let fork = [c(2,10,12),c(3,20,-2),c(1,10,180)]
        check(preferred(fork) == 2,"actual incoming road beats shallower side fork")
        check(preferred(Array(fork.reversed())) == 2,"deterministic with reordered candidates")
        check(preferred([c(2,10,-12),c(3,20,2)]) == 2,"mirrored fork")
        check(preferred([c(2,10,40),c(3,20,-5)]) == 2,"moderate natural curve remains the same road")
        check(preferred([c(2,11,12),c(3,20,70)]) == 2,"unique continuation across way-ID split")
        check(preferred([c(2,11,12),c(3,20,-2)]) == nil,"ambiguous fork across way split holds")
        check(preferred([c(2,10,12),c(3,10,-2)]) == nil,"same-way self-intersection is ambiguous")
        check(preferred([c(2,10,70),c(3,20,-2)]) == nil,"sharp same-way turn not silently replaced by side road")
        check(preferred([c(2,10,155),c(3,20,-2)]) == nil,"near-reverse same-way edge cannot authorize side road")
        check(preferred([c(2,10,.nan),c(3,20,-2)]) == nil,"invalid same-way evidence cannot authorize side road")
        check(preferred([c(2,10,12),c(2,10,12),c(3,20,-2)]) == 2,"duplicate records for same physical exit")
        check(preferred([c(1,10,0)]) == nil,"no return to incoming node")
        check(preferred([c(2,11,-90),c(3,20,90)]) == nil,"T junction holds")
        check(preferred([c(2,10,12,ring:true),c(3,20,-2)]) == nil,"ordinary policy never handles roundabout")
        check(preferred([c(2,10,.nan),c(3,20,.infinity)]) == nil,"nonfinite input")
        check(P.preferredStraight(incoming:nil,candidates:fork) == nil,"missing directed evidence holds")
        check(P.uniqueIncoming([incoming,incoming]) == incoming,"identical directed evidence deduplicated")
        check(P.uniqueIncoming([incoming,.init(node:1,way:11)]) == nil,"conflicting way evidence")
        check(P.uniqueIncoming([incoming,.init(node:4,way:10)]) == nil,"different incoming edge")
        check(P.uniqueIncoming([]) == nil,"missing incoming")
        func pt(_ x:Double,_ y:Double)->P.Point{.init(x:x,y:y)}
        check(P.provesIncoming(origin:pt(0,-100),before:pt(0,-3),matched:pt(0,0)),"known northbound directed edge")
        check(P.provesIncoming(origin:pt(0,-1),before:pt(0,-0.8),matched:pt(0,0)),"short directed edge")
        check(!P.provesIncoming(origin:pt(0,-100),before:pt(4,-3),matched:pt(0,0)),"parallel/disconnected approach not proven")
        check(!P.provesIncoming(origin:pt(0,100),before:pt(0,-3),matched:pt(0,0)),"wrong direction")
        check(!P.provesIncoming(origin:pt(0,-100),before:pt(0,-3),matched:pt(1,0)),"offset junction not proof")
        check(!P.provesIncoming(origin:pt(0,-0.2),before:pt(0,-0.2),matched:pt(0,0)),"insufficient short edge evidence")
        check(!P.provesIncoming(origin:pt(.nan,0),before:pt(0,-3),matched:pt(0,0)),"invalid coordinates")
        check(P.matchesFullDeparture(branchLength:200,availableRoute:300){_ in 0},"exact full branch")
        check(!P.matchesFullDeparture(branchLength:200,availableRoute:300){d in d<=45 ? 0 : (d-45)*0.4},"45m common prefix followed by a different branch")
        check(!P.matchesFullDeparture(branchLength:200,availableRoute:300){d in d<200 ? 0 : 4},"last station differs")
        check(!P.matchesFullDeparture(branchLength:200,availableRoute:45){_ in 0},"short published prefix cannot confirm")
        check(!P.matchesFullDeparture(branchLength:200,availableRoute:300){d in d==60 ? nil : 0},"missing geometry cannot confirm")
        check(!P.matchesFullDeparture(branchLength:200,availableRoute:300){_ in .nan},"invalid separation cannot confirm")
        check(!P.matchesFullDeparture(branchLength:2001,availableRoute:3000){_ in 0},"resource bound fails closed")
        check(!P.matchesFullDeparture(branchLength:11,availableRoute:300){_ in 0},"insufficient branch length")
        check(P.matchesFullDeparture(branchLength:12.1,availableRoute:12.1){_ in 3},"tolerance and fractional final station")
        check(!P.matchesFullDeparture(branchLength:20,availableRoute:20,mandatoryStations:[7.5]){d in d==7.5 ? 4 : 0},"a vertex between regular samples still has to match")
        check(!P.matchesFullDeparture(branchLength:20,availableRoute:20,mandatoryStations:[.nan]){_ in 0},"invalid vertex station")
        for angle in stride(from: -35.0, through: 35.0, by: 1) {
            for side in stride(from: -35.0, through: 35.0, by: 1) {
                let a = c(2,10,angle), b = c(3,20,side)
                check(preferred([a,b]) == 2 && preferred([b,a]) == 2,"same-way priority across all shallow fork combinations")
                check(preferred([c(2,11,angle),b]) == nil,"no arbitrary choice across split ambiguous ways")
            }
        }
        print("\(n)/\(n) verified-road continuation assertions passed (preparatory rule core, synthetic coordinates)")
    }
}
