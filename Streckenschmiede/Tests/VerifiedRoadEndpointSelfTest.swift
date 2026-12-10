import Foundation

@main struct VerifiedRoadEndpointSelfTest {
    static func main() {
        typealias E = VerifiedRoadEndpoint
        typealias P = E.Point
        var n = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition,why); n += 1 }
        func edge(_ source:Int64,_ target:Int64,_ way:Int64,_ ax:Double,_ ay:Double,_ bx:Double,_ by:Double,_ ring:Bool=false)->E.Edge {
            .init(id:.init(source:source,target:target,way:way),a:.init(x:ax,y:ay),b:.init(x:bx,y:by),roundabout:ring)
        }
        let before = P(x:-3,y:0)
        let inEdge = edge(1,2,9,-50,0,0,0)
        let main = edge(2,3,9,0,0,50,12)
        let fork = edge(2,4,10,0,0,50,-1)
        let reverse = edge(2,1,9,0,0,-50,0)
        let expected = E.Selection(incoming:inEdge.id,continuation:main.id,startsAtVertex:true)
        check(E.select(before:before,edges:[inEdge,main,fork,reverse]) == expected,"known road beats shallow fork")
        check(E.select(before:before,edges:[reverse,fork,main,inEdge,inEdge]) == expected,"order and exact duplicate invariant")
        let mid = edge(1,2,9,-50,0,50,0)
        check(E.select(before:before,edges:[mid]) == .init(incoming:mid.id,continuation:mid.id,startsAtVertex:false),"mid-edge continuation")
        check(E.select(before:before,edges:[reverse,main,fork]) == nil,"outgoing geometry alone is not approach proof")
        check(E.select(before:before,edges:[inEdge,reverse]) == nil,"reverse only")
        check(E.select(before:before,edges:[inEdge,edge(2,3,10,0,0,0,50),reverse])?.continuation.target == 3,"sole legal natural curve")
        check(E.select(before:before,edges:[inEdge,edge(2,3,10,0,0,-50,1)]) == nil,"sole hairpin not automatic reverse")
        check(E.select(before:before,edges:[inEdge,edge(2,3,10,0,0,50,8),fork]) == nil,"two different-way shallow forks ambiguous")
        check(E.select(before:before,edges:[inEdge,edge(2,3,10,0,0,50,8),edge(2,4,11,0,0,0,-50)])?.continuation.target == 3,"unique shallow split-way continuation")
        check(E.select(before:before,edges:[inEdge,main,edge(2,4,10,0,0,50,-1,true)]) == nil,"ring owned by live controller")
        check(E.select(before:before,edges:[mid,edge(4,5,11,-50,0.5,50,0.5)]) == nil,"near parallel edges ambiguous")
        check(E.select(before:before,edges:[mid,edge(4,5,11,-50,1.0,50,1.0)])?.continuation == mid.id,"remote parallel edge not selected")
        check(E.select(before:.init(x:3,y:0),edges:[mid]) == nil,"wrong direction")
        check(E.select(before:.init(x:-0.1,y:0),edges:[mid]) == nil,"short evidence")
        check(E.select(before:before,edges:[mid],tolerance:2) == nil,"no relaxed snap")
        check(E.select(before:before,edges:[inEdge,main,edge(2,3,9,0,0,50,15)]) == nil,"conflicting duplicate outgoing geometry")
        check(E.select(before:before,edges:[inEdge,edge(8,2,10,-50,0,0,0),main]) == nil,"coincident distinct incoming ways")
        // Rotate the synthetic graph through every degree; no dependence on
        // map orientation, latitude or dictionary iteration order.
        for deg in 0..<360 {
            let a = Double(deg)*Double.pi/180
            func rot(_ p:P)->P { .init(x:p.x*cos(a)-p.y*sin(a),y:p.x*sin(a)+p.y*cos(a)) }
            func rotEdge(_ e:E.Edge)->E.Edge { .init(id:e.id,a:rot(e.a),b:rot(e.b),roundabout:e.roundabout) }
            for i in 0..<8 {
                let edges=[inEdge,main,fork,reverse].map(rotEdge)
                let k=i%4
                let permutation=Array(edges[k...])+Array(edges[..<k])
                check(E.select(before:rot(before),edges:i<4 ? permutation : Array(permutation.reversed())) == expected,"rotation and order")
            }
        }
        print("\(n) verified road endpoint assertions passed (synthetic metric graph)")
    }
}
