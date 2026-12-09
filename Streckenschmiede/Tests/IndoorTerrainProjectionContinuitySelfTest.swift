import Foundation

@main struct IndoorTerrainProjectionContinuitySelfTest {
    static func main() {
        var count = 0
        func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1 }
        func s(_ m: Double, _ x: CGFloat?, _ y: CGFloat = 100) -> IndoorTerrainProjectedSample {
            IndoorTerrainProjectedSample(meters: m, point: x.map { CGPoint(x: $0, y: y) })
        }
        func edges(_ samples: [IndoorTerrainProjectedSample], along: Double = 10,
                   zoom: Double = 112, extent: CGFloat = 400) -> [IndoorTerrainProjectedEdge] {
            IndoorTerrainProjectionContinuity.edges(samples: samples, along: along, zoom: zoom, extent: extent)
        }
        let regular = [s(0,20),s(5,30),s(10,40),s(15,50),s(20,60)]
        check(edges(regular).count == 4, "continuous straight road")
        let hole = [s(0,20),s(5,30),s(10,nil),s(15,50),s(20,60)]
        let split = edges(hole)
        check(split.count == 2, "missing terrain sample breaks path")
        check(split.map { $0.from.meters } == [0,15], "no invented bridge")
        check(split[0].run != split[1].run, "separate subpaths even if projection coincides")
        let triangle = [s(0,20),s(5,30),s(10,nil),s(15,150,20),s(20,60)]
        check(!edges(triangle).contains { $0.from.meters == 5 && $0.to.meters == 15 }, "triangle leg across missing sample rejected")
        check(edges([s(0,20),s(5,30),s(10,CGFloat.nan),s(15,50),s(20,60)]).count == 2, "nonfinite point breaks path")
        check(edges([s(0,20),s(5,30),s(Double.nan,40),s(15,50),s(20,60)]).count == 2, "nonfinite station breaks path")
        let duplicates = edges([s(0,20),s(5,30),s(5,45),s(10,50)])
        check(duplicates.count == 2 && duplicates[0].run != duplicates[1].run, "duplicate station breaks run")
        let backwards = edges([s(0,20),s(10,30),s(5,45),s(15,50)])
        check(backwards.count == 2 && backwards[0].run != backwards[1].run, "reordered station breaks run")
        let jump = edges([s(0,20),s(5,30),s(10,1000),s(15,1010)])
        check(jump.count == 2 && jump[0].run != jump[1].run, "large screen jump breaks run")
        check(edges([s(0,20),s(25,30)]).isEmpty, "near maximum gap unchanged")
        check(edges([s(500,20),s(540,30)],along:0,zoom:400).count == 1, "far gap rule unchanged")
        check(edges([s(500,20),s(600,30)],along:0,zoom:400).isEmpty, "far maximum gap unchanged")
        check(edges(regular,extent:0).isEmpty, "invalid extent")
        check(edges(regular,zoom:Double.nan).isEmpty, "invalid zoom")
        check(edges(regular,along:Double.nan).isEmpty, "invalid along")
        for missing in 0..<regular.count {
            var samples = regular
            samples[missing] = s(regular[missing].meters,nil)
            let result = edges(samples)
            check(result.allSatisfy { $0.to.meters - $0.from.meters == 5 }, "never connects across missing station \(missing)")
            check(result.count == (missing == 0 || missing == regular.count-1 ? 3 : 2), "remaining segments \(missing)")
        }
        // Exact user-reported missing-terrain comparison (synthetic screen points).
        let comparison = [s(100,120,170), s(112,nil), s(124,220,300)]
        check(edges(comparison,along:112,zoom:112,extent:900).isEmpty,
              "100/112/124 m missing middle point must not connect")
        let continuous = [s(100,120,170), s(112,180,200), s(124,220,300)]
        check(edges(continuous,along:112,zoom:112,extent:900).count == 2,
              "same comparison with valid middle projection stays connected")
        // Explicit typed subexpressions avoid exponential type-check work in Xcode 16.4.
        for bits in 0..<256 {
            var samples: [IndoorTerrainProjectedSample] = []
            var visible: [Bool] = []
            for i in 0..<8 {
                let mask: Int = 1 << i
                let present: Bool = (bits & mask) != 0
                visible.append(present)
                let x: CGFloat? = present ? CGFloat(i * 10) : nil
                samples.append(s(Double(i * 5), x))
            }
            let actual = edges(samples)
            var expected: [Int] = []
            for i in 0..<7 {
                if visible[i] && visible[i + 1] { expected.append(i) }
            }
            let actualStations: [Int] = actual.map { edge in Int(edge.from.meters / 5.0) }
            check(actualStations == expected, "visibility mask \(bits)")
        }
        print("\(count)/\(count) terrain projection continuity assertions passed")
    }
}
