import Foundation

@main enum IndoorElevationProfileSelfTest {
    static func main() {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ why: String) {
            precondition(condition(), why); checks += 1
        }
        typealias Observation = IndoorElevationProfile.Observation
        let slope = stride(from: 180.0, through: 810.0, by: 30).map {
            Observation(meters: $0, elevation: 100 + $0 * 0.1)
        }
        let full = IndoorElevationProfile.make(position: 300, total: 1200, observations: slope)!
        check(full.range == 200...800, "actual local route window")
        check(abs(full.positionFraction - 1.0 / 6) < 1e-12, "current distance remains exact on the axis")
        check(full.segments.count == 1 && !full.hasGaps, "continuous local profile")
        check(full.segments[0].first == .init(meters: 200, elevation: 120), "left boundary uses known adjacent samples")
        check(full.segments[0].last == .init(meters: 800, elevation: 180), "right boundary uses known adjacent samples")
        check(full.currentElevation == 130, "current marker uses actual route elevation")
        let missing = slope.map { Observation(meters: $0.meters, elevation: $0.meters == 300 ? nil : $0.elevation) }
        let gap = IndoorElevationProfile.make(position: 300, total: 1200, observations: missing)!
        check(gap.hasGaps && gap.segments.count == 2, "explicit missing elevation breaks the line")
        check(gap.currentElevation == nil, "missing current height is never interpolated across")
        check(gap.segments.allSatisfy { !($0.first!.meters < 300 && $0.last!.meters > 300) },
              "no segment crosses the missing station")
        let wide = IndoorElevationProfile.make(position: 50, total: 100, observations: [
            .init(meters: 0, elevation: 100), .init(meters: 100, elevation: 101)])!
        check(wide.segments.count == 2 && wide.currentElevation == nil && wide.hasGaps,
              "sparse track cannot fabricate the missing hundred-metre hill")
        let duplicate = [Observation(meters: 0, elevation: 100), .init(meters: 30, elevation: 101),
                         .init(meters: 30, elevation: 999), .init(meters: 60, elevation: 102)]
        let conflict = IndoorElevationProfile.make(position: 30, total: 60, observations: duplicate)!
        check(conflict.currentElevation == nil && conflict.hasGaps, "conflicting duplicate station stays unknown")
        let same = [Observation(meters: 0, elevation: 100), .init(meters: 30, elevation: 101),
                    .init(meters: 30, elevation: 101), .init(meters: 60, elevation: 102)]
        check(IndoorElevationProfile.make(position: 30, total: 60, observations: same)?.hasGaps == false,
              "identical duplicate does not create an artificial gap")
        for invalidHeight in [Double.nan, .infinity, -1001, 10001] {
            let values = [Observation(meters: 0, elevation: 100), .init(meters: 30, elevation: invalidHeight),
                          .init(meters: 60, elevation: 102)]
            let invalid = IndoorElevationProfile.make(position: 30, total: 60, observations: values)!
            check(invalid.currentElevation == nil && invalid.hasGaps, "invalid height is an explicit gap")
        }
        let flat = stride(from: 0.0, through: 60.0, by: 30).map { Observation(meters: $0, elevation: 7) }
        let start = IndoorElevationProfile.make(position: 0, total: 60, observations: flat)!
        let end = IndoorElevationProfile.make(position: 60, total: 60, observations: flat)!
        check(start.positionFraction == 0 && end.positionFraction == 1, "start and goal markers remain within the chart")
        check(start.currentElevation == 7 && end.currentElevation == 7, "true endpoints retain their heights")
        check(start.elevationRange == 6...8, "flat route has finite drawing scale without invented slope")
        check(IndoorElevationProfile.visibleRange(position: 1190, total: 1200) == 600...1200,
              "near the goal the existing window shifts backward without extending the route")
        let empty = IndoorElevationProfile.make(position: 10, total: 60, observations: [])!
        check(empty.elevationRange == nil && empty.currentElevation == nil && empty.hasGaps,
              "missing dataset shows no fabricated zero altitude")
        for (position, total) in [(Double.nan, 60.0), (0, .infinity), (-1, 60), (61, 60), (0, 0)] {
            check(IndoorElevationProfile.make(position: position, total: total, observations: []) == nil,
                  "invalid route-distance basis rejected")
        }
        check(IndoorElevationProfile.make(position: 30, total: 60, observations: Array(flat.reversed())) == nil,
              "reordered samples are not silently connected")
        check(IndoorElevationProfile.make(position: 30, total: 60,
              observations: [.init(meters: .nan, elevation: 100)]) == nil, "invalid station rejected")
        check(IndoorElevationProfile.make(position: 30, total: 60,
              observations: [.init(meters: 61, elevation: 100)]) == nil, "foreign distance beyond route rejected")
        check(IndoorElevationProfile.make(position: 30, total: 60,
              observations: Array(repeating: .init(meters: 30, elevation: 100),
                                  count: IndoorElevationProfile.maximumObservations + 1)) == nil,
              "bounded presentation work for exceptionally dense input")
        check(slope[4].elevation == 130 && missing[4].elevation == nil,
              "presentation preserves original observations")
        print("\(checks)/\(checks) indoor elevation-profile assertions passed")
    }
}
