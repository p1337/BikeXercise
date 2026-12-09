import Foundation
import CoreGraphics

private func mapCameraExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Map camera policy test failed: \(message)\n".utf8))
        exit(1)
    }
}

private func mapCameraApproximatelyEqual(_ left: Double, _ right: Double) -> Bool {
    abs(left - right) < 0.000_001
}

@main
enum MapCameraPolicySelfTest {
    static func main() {

        // BX-024: the measured landscape corridor, not the full bottom HStack.
        for w in stride(from: 400.0, through: 1400, by: 25) {
            for h in stride(from: 240.0, through: 390, by: 30) {
                let s = CGRect(x: 37, y: 19, width: w, height: h)
                let width = LandscapeAnchor.compactMinimapWidth(width: w, height: h, normal: w / 2)
                mapCameraExpect(width == w / 4, "half the old landscape minimap width")
                let l = CGRect(x: s.minX + 10, y: s.maxY - 120, width: width, height: 110)
                for rw in [120.0, 160, 200] {
                    let r = CGRect(x: s.maxX - rw - 10, y: s.maxY - 140, width: rw, height: 130)
                    let a = LandscapeAnchor.landscapeRiderAnchor(surface: s, minimap: l, controls: r)
                    let gap = r.minX - l.maxX
                    if gap < 58 {
                        mapCameraExpect(a == nil, "narrow corridor falls back to original anchor")
                    } else {
                        mapCameraExpect(a != nil, "valid landscape corridor")
                        if let a {
                            let x = s.minX + a.x * w
                            mapCameraExpect(abs((x - l.maxX) - (r.minX - x)) < 1e-8, "equal edge distances")
                            mapCameraExpect(abs(a.y - 0.65) < 1e-8, "lower visible anchor")
                            mapCameraExpect(x - l.maxX >= 29 - 1e-8, "rotated marker fits")
                        }
                    }
                }
            }
        }
        let portraitSurface = CGRect(x: 0, y: 0, width: 390, height: 844)
        mapCameraExpect(LandscapeAnchor.compactMinimapWidth(width: 390, height: 844, normal: 195) == 195,
                        "portrait minimap remains unchanged")
        mapCameraExpect(LandscapeAnchor.landscapeRiderAnchor(surface: portraitSurface, minimap: portraitSurface, controls: portraitSurface) == nil,
                        "portrait uses existing camera target")
        let landscapeSurface = CGRect(x: 0, y: 0, width: 844, height: 390)
        mapCameraExpect(LandscapeAnchor.landscapeRiderAnchor(surface: landscapeSurface, minimap: .zero, controls: landscapeSurface) == nil,
                        "missing layout falls back")
        mapCameraExpect(LandscapeAnchor.landscapeRiderAnchor(surface: landscapeSurface, minimap: landscapeSurface, controls: landscapeSurface) == nil,
                        "overlap falls back")
        mapCameraExpect(LandscapeAnchor.landscapeRiderAnchor(surface: landscapeSurface,
            minimap: CGRect(x: 0, y: 0, width: 100, height: 10), controls: CGRect(x: 700, y: 260, width: 140, height: 130)) == nil,
                        "stale top layout falls back")

        // App switches must not create simulated distance or a world flyover.
        mapCameraExpect(IndoorResumePolicy.simulationStep(elapsed: 2.5) == 0,
            "suspension is not simulated distance")
        mapCameraExpect(IndoorResumePolicy.simulationStep(elapsed: -2) == 0,
            "out-of-order time is not simulated distance")
        mapCameraExpect(mapCameraApproximatelyEqual(IndoorResumePolicy.simulationStep(elapsed: 1.0 / 30), 1.0 / 30),
            "executed background ticks still advance normally")
        let cameraRange = IndoorResumePolicy.maximumOffset(distance: 112)
        var displacement = (east: 0.0, north: 0.0)
        for _ in 0..<10_000 {
            displacement = IndoorResumePolicy.boundedOffset(east: displacement.east + 50_000,
                north: displacement.north + 50_000, distance: 112)
            mapCameraExpect(hypot(displacement.east, displacement.north) <= cameraRange + 0.000001,
                "even thousands of bad projections cannot walk the camera away")
        }
        let nonfinite = IndoorResumePolicy.boundedOffset(east: .infinity, north: .nan, distance: 112)
        mapCameraExpect(nonfinite.east == 0 && nonfinite.north == 0,
            "invalid terrain coordinates cannot corrupt the camera")
        mapCameraExpect(IndoorResumePolicy.requiresReanchor(frameGap: 2.5, riderMovement: 0,
            previousOffset: 10, nativeOffset: 10, nativeDistance: 112, requestedDistance: 112),
            "returning from Control Center reanchors even when rider did not move")
        mapCameraExpect(IndoorResumePolicy.requiresReanchor(frameGap: 1.0 / 30, riderMovement: 0,
            previousOffset: 10, nativeOffset: 100_000, nativeDistance: 112, requestedDistance: 112),
            "a restored native map hundreds of kilometers away must be replaced")
        mapCameraExpect(IndoorResumePolicy.requiresReanchor(frameGap: 1.0 / 30, riderMovement: 0,
            previousOffset: 10, nativeOffset: 10, nativeDistance: 100_000, requestedDistance: 112),
            "an unexpectedly zoomed-out native map must be replaced")
        mapCameraExpect(!IndoorResumePolicy.requiresReanchor(frameGap: 1.0 / 30, riderMovement: 5,
            previousOffset: cameraRange, nativeOffset: cameraRange, nativeDistance: 112, requestedDistance: 112),
            "normal motion at the correction limit must not reset")
        let viewport = CGSize(width: 390, height: 700)
        let preferred = CGPoint(x: 195, y: 545)
        for rect in [
            CGRect(x: 8, y: 465, width: 185, height: 104),
            CGRect(x: 60, y: 470, width: 185, height: 104),
            CGRect(x: 100, y: 490, width: 185, height: 104)
        ] {
            let shifted = MapCameraPolicy.unobscuredRiderPoint(
                preferred: preferred, mapSize: viewport, overlay: rect, cockpitBottom: 130
            )
            mapCameraExpect(!rect.insetBy(dx: -32, dy: -32).contains(shifted),
                            "floating camera must not hide the rider")
            mapCameraExpect(shifted.y <= preferred.y && shifted.y >= 162,
                            "rider must remain clear of cockpit and lower controls")
        }
        mapCameraExpect(MapCameraPolicy.unobscuredRiderPoint(
            preferred: preferred, mapSize: viewport,
            overlay: CGRect(x: 8, y: 200, width: 185, height: 104),
            cockpitBottom: 130
        ) == preferred, "a distant camera must not move the map")
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 500,
                speedKmh: 32,
                distanceToNextManeuverMeters: nil
            ) == 2_500,
            "high speed must preserve useful route context without a maneuver"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 3_000,
                speedKmh: 32,
                distanceToNextManeuverMeters: 950
            ) == 1_800,
            "an upcoming maneuver must override a wide speed zoom"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 3_000,
                speedKmh: 32,
                distanceToNextManeuverMeters: 180
            ) == 750,
            "the camera must close in progressively before the maneuver"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 250,
                speedKmh: 18,
                distanceToNextManeuverMeters: 50
            ) == 500,
            "the closest maneuver band must remain readable at riding speed"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 400,
                speedKmh: 5,
                distanceToNextManeuverMeters: 50
            ) == 400,
            "auto zoom must never widen an already closer user preference"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: .nan,
                speedKmh: .infinity,
                distanceToNextManeuverMeters: -1
            ) == MapCameraPolicy.minimumZoomMeters,
            "invalid stored or live values must fail to bounded defaults"
        )
        let flat = MapCameraPolicy.lookAheadDistance(zoomMeters: 1_500, is3D: false)
        let pitched = MapCameraPolicy.lookAheadDistance(zoomMeters: 1_500, is3D: true)
        mapCameraExpect(
            mapCameraApproximatelyEqual(flat, 330),
            "flat look-ahead must hold the rider in the lower map third"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(pitched, 330),
            "pitched look-ahead must hold the rider in the lower map third"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                MapCameraPolicy.lookAheadDistance(zoomMeters: -1, is3D: false),
                55
            ),
            "invalid low zoom values must be clamped"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                MapCameraPolicy.lookAheadDistance(zoomMeters: 50_000, is3D: true),
                2_200
            ),
            "invalid high zoom values must be clamped"
        )
        mapCameraExpect(
            MapCameraPolicy.pitchDegrees(is3DEnabled: true, visualTiltDegrees: 30) == 60,
            "the full rider-facing tilt must create a clearly inclined MapKit camera"
        )
        mapCameraExpect(
            MapCameraPolicy.pitchDegrees(is3DEnabled: false, visualTiltDegrees: 30) == 0,
            "disabled 3D must return to a flat map"
        )
        mapCameraExpect(
            MapCameraPolicy.pitchDegrees(is3DEnabled: true, visualTiltDegrees: 100) == 60
                && MapCameraPolicy.pitchDegrees(is3DEnabled: true, visualTiltDegrees: -10) == 0,
            "saved tilt values must remain inside the supported 0...30 degree range"
        )
        let phoneHeight = 844.0
        let controlTop = phoneHeight - 34 - 84
        let riderY = MapCameraPolicy.riderScreenY(
            viewHeight: phoneHeight,
            controlHitSize: 84,
            controlsBottomPadding: 34,
            markerDiameter: 42
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                MapCameraPolicy.preferredRiderScreenFraction,
                (2.0 / 3.0) + 0.15
            ),
            "the preferred rider anchor must move down by 15 percent of map height"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                riderY,
                phoneHeight * MapCameraPolicy.preferredRiderScreenFraction
            ),
            "normal screens must apply the complete 15 percent lowering"
        )
        mapCameraExpect(
            riderY + 21 + MapCameraPolicy.minimumRiderControlGap <= controlTop,
            "the rider marker must never enter the bottom control hit area"
        )
        let compactRiderY = MapCameraPolicy.riderScreenY(
            viewHeight: 300,
            controlHitSize: 84,
            controlsBottomPadding: 34,
            markerDiameter: 42
        )
        mapCameraExpect(
            compactRiderY + 21 + MapCameraPolicy.minimumRiderControlGap <= 300 - 34 - 84,
            "compact screens must move the rider upward before controls overlap"
        )
        let navigationRiderY = MapCameraPolicy.riderScreenY(
            viewHeight: 568,
            controlHitSize: 84,
            controlsBottomPadding: 34,
            markerDiameter: 42,
            additionalBottomReservedHeight: 82
        )
        mapCameraExpect(
            navigationRiderY + 21 + MapCameraPolicy.minimumRiderControlGap
                <= 568 - 34 - 84 - 82,
            "an active navigation banner must also reserve space above the rider"
        )
        // The real glass control row can sit above the estimated safe-area
        // boundary, for example on a full-screen iPhone with a home indicator.
        let measuredTop = 635.0
        let measuredY = MapCameraPolicy.riderScreenY(
            viewHeight: 844, controlHitSize: 90, controlsBottomPadding: 34,
            markerDiameter: 42, measuredControlsTop: measuredTop
        )
        mapCameraExpect(measuredY + 21 + MapCameraPolicy.minimumRiderControlGap <= measuredTop,
            "measured control edge, rather than a fixed padding estimate, must determine clearance")
        mapCameraExpect(mapCameraApproximatelyEqual(measuredY, measuredTop - 36),
            "measured control edge must preserve the marker radius and gap")
        let measuredWithBanner = MapCameraPolicy.riderScreenY(
            viewHeight: 844, controlHitSize: 90, controlsBottomPadding: 34,
            markerDiameter: 42, additionalBottomReservedHeight: 82, measuredControlsTop: measuredTop
        )
        mapCameraExpect(mapCameraApproximatelyEqual(measuredWithBanner, measuredTop - 36 - 82),
            "navigation banner must be reserved above the measured control edge")
        let invalidMeasurement = MapCameraPolicy.riderScreenY(
            viewHeight: phoneHeight, controlHitSize: 84, controlsBottomPadding: 34,
            markerDiameter: 42, measuredControlsTop: .nan
        )
        mapCameraExpect(mapCameraApproximatelyEqual(invalidMeasurement, riderY),
            "invalid geometry must fall back to estimated bounds")
        // Regression: the real control edge is the anchor at every screen size.
        for height in [300.0, 568, 844, 932, 1_200] {
            for fraction in [0.55, 0.72, 0.88] {
                let edge = height * fraction
                for radius in [15.0, 21] {
                    let y = MapCameraPolicy.controlLockedRiderY(
                        viewHeight: height, controlsTop: edge, markerRadius: radius)
                    mapCameraExpect(mapCameraApproximatelyEqual(y + radius + 15, edge),
                        "locked marker must maintain exactly 15 points of control clearance")
                }
            }
        }
        let dt = 1.0 / 30
        var lockedLow = IndoorCameraMotionPolicy.FollowController()
        var lockedHigh = IndoorCameraMotionPolicy.FollowController()
        let lowLock = lockedLow.step(requestedDistance: 112, speedMps: 95 / 3.6,
            railForward: 45, railLateral: 20, markerX: 0.55, markerY: 0.76,
            cameraBehind: true, dt: dt, lockedTargetY: 0.65)
        let highLock = lockedHigh.step(requestedDistance: 112, speedMps: 95 / 3.6,
            railForward: -45, railLateral: -20, markerX: 0.45, markerY: 0.54,
            cameraBehind: true, dt: dt, lockedTargetY: 0.65)
        mapCameraExpect(lowLock.forward < highLock.forward && lowLock.lateral > highLock.lateral,
            "locked target corrects both axes even inside the old wide tracking corridor")
        var h = 0.0, v = 0.0
        for i in 0..<120 {
            let step = IndoorCameraMotionPolicy.stepHeading(current: h, target: i % 2 == 0 ? 2 : 358, angularVelocity: v, dt: dt)
            h = step.heading; v = step.velocity
        }
        mapCameraExpect(abs(h) < 0.000001 && v == 0, "minor route jitter must not rotate camera")
        h = 350; v = 0
        for _ in 0..<240 {
            let step = IndoorCameraMotionPolicy.stepHeading(current: h, target: 80, angularVelocity: v, dt: dt)
            mapCameraExpect(abs(step.velocity - v) <= 40 * dt + 0.000001, "angular acceleration limit")
            mapCameraExpect(abs(IndoorCameraMotionPolicy.angleDelta(h, step.heading)) <= 24 * dt + 0.000001, "angular velocity limit")
            h = step.heading; v = step.velocity
        }
        mapCameraExpect(abs(IndoorCameraMotionPolicy.angleDelta(h, 80)) <= 4, "camera must eventually turn across north")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.25, y: 0.5) == nil &&
            IndoorCameraMotionPolicy.correctionTarget(x: 0.75, y: 0.5) == nil, "entire central 50 percent must remain free of camera corrections")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.78, y: 0.5)?.x == 0.72, "correct toward right boundary, not center")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.22, y: 0.5)?.x == 0.28, "correct toward left boundary, not center")
        let rig = IndoorCameraMotionPolicy.groundRig(distance: 112, forwardOffset: 1_000, lateralOffset: -1_000)
        mapCameraExpect(rig.clearance >= 3.5 && rig.reach - rig.forward >= rig.reach * 0.64,
            "camera eye must remain behind the rider with positive ground clearance")
        mapCameraExpect(mapCameraApproximatelyEqual(hypot(rig.reach, rig.clearance), 112),
            "camera zoom must define relative slant distance, not absolute altitude")
        let close = IndoorCameraMotionPolicy.groundRig(distance: 60, forwardOffset: .nan, lateralOffset: .infinity)
        mapCameraExpect(close.forward == 0 && close.lateral == 0 && close.clearance > 0,
            "invalid tracking corrections must preserve a valid ground-relative rig")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.5, y: 0.85)?.y == 0.71,
            "a descending rider nearing the bottom must be brought back into view")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.5, y: 0.70) == nil,
            "the lower-third tracking corridor must not cause needless camera adjustments")
        let route = [0.0, 100, 206, 333, 337, 500, 900, 1_400, 4_000]
        let probes = IndoorTerrainSamplingPolicy.sampleDistances(routeDistances: route, along: 300, cameraDistance: 112)
        mapCameraExpect(probes.contains(333) && probes.contains(337),
            "nearby road vertices must be retained for terrain projection")
        mapCameraExpect(probes.first == 48 && probes.last == 1008,
            "terrain sample window must cover the preceding and upcoming road")
        let dense = (0...60_000).map(Double.init)
        let wide = IndoorTerrainSamplingPolicy.sampleDistances(routeDistances: dense, along: 20_000, cameraDistance: 6_000)
        mapCameraExpect(wide.count <= IndoorTerrainSamplingPolicy.maximumSamples && wide == wide.sorted(),
            "terrain samples must stay sorted and bounded at maximum zoom")
        mapCameraExpect(IndoorTerrainSamplingPolicy.lineWidthPoints == 4.5,
            "route stroke must remain a constant screen-space width")
        // Regressions for the old correction-limit snap on steep terrain.
        var downhill = IndoorCameraMotionPolicy.FollowController()
        var uphill = IndoorCameraMotionPolicy.FollowController()
        let low = downhill.step(requestedDistance: 112, speedMps: 0,
            railForward: 0, railLateral: 0, markerX: 0.5, markerY: 0.84,
            cameraBehind: true, dt: dt)
        let high = uphill.step(requestedDistance: 112, speedMps: 0,
            railForward: 0, railLateral: 0, markerX: 0.5, markerY: 0.30,
            cameraBehind: true, dt: dt)
        mapCameraExpect(low.forward < high.forward,
            "a descending low marker must move the look-at point backward, not forward")

        var follow = IndoorCameraMotionPolicy.FollowController()
        var previous = follow.step(requestedDistance: 112, speedMps: 0,
            railForward: 28, railLateral: 12, markerX: 0.5, markerY: 0.66,
            cameraBehind: true, dt: dt)
        var peakDistance = previous.distance
        for i in 0..<540 {
            // Simulate ordinary terrain, then a long descent reaching the
            // correction limit, missing annotation frames, and recovery.
            let markerY: Double? = i < 60 ? 0.66 :
                (i < 210 ? 0.96 : (i < 240 ? nil : 0.66))
            let next = follow.step(requestedDistance: 112, speedMps: 0,
                railForward: 28, railLateral: 12,
                markerX: markerY == nil ? nil : 0.5, markerY: markerY,
                cameraBehind: i < 210 || i >= 240, dt: dt)
            mapCameraExpect(abs(log(next.distance / previous.distance)) <= 1.25 * dt + 0.000001,
                "zoom must not jump at saturation, marker loss, or recovery")
            mapCameraExpect(abs(next.forward - previous.forward) <= max(12, next.distance * 1.5) * dt + 0.01,
                "longitudinal correction must never snap to zero at its limit")
            mapCameraExpect(abs(next.lateral - previous.lateral) <= max(12, next.distance * 1.5) * dt + 0.01,
                "lateral correction must remain continuous")
            mapCameraExpect(abs(next.forward) <= next.distance * 0.25 + 0.000001 &&
                abs(next.lateral) <= next.distance * 0.32 + 0.000001,
                "the focus must stay close to the true rider")
            peakDistance = max(peakDistance, next.distance)
            previous = next
        }
        mapCameraExpect(peakDistance > 112 * 1.5, "visibility pressure must enable distance assistance")
        mapCameraExpect(previous.distance < 140, "stable tracking must restore the manual zoom gradually")
        var sprint = IndoorCameraMotionPolicy.FollowController()
        let fast = sprint.step(requestedDistance: 60, speedMps: 483 / 3.6,
            railForward: 0, railLateral: 0, markerX: 0.5, markerY: 0.66,
            cameraBehind: true, dt: dt)
        mapCameraExpect(fast.distance >= 483 / 3.6 * 1.25 - 0.000001,
            "extreme demo speeds require enough room for the camera to follow")
        mapCameraExpect(MapCameraPolicy.followHeading(current: 137, requested: 0, speedKmh: 0) == 137,
            "recentring at standstill preserves the real map heading")
        mapCameraExpect(MapCameraPolicy.followHeading(current: 215, requested: 10, speedKmh: 1.9) == 215,
            "low-speed GPS jitter does not rotate the map")
        mapCameraExpect(MapCameraPolicy.followHeading(current: 137, requested: 270, speedKmh: 25) == 270,
            "moving rider follows the direction of travel")
        let interval = OutdoorMapMotionPolicy.duration(fixInterval: 1)
        mapCameraExpect(interval >= 0.9 && interval <= 1.0, "smooth movement fills the GPS interval")
        mapCameraExpect(OutdoorMapMotionPolicy.duration(fixInterval: 10) == 1.15,
            "a stale fix does not create unbounded display lag")
        mapCameraExpect(OutdoorMapMotionPolicy.fraction(elapsed: 3, duration: 1) == 1,
            "do not extrapolate beyond a measured GPS position")
        mapCameraExpect(mapCameraApproximatelyEqual(
            OutdoorMapMotionPolicy.heading(350, 10, fraction: 0.5), 0),
            "heading takes the shortest arc across north")
        mapCameraExpect(abs(OutdoorMapMotionPolicy.longitude(179.9, -179.9, fraction: 0.5)) > 179.99,
            "longitude interpolation never circles the globe")
        mapCameraExpect(mapCameraApproximatelyEqual(
            OutdoorMapMotionPolicy.zoom(500, 2000, fraction: 0.5), 1000),
            "zoom is continuous and logarithmic")
        mapCameraExpect(!OutdoorMapMotionPolicy.needsCameraUpdate(
            movementMeters: 0, headingDelta: 0, distanceDelta: 0, pitchDelta: 0),
            "identical sensor/timer updates do not redraw the native camera")
        mapCameraExpect(OutdoorMapMotionPolicy.needsCameraUpdate(
            movementMeters: 0.3, headingDelta: 0, distanceDelta: 0, pitchDelta: 0),
            "actual motion is rendered")
        var anchor = 0.0
        for _ in 0..<90 {
            let next = OutdoorMapMotionPolicy.anchorStep(current: anchor, target: 100, dt: 1.0/30, bound: 80)
            mapCameraExpect(next >= anchor && next <= 80, "bounded anchor correction without snapping")
            anchor = next
        }
        mapCameraExpect(anchor > 79, "anchor converges smoothly")
        // BX-024: effective renderer zoom/pitch, including maximum zoom.
        do {
            let frame = 1.0 / 30
            for nominal in [60.0, 112, 1000, 12000] {
                var controller = IndoorCameraSaturationPolicy()
                var previous = controller.step(nominal: nominal, flat: false, errorFraction: 0,
                                               offsetFraction: 0, seconds: frame)
                mapCameraExpect(abs(previous.distance - nominal) < 0.00001 && previous.pitch == 55, "initial camera")
                for _ in 0..<240 {
                    let next = controller.step(nominal: nominal, flat: false, errorFraction: 0.06,
                                               offsetFraction: 0.83, seconds: frame)
                    mapCameraExpect(next.distance >= previous.distance - 0.00001 && next.distance <= 12000, "pressure zoom")
                    mapCameraExpect(next.pitch <= previous.pitch && previous.pitch - next.pitch <= 15 * frame + 0.00001 && next.pitch >= 20, "pitch slew")
                    mapCameraExpect(abs(log(next.distance / previous.distance)) <= 0.75 * frame + 0.000001, "distance slew")
                    previous = next
                }
                mapCameraExpect(previous.pitch < 25, "max zoom still adjusts pitch")
                if nominal < 4000 { mapCameraExpect(previous.distance > nominal * 2, "assistance") }
                let held = previous
                for _ in 0..<180 {
                    previous = controller.step(nominal: nominal, flat: false, errorFraction: 0.005,
                                               offsetFraction: 0.82, seconds: frame)
                }
                mapCameraExpect(previous.pitch == held.pitch && previous.distance >= held.distance - 0.001, "no release near saturation")
                for _ in 0..<1200 {
                    let next = controller.step(nominal: nominal, flat: false, errorFraction: 0.005,
                                               offsetFraction: 0.1, seconds: frame)
                    mapCameraExpect(next.pitch - previous.pitch <= 4 * frame + 0.00001 && log(previous.distance / next.distance) <= 0.45 * frame + 0.000001, "slow recovery")
                    previous = next
                }
                mapCameraExpect(previous.pitch > 54 && abs(previous.distance / nominal - 1) < 0.01, "recovery")
            }
            var flat = IndoorCameraSaturationPolicy()
            for _ in 0..<300 {
                let a = flat.step(nominal: 60, flat: true, errorFraction: nil, offsetFraction: 0, seconds: frame)
                mapCameraExpect(a.pitch == 0, "flat mode")
            }
            var invalid = IndoorCameraSaturationPolicy()
            let a = invalid.step(nominal: .nan, flat: false, errorFraction: .infinity, offsetFraction: .nan, seconds: .nan)
            mapCameraExpect(abs(a.distance - 112) < 0.001 && a.pitch == 55, "invalid projection")
            print("BX-024 effective camera policy: 8000 assertions passed")
        }
        // BX-024: retain scalar assistance only on a native map mode change.
        // Invalidation of native tracking itself is still mandatory.
        do {
            for dt in [1.0/120, 1.0/60, 1.0/30, 0.1] {
                for nominal in [60.0, 112, 1000, 12000] {
                    for pressure in [true, false] {
                        var c = IndoorCameraSaturationPolicy()
                        for _ in 0..<Int(6/dt) {
                            _ = c.step(nominal: nominal, flat: true, errorFraction: 0.3,
                                       offsetFraction: 0.9, seconds: dt)
                        }
                        let prior = c.distance!
                        mapCameraExpect(c.pitch == 0, "flat remains flat")
                        c.invalidateProjectionEvidence()
                        for _ in 0..<8 {
                            let a = c.step(nominal: nominal, flat: false, errorFraction: nil,
                                           offsetFraction: 0, seconds: 0)
                            mapCameraExpect(a.pitch == 0 && abs(a.distance-prior)<1e-8,
                                            "mode change and settling preserve scalar assistance")
                        }
                        var previous = c.step(nominal: nominal, flat: false,
                            errorFraction: pressure ? 0.3 : 0, offsetFraction: pressure ? 0.9 : 0, seconds: 0)
                        for _ in 0..<Int(25/dt) {
                            let next = c.step(nominal: nominal, flat: false,
                                errorFraction: pressure ? 0.3 : 0, offsetFraction: pressure ? 0.9 : 0, seconds: dt)
                            mapCameraExpect(next.pitch >= 0 && next.pitch <= 55, "pitch bounds")
                            mapCameraExpect(abs(next.pitch-previous.pitch) <= 15*dt+1e-8, "finite pitch slew")
                            mapCameraExpect(abs(log(next.distance/previous.distance)) <= 0.75*dt+1e-8, "finite zoom slew")
                            mapCameraExpect(next.distance >= 60 && next.distance <= 12000, "zoom bounds")
                            previous = next
                        }
                        mapCameraExpect(abs(previous.pitch-(pressure ? 20 : 55))<1e-7, "converges")
                        c.invalidateProjectionEvidence()
                        let flat = c.step(nominal: nominal, flat: true, errorFraction: nil,
                                          offsetFraction: 0, seconds: 0)
                        mapCameraExpect(flat.pitch == 0 && abs(flat.distance-previous.distance)<1e-8, "explicit flat mode")
                        c = IndoorCameraSaturationPolicy()
                        let fullReset = c.step(nominal: nominal, flat: false, errorFraction: nil,
                                               offsetFraction: 0, seconds: 0)
                        mapCameraExpect(fullReset.pitch == 55 && abs(fullReset.distance-nominal)<1e-8, "full reset stays full")
                    }
                }
            }
            var p = IndoorCameraSaturationPolicy()
            _ = p.step(nominal: 112, flat: true, errorFraction: 0.4, offsetFraction: 1, seconds: 0.1)
            _ = p.step(nominal: 112, flat: true, errorFraction: 0.4, offsetFraction: 1, seconds: 0.1)
            p.invalidateProjectionEvidence()
            let first = p.step(nominal: 112, flat: false, errorFraction: 0.4, offsetFraction: 1, seconds: 0.1)
            mapCameraExpect(abs(first.distance-112)<1e-8, "no old pressure evidence")
            print("BX-024 camera mode transition regression passed")
        }
        print("Map camera policy self-test passed")
    }
}
