import Foundation

/// Screen-space connectivity only; never alters route geometry, distance, or camera.
struct IndoorTerrainProjectedSample {
    let meters: Double
    let point: CGPoint?
}

struct IndoorTerrainProjectedEdge {
    let from: IndoorTerrainProjectedSample
    let to: IndoorTerrainProjectedSample
    let run: Int
}

enum IndoorTerrainProjectionContinuity {
    static func edges(samples: [IndoorTerrainProjectedSample], along: Double,
                      zoom: Double, extent: CGFloat) -> [IndoorTerrainProjectedEdge] {
        guard along.isFinite, zoom.isFinite, zoom > 0, extent.isFinite, extent > 0 else { return [] }
        var result: [IndoorTerrainProjectedEdge] = []
        var previous: IndoorTerrainProjectedSample?
        var run = 0
        for sample in samples {
            guard sample.meters.isFinite, let point = sample.point,
                  point.x.isFinite, point.y.isFinite else {
                previous = nil
                run += 1
                continue
            }
            if let old = previous, let oldPoint = old.point {
                let gap = sample.meters - old.meters
                let near = min(abs(sample.meters - along), abs(old.meters - along)) < 420
                let allowedGap = near ? 24.0 : max(35, min(320, zoom * 0.17))
                if gap > 0 && gap <= allowedGap &&
                    hypot(point.x - oldPoint.x, point.y - oldPoint.y) < extent * 1.8 {
                    result.append(IndoorTerrainProjectedEdge(from: old, to: sample, run: run))
                } else {
                    run += 1
                }
            }
            previous = sample
        }
        return result
    }
}
