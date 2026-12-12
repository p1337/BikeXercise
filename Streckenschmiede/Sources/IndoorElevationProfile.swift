import Foundation

/// A read-only view of the existing route-distance/elevation observations.
/// Missing samples and gaps wider than the physics profile supports stay open.
enum IndoorElevationProfile {
    struct Observation: Equatable {
        let meters: Double
        let elevation: Double?
    }

    struct Point: Equatable {
        let meters: Double
        let elevation: Double
    }

    struct Snapshot {
        let range: ClosedRange<Double>
        let position: Double
        let segments: [[Point]]
        let elevationRange: ClosedRange<Double>?
        let currentElevation: Double?
        let hasGaps: Bool

        var positionFraction: Double {
            (position - range.lowerBound) / (range.upperBound - range.lowerBound)
        }
    }

    static let maximumObservations = 8192
    static let maximumGapMeters = 60.0

    static func visibleRange(position: Double, total: Double) -> ClosedRange<Double>? {
        guard position.isFinite, total.isFinite, total > 0,
              (0...total).contains(position) else { return nil }
        let length = min(600, total)
        let lower = min(max(0, position - 100), total - length)
        return lower...(lower + length)
    }

    static func make(position: Double, total: Double,
                     observations: [Observation]) -> Snapshot? {
        guard let range = visibleRange(position: position, total: total),
              observations.count <= maximumObservations,
              observations.allSatisfy({ $0.meters.isFinite && (0...total).contains($0.meters) }),
              zip(observations, observations.dropFirst()).allSatisfy({ $0.meters <= $1.meters }) else {
            return nil
        }
        var unique: [Observation] = []
        for observation in observations {
            let height = observation.elevation.flatMap {
                $0.isFinite && (-1000...10000).contains($0) ? $0 : nil
            }
            if let last = unique.last, last.meters == observation.meters {
                // Conflicting duplicate station heights never become a line.
                unique[unique.count - 1] = Observation(meters: last.meters,
                    elevation: last.elevation == height ? height : nil)
            } else {
                unique.append(Observation(meters: observation.meters, elevation: height))
            }
        }
        var runs: [[Point]] = []
        var run: [Point] = []
        for observation in unique {
            guard let height = observation.elevation else {
                if !run.isEmpty { runs.append(run); run = [] }
                continue
            }
            if let previous = run.last, observation.meters - previous.meters > maximumGapMeters {
                runs.append(run); run = []
            }
            run.append(Point(meters: observation.meters, elevation: height))
        }
        if !run.isEmpty { runs.append(run) }

        func height(at distance: Double, in points: [Point]) -> Double? {
            guard let first = points.first, let last = points.last,
                  distance >= first.meters, distance <= last.meters else { return nil }
            if let exact = points.first(where: { $0.meters == distance }) { return exact.elevation }
            guard let index = points.firstIndex(where: { $0.meters > distance }), index > 0 else { return nil }
            let left = points[index - 1], right = points[index]
            let fraction = (distance - left.meters) / (right.meters - left.meters)
            return left.elevation + (right.elevation - left.elevation) * fraction
        }

        var segments: [[Point]] = []
        for points in runs {
            guard let first = points.first, let last = points.last else { continue }
            let lower = max(range.lowerBound, first.meters)
            let upper = min(range.upperBound, last.meters)
            guard lower <= upper, let start = height(at: lower, in: points) else { continue }
            var clipped = [Point(meters: lower, elevation: start)]
            clipped.append(contentsOf: points.filter { $0.meters > lower && $0.meters < upper })
            if upper > lower, let end = height(at: upper, in: points) {
                clipped.append(Point(meters: upper, elevation: end))
            }
            segments.append(clipped)
        }
        let visibleHeights = segments.flatMap { $0.map(\.elevation) }
        let elevationRange: ClosedRange<Double>?
        if let minimum = visibleHeights.min(), let maximum = visibleHeights.max() {
            let padding = max(1, (maximum - minimum) * 0.08)
            elevationRange = (minimum - padding)...(maximum + padding)
        } else { elevationRange = nil }
        let coveredMeters = segments.reduce(0.0) { total, points in
            total + ((points.last?.meters ?? 0) - (points.first?.meters ?? 0))
        }
        return Snapshot(range: range, position: position, segments: segments,
            elevationRange: elevationRange,
            currentElevation: segments.lazy.compactMap { height(at: position, in: $0) }.first,
            hasGaps: coveredMeters < range.upperBound - range.lowerBound - 0.01)
    }
}
