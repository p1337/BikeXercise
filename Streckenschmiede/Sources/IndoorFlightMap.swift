import SwiftUI
import MapKit
import UIKit

struct IndoorFlightPose {
    let center: CLLocationCoordinate2D
    let distance: Double
    let heading: Double
}

/// Immutable simulation geometry. A renderer never replaces it with a
/// different road just to obtain Apple's private native route format.
struct IndoorFlightRoute {
    let id = UUID()
    let coordinates: [CLLocationCoordinate2D]
    let distances: [Double]

    func coordinate(at meters: Double) -> CLLocationCoordinate2D? {
        guard coordinates.count == distances.count, !coordinates.isEmpty,
              let last = distances.last, meters.isFinite else { return nil }
        let d = min(last, max(0, meters))
        var lo = 0, hi = distances.count - 1
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if distances[mid] < d { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return coordinates[0] }
        let span = distances[lo] - distances[lo - 1]
        let t = span > 0 ? (d - distances[lo - 1]) / span : 0
        let a = coordinates[lo - 1], b = coordinates[lo]
        let delta = (b.longitude - a.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
        return CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * t,
            longitude: (a.longitude + delta * t + 540).truncatingRemainder(dividingBy: 360) - 180)
    }
}

/// The 3D route uses the actual laid-out MapKit terrain annotation
/// positions. No independent flat coordinate projection is drawn over
/// the map. Retain native geographic overlays for the flat street view.
struct IndoorFlightMap: UIViewRepresentable {
    let pose: IndoorFlightPose?
    let rider: CLLocationCoordinate2D?
    let riderHeading: Double
    let riderSpeedMps: Double
    let route: IndoorFlightRoute?
    let routeAlong: Double
    let freeRide: Bool
    let signalPaths: [[CLLocationCoordinate2D]]
    let controlsTopFraction: Double?
    var landscapeAnchorFraction: CGPoint? = nil
    var resumeRevision: Int = 0
    var streetView = false
    var ghostMarkers: [GhostMapMarker] = []

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface(frame: .zero)
        surface.map.delegate = context.coordinator
        surface.onLayout = { [weak coordinator = context.coordinator, weak surface] in
            guard let coordinator, let surface else { return }
            coordinator.apply(to: surface, force: true)
        }
        surface.onFrame = { [weak coordinator = context.coordinator] in
            coordinator?.advanceCameraFrame()
        }
        surface.onTrackingReset = { [weak coordinator = context.coordinator] in
            coordinator?.invalidateTracking()
        }
        return surface
    }

    func updateUIView(_ surface: Surface, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(to: surface)
    }

    static func dismantleUIView(_ surface: Surface, coordinator: Coordinator) {
        surface.stopFrames()
        surface.map.delegate = nil
        surface.onLayout = nil
        surface.onFrame = nil
        surface.onTrackingReset = nil
        coordinator.detach()
    }

    final class Surface: UIView {
        let map = MKMapView(frame: .zero)
        let ink = RouteInk(frame: .zero)
        var onLayout: (() -> Void)?
        var onFrame: (() -> Void)?
        var onTrackingReset: (() -> Void)?
        private var laidOutSize: CGSize = .zero
        private var frameLink: CADisplayLink?

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
            map.showsCompass = false
            map.showsScale = false
            map.showsTraffic = false
            map.isUserInteractionEnabled = false
            addSubview(map)
            addSubview(ink)
            ink.isUserInteractionEnabled = false
            ink.accessibilityElementsHidden = true

            // Control Center and app switches may keep the UIView mounted.
            NotificationCenter.default.addObserver(self, selector: #selector(suspendRendering(_:)),
                name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(suspendRendering(_:)),
                name: UIApplication.didEnterBackgroundNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(resumeRendering(_:)),
                name: UIApplication.didBecomeActiveNotification, object: nil)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onTrackingReset?()
            if window == nil { stopFrames(); return }
            startFrames()
        }

        private func startFrames() {
            guard window != nil else { return }
            if frameLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(drawFrame))
                link.preferredFramesPerSecond = 30
                link.add(to: .main, forMode: .common)
                frameLink = link
            }
            frameLink?.isPaused = UIApplication.shared.applicationState != .active
        }

        @objc private func suspendRendering(_ notification: Notification) {
            frameLink?.isPaused = true
            onTrackingReset?()
        }

        @objc private func resumeRendering(_ notification: Notification) {
            onTrackingReset?()
            startFrames()
            DispatchQueue.main.async { [weak self] in self?.startFrames() }
        }

        @objc private func drawFrame() {
            guard UIApplication.shared.applicationState == .active else { return }
            onFrame?()
        }

        func stopFrames() {
            frameLink?.invalidate()
            frameLink = nil
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            map.frame = bounds
            ink.frame = bounds
            if laidOutSize != bounds.size {
                laidOutSize = bounds.size
                onLayout?()
            }
        }
    }

    final class TerrainAnchor: NSObject, MKAnnotation {
        let coordinate: CLLocationCoordinate2D
        let meters: Double
        init(coordinate: CLLocationCoordinate2D, meters: Double) {
            self.coordinate = coordinate
            self.meters = meters
        }
    }

    typealias ProjectedSample = IndoorTerrainProjectedSample

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: IndoorFlightMap
        private let ghostRenderer = GhostMapRenderer()
        private weak var surface: Surface?
        private var installedRouteID: UUID?
        private var nativeRouteID: UUID?
        private var nativeAlong = -Double.infinity
        private var nativeBranchSignature: Int?
        private var nativeLines: [MKPolyline] = []
        private var nativeColors: [ObjectIdentifier: UIColor] = [:]
        private var installedStreetView: Bool?
        private var anchors: [Int64: TerrainAnchor] = [:]
        private var orderedAnchors: [TerrainAnchor] = []
        private var sampledDistances: [Double] = []
        private var branchAnchors: [[TerrainAnchor]] = []
        private var branchSignature: Int?
        private var lastSampleAlong = -Double.infinity
        private var lastSampleZoom = 0.0
        private var marker: MKPointAnnotation?
        private var lastPose: IndoorFlightPose?
        private var lastCameraRider: CLLocationCoordinate2D?
        private var lastFollowFrameTime: CFTimeInterval?
        private var previousGroundPoint: CGPoint?
        private var groundScreenVelocity: CGPoint = .zero
        private var appliedFollowDistance: Double?
        private var appliedFollowPitch: Double?
        private var saturation = IndoorCameraSaturationPolicy()
        private var applyingCamera = false
        private var needsReanchor = true
        private var installedResumeRevision: Int?
        private var projectionSettlesAt: CFTimeInterval = 0

        init(_ parent: IndoorFlightMap) { self.parent = parent }

        private func local(_ point: CLLocationCoordinate2D, origin: CLLocationCoordinate2D) -> (east: Double, north: Double) {
            let scale = 111_320 * max(0.01, cos(origin.latitude * .pi / 180))
            let lon = (point.longitude - origin.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
            return (lon * scale, (point.latitude - origin.latitude) * 111_320)
        }

        private func shifted(_ origin: CLLocationCoordinate2D, east: Double, north: Double) -> CLLocationCoordinate2D {
            let scale = 111_320 * max(0.01, cos(origin.latitude * .pi / 180))
            return CLLocationCoordinate2D(
                latitude: origin.latitude + north / 111_320,
                longitude: (origin.longitude + east / scale + 540).truncatingRemainder(dividingBy: 360) - 180)
        }

        private func key(_ meters: Double) -> Int64 { Int64((meters * 1000).rounded()) }

        func invalidateTracking(preservingCameraAssistance: Bool = false) {
            // Do not mutate the rider coordinate or simulation geometry.
            needsReanchor = true
            lastPose = nil
            lastCameraRider = nil
            lastFollowFrameTime = nil
            previousGroundPoint = nil
            groundScreenVelocity = .zero
            appliedFollowDistance = nil
            appliedFollowPitch = nil
            if preservingCameraAssistance {
                saturation.invalidateProjectionEvidence()
            } else {
                saturation = IndoorCameraSaturationPolicy()
            }
            projectionSettlesAt = 0
            lastSampleAlong = -Double.infinity
        }

        func apply(to surface: Surface, force: Bool = false) {
            self.surface = surface
            let map = surface.map
            if installedResumeRevision != parent.resumeRevision {
                installedResumeRevision = parent.resumeRevision
                invalidateTracking()
            }
            guard UIApplication.shared.applicationState == .active,
                  surface.window != nil, map.bounds.width > 0, map.bounds.height > 0 else { return }
            if installedStreetView != parent.streetView {
                let changingExistingMode = installedStreetView != nil
                installedStreetView = parent.streetView
                map.preferredConfiguration = MKImageryMapConfiguration(
                    elevationStyle: parent.streetView ? .flat : .realistic)
                // Reinstall on configuration changes: MapKit may rebuild its
                // overlay renderer when switching between flat and 3D terrain.
                nativeAlong = -.infinity
                invalidateTracking(preservingCameraAssistance: changingExistingMode)
            }
            if parent.streetView {
                synchronizeNativeRoute(on: map)
            } else {
                removeNativeRoute(from: map)
                synchronizeBranchAnchors(on: map)
            }
            surface.ink.isHidden = parent.streetView
            synchronizeMarker(on: map)
            ghostRenderer.update(parent.ghostMarkers, on: map)
            if needsReanchor || lastPose == nil || force {
                updateCamera(on: map, actual: marker.flatMap { annotationPoint($0, on: map) }, force: true)
            }
            rotateMarker(on: map)
            render()
        }

        private func removeNativeRoute(from map: MKMapView) {
            guard !nativeLines.isEmpty else { return }
            map.removeOverlays(nativeLines)
            nativeLines = []
            nativeColors = [:]
            nativeRouteID = nil
            nativeAlong = -.infinity
            nativeBranchSignature = nil
        }

        // Retain MapKit's native geographic route renderer in flat mode.
        private func synchronizeNativeRoute(on map: MKMapView) {
            let route = parent.route
            let along = parent.routeAlong
            var hasher = Hasher()
            for path in parent.signalPaths {
                for p in path { hasher.combine(p.latitude); hasher.combine(p.longitude) }
            }
            let signature = hasher.finalize()
            // A rolling overlay is already over 1 km long. Do not remove and
            // recreate it several times per second at riding speed.
            let redrawDistance = parent.freeRide ? 30.0 : 10.0
            guard nativeRouteID != route?.id || abs(along - nativeAlong) >= redrawDistance ||
                  nativeBranchSignature != signature else { return }
            let previousLines = nativeLines
            nativeLines = []
            nativeRouteID = route?.id
            nativeAlong = along
            nativeBranchSignature = signature
            func add(_ coordinates: [CLLocationCoordinate2D], color: UIColor) {
                guard coordinates.count > 1, coordinates.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { return }
                let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
                nativeLines.append(line)
                nativeColors[ObjectIdentifier(line)] = color
            }
            if let route, route.coordinates.count == route.distances.count,
               let total = route.distances.last, total.isFinite {
                let position = min(total, max(0, along))
                let lower = max(0, position - 250)
                let upper = min(total, position + max(1200, (parent.pose?.distance ?? 112) * 4))
                func part(from start: Double, to end: Double) -> [CLLocationCoordinate2D] {
                    guard end > start, let first = route.coordinate(at: start), let last = route.coordinate(at: end) else { return [] }
                    let interior = route.coordinates.indices.filter {
                        route.distances[$0] > start && route.distances[$0] < end
                    }.map { route.coordinates[$0] }
                    return [first] + interior + [last]
                }
                if parent.freeRide {
                    add(part(from: lower, to: upper), color: .systemCyan)
                } else {
                    add(part(from: lower, to: position), color: .systemGray)
                    add(part(from: position, to: upper), color: .systemBlue)
                }
            }
            for branch in parent.signalPaths.prefix(3) { add(branch, color: .systemGreen) }
            // Install replacement before removing the old line. The native
            // top overlay level avoids ordinary road/label layering, but
            // public MapKit does not guarantee visibility through 3D terrain.
            map.addOverlays(nativeLines, level: .aboveLabels)
            if !previousLines.isEmpty { map.removeOverlays(previousLines) }
            for line in previousLines { nativeColors.removeValue(forKey: ObjectIdentifier(line)) }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = nativeColors[ObjectIdentifier(line)] ?? .systemBlue
            renderer.lineWidth = 7
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        private func synchronizeAnchors(on map: MKMapView, force: Bool) {
            guard let route = parent.route, route.coordinates.count > 1,
                  route.distances.count == route.coordinates.count else {
                if !orderedAnchors.isEmpty { map.removeAnnotations(orderedAnchors) }
                anchors = [:]; orderedAnchors = []; sampledDistances = []; installedRouteID = nil
                lastSampleAlong = -Double.infinity
                return
            }
            let zoom = appliedFollowDistance ?? parent.pose?.distance ?? 112
            let along = parent.routeAlong
            guard force || installedRouteID != route.id || abs(along - lastSampleAlong) >= 24 ||
                abs(zoom - lastSampleZoom) > max(10, lastSampleZoom * 0.18) else { return }
            let distances = IndoorTerrainSamplingPolicy.sampleDistances(
                routeDistances: route.distances, along: along, cameraDistance: zoom)
            var next: [Int64: TerrainAnchor] = [:]
            var added: [TerrainAnchor] = []
            for d in distances {
                guard let coordinate = route.coordinate(at: d),
                      CLLocationCoordinate2DIsValid(coordinate) else { continue }
                let k = key(d)
                if let existing = anchors[k],
                   abs(existing.coordinate.latitude - coordinate.latitude) < 0.00000001,
                   abs(existing.coordinate.longitude - coordinate.longitude) < 0.00000001 {
                    next[k] = existing
                } else {
                    let anchor = TerrainAnchor(coordinate: coordinate, meters: d)
                    next[k] = anchor
                    added.append(anchor)
                }
            }
            let removed = anchors.compactMap { item -> TerrainAnchor? in
                next[item.key] === item.value ? nil : item.value
            }
            if !added.isEmpty { map.addAnnotations(added) }
            if !removed.isEmpty { map.removeAnnotations(removed) }
            anchors = next
            orderedAnchors = next.values.sorted { $0.meters < $1.meters }
            sampledDistances = distances
            installedRouteID = route.id
            lastSampleAlong = along
            lastSampleZoom = zoom
        }

        private func synchronizeBranchAnchors(on map: MKMapView) {
            let validPaths = parent.signalPaths.prefix(3).filter { path in
                path.count >= 2 && path.allSatisfy { CLLocationCoordinate2DIsValid($0) }
            }
            var hasher = Hasher()
            for path in validPaths {
                hasher.combine(path.count)
                for q in path {
                    hasher.combine(Int64((q.latitude * 10_000_000).rounded()))
                    hasher.combine(Int64((q.longitude * 10_000_000).rounded()))
                }
            }
            let signature = hasher.finalize()
            guard signature != branchSignature else { return }
            map.removeAnnotations(branchAnchors.flatMap { $0 })
            branchAnchors = validPaths.map { path in
                path.prefix(40).enumerated().map {
                    TerrainAnchor(coordinate: $0.element, meters: Double($0.offset))
                }
            }
            map.addAnnotations(branchAnchors.flatMap { $0 })
            branchSignature = signature
        }

        private func synchronizeMarker(on map: MKMapView) {
            guard let rider = parent.rider, CLLocationCoordinate2DIsValid(rider) else {
                if let marker { map.removeAnnotation(marker) }
                marker = nil
                return
            }
            if let marker {
                if marker.coordinate.latitude != rider.latitude || marker.coordinate.longitude != rider.longitude {
                    UIView.performWithoutAnimation {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        marker.coordinate = rider
                        CATransaction.commit()
                    }
                }
            } else {
                let annotation = MKPointAnnotation()
                annotation.coordinate = rider
                marker = annotation
                map.addAnnotation(annotation)
            }
        }

        private func annotationPoint(_ annotation: MKAnnotation, on map: MKMapView) -> CGPoint? {
            guard let view = map.view(for: annotation), view.superview != nil,
                  view.window != nil, !view.isHidden,
                  let attachedAnnotation = view.annotation,
                  (attachedAnnotation as AnyObject) === (annotation as AnyObject) else { return nil }
            let p = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: map)
            let extent = max(map.bounds.width, map.bounds.height)
            guard p.x.isFinite, p.y.isFinite, abs(p.x) < extent * 4, abs(p.y) < extent * 4 else { return nil }
            return p
        }

        func advanceCameraFrame() {
            guard !applyingCamera, UIApplication.shared.applicationState == .active,
                  let surface, surface.window != nil else { return }
            let map = surface.map
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            if needsReanchor {
                apply(to: surface, force: true)
                return
            }
            updateCamera(on: map, actual: marker.flatMap { annotationPoint($0, on: map) }, force: false)
            render()
        }

        private func updateCamera(on map: MKMapView, actual: CGPoint?, force: Bool) {
            guard UIApplication.shared.applicationState == .active,
                  let pose = parent.pose, let rider = parent.rider,
                  CLLocationCoordinate2DIsValid(rider), pose.heading.isFinite else { return }
            let width = Double(map.bounds.width), height = Double(map.bounds.height)
            guard width > 0, height > 0 else { return }
            let now = CACurrentMediaTime()
            let gap = now - (lastFollowFrameTime ?? now)
            let dt = min(0.10, max(1.0 / 120, gap))
            lastFollowFrameTime = now
            let angle = pose.heading * .pi / 180
            let nominalDistance = IndoorResumePolicy.cameraDistance(pose.distance)
            // Compare native state with last applied effective zoom, not saved zoom.
            let referenceDistance = lastPose?.distance ?? nominalDistance
            let moved = lastCameraRider.map { previous -> Double in
                let d = local(rider, origin: previous)
                return hypot(d.east, d.north)
            } ?? 0

            let previousOffset = lastCameraRider.flatMap { previous in
                lastPose.map { pose in local(pose.center, origin: previous) }
            }
            // Native renderer may restore a stale or zoomed-out camera.
            // Never feed that projection back into the follow controller.
            let checkNative = lastPose != nil && now >= projectionSettlesAt
            let native = checkNative ? local(map.camera.centerCoordinate, origin: rider) : nil
            let reanchor = needsReanchor || lastPose == nil || IndoorResumePolicy.requiresReanchor(
                frameGap: gap, riderMovement: moved,
                previousOffset: previousOffset.map { hypot($0.east, $0.north) },
                nativeOffset: native.map { hypot($0.east, $0.north) },
                nativeDistance: checkNative ? map.camera.centerCoordinateDistance : nil,
                requestedDistance: referenceDistance)

            let target = lockedPoint(on: map)
            // Actual native annotation is the only 3D feedback measurement.
            let projectedRider: CGPoint? = actual ?? (parent.streetView ? map.convert(rider, toPointTo: map) : nil)
            let measured = projectedRider.flatMap { point -> CGPoint? in
                guard point.x.isFinite, point.y.isFinite,
                      abs(Double(point.x) - width * 0.5) <= width * 1.5,
                      abs(Double(point.y) - height * 0.5) <= height * 1.5 else { return nil }
                return point
            }
            let errorFraction = measured.map {
                hypot(Double($0.x - target.x) / width, Double($0.y - target.y) / height)
            }
            let offsetFraction = previousOffset.map {
                hypot($0.east, $0.north) / IndoorResumePolicy.maximumOffset(distance: referenceDistance)
            } ?? 0
            let effective = saturation.step(nominal: nominalDistance, flat: parent.streetView,
                errorFraction: errorFraction, offsetFraction: offsetFraction,
                seconds: reanchor || now < projectionSettlesAt ? 0 : dt)
            let distance = effective.distance

            var east = distance * 0.065 * sin(angle)
            var north = distance * 0.065 * cos(angle)
            if reanchor {
                previousGroundPoint = nil
                groundScreenVelocity = .zero
                needsReanchor = false
                // Wait for new native annotation layout and terrain.
                projectionSettlesAt = now + 0.20
            } else if let previousOffset {
                east = previousOffset.east
                north = previousOffset.north
            }

            if !reanchor && now >= projectionSettlesAt {
                if let measured {
                    if let previousGroundPoint {
                        let vx = Double(measured.x - previousGroundPoint.x) / dt
                        let vy = Double(measured.y - previousGroundPoint.y) / dt
                        let alpha = CGFloat(1 - exp(-dt / 0.18))
                        groundScreenVelocity.x += (CGFloat(min(width, max(-width, vx))) - groundScreenVelocity.x) * alpha
                        groundScreenVelocity.y += (CGFloat(min(height, max(-height, vy))) - groundScreenVelocity.y) * alpha
                    } else { groundScreenVelocity = .zero }
                    previousGroundPoint = measured
                    // Native 3D motion includes our own camera updates, so
                    // extrapolating it as rider velocity creates feedback jitter.
                    let predicted = parent.streetView
                        ? CGPoint(x: measured.x + groundScreenVelocity.x * 0.04,
                                  y: measured.y + max(0, groundScreenVelocity.y) * 0.04)
                        : measured
                    let dx = Double(predicted.x - target.x), dy = Double(predicted.y - target.y)
                    if hypot(dx, dy) > 8 {
                        let lateral = min(1, max(-1, dx / width)) * distance
                        let forward = -min(1, max(-1, dy / height)) * distance
                        var correctionEast = forward * sin(angle) + lateral * cos(angle)
                        var correctionNorth = forward * cos(angle) - lateral * sin(angle)
                        // Never inverse-project across the horizon or accept
                        // a kilometer-scale correction from a bad viewport.
                        if parent.streetView, map.bounds.contains(predicted), map.bounds.contains(target) {
                            let from = map.convert(target, toCoordinateFrom: map)
                            let to = map.convert(predicted, toCoordinateFrom: map)
                            if CLLocationCoordinate2DIsValid(from), CLLocationCoordinate2DIsValid(to) {
                                let shift = local(to, origin: from)
                                let length = hypot(shift.east, shift.north)
                                if length.isFinite, length > 0.001, length <= distance * 2 {
                                    correctionEast = shift.east
                                    correctionNorth = shift.north
                                }
                            }
                        }
                        let magnitude = hypot(correctionEast, correctionNorth)
                        let limit = max(0.5, distance * 0.25 * dt)
                        if magnitude.isFinite, magnitude > 0 {
                            let factor = min(1 - exp(-dt / 0.55), limit / magnitude)
                            east += correctionEast * factor
                            north += correctionNorth * factor
                        }
                    }
                } else {
                    previousGroundPoint = nil
                    groundScreenVelocity = .zero
                    // Missing annotation: slowly reduce the offset while
                    // zoom/pitch assistance seeks it, never reset at the limit.
                    if !parent.streetView {
                        let retain = exp(-dt / 1.2)
                        east *= retain
                        north *= retain
                    }
                }
            }

            // Hard total bound, not only a per-frame speed limit.
            let bounded = IndoorResumePolicy.boundedOffset(east: east, north: north, distance: distance)
            let center = shifted(rider, east: bounded.east, north: bounded.north)
            guard CLLocationCoordinate2DIsValid(center) else { return }
            let changed = lastPose.map { previous in
                let d = local(center, origin: previous.center)
                return hypot(d.east, d.north) > 0.04 ||
                    abs(IndoorCameraMotionPolicy.angleDelta(previous.heading, pose.heading)) > 0.04 ||
                    abs(previous.distance - distance) > 0.12 ||
                    abs((appliedFollowPitch ?? effective.pitch) - effective.pitch) > 0.04
            } ?? true
            guard reanchor || force || changed || moved > 0.1 else { return }

            applyingCamera = true
            defer { applyingCamera = false }
            let camera = MKMapCamera(lookingAtCenter: center,
                                     fromDistance: distance,
                                     pitch: CGFloat(effective.pitch), heading: pose.heading)
            // No travel animation from the old native camera.
            UIView.performWithoutAnimation {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if reanchor { map.layer.removeAllAnimations() }
                map.setCamera(camera, animated: false)
                CATransaction.commit()
            }
            appliedFollowDistance = distance
            appliedFollowPitch = effective.pitch
            lastPose = IndoorFlightPose(center: center, distance: distance, heading: pose.heading)
            lastCameraRider = rider
        }

        private func lockedPoint(on map: MKMapView) -> CGPoint {
            let height = Double(map.bounds.height)
            // Measure the actual free corridor; only the target changes.
            // The existing bounded camera feedback continues to use the real rider annotation.
            if map.bounds.width > map.bounds.height, let anchor = parent.landscapeAnchorFraction,
               anchor.x.isFinite, anchor.y.isFinite, (0...1).contains(anchor.x), (0...1).contains(anchor.y) {
                return CGPoint(x: map.bounds.minX + anchor.x * map.bounds.width,
                               y: map.bounds.minY + anchor.y * map.bounds.height)
            }
            let controlsTop = parent.controlsTopFraction.map { $0 * height }
            return CGPoint(x: map.bounds.midX, y: CGFloat(MapCameraPolicy.controlLockedRiderY(
                viewHeight: height, controlsTop: controlsTop, markerRadius: 21)))
        }

        func render() {
            guard !applyingCamera, UIApplication.shared.applicationState == .active,
                  let surface, surface.window != nil else { return }
            let map = surface.map
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            rotateMarker(on: map)
            guard !parent.streetView else { return }
            if CACurrentMediaTime() < projectionSettlesAt {
                // A new native camera position must be laid out before
                // displaying route points from its old terrain projection.
                surface.ink.render(samples: [], rider: nil, along: parent.routeAlong,
                                   freeRide: parent.freeRide, zoom: parent.pose?.distance ?? 112,
                                   branches: [])
                return
            }
            synchronizeAnchors(on: map, force: false)
            let markerPoint = parent.route == nil ? nil : marker.flatMap { annotationPoint($0, on: map) }
            // Keep every sampled station, including unavailable or not-yet-laid-out
            // annotations. Dropping holes here would fabricate connectivity.
            let samples = sampledDistances.map { distance in
                ProjectedSample(meters: distance,
                                point: anchors[key(distance)].flatMap { annotationPoint($0, on: map) })
            }
            let branches = branchAnchors.map { path in path.map { annotationPoint($0, on: map) } }
            surface.ink.render(samples: samples, rider: markerPoint, along: parent.routeAlong,
                               freeRide: parent.freeRide,
                               zoom: appliedFollowDistance ?? parent.pose?.distance ?? 112,
                               branches: branches)
        }

        private func rotateMarker(on map: MKMapView) {
            ghostRenderer.rotate(on: map)
            guard let marker, let view = map.view(for: marker) else { return }
            let rotation = CGFloat((parent.riderHeading - map.camera.heading) * .pi / 180)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.transform = CGAffineTransform(rotationAngle: rotation)
            CATransaction.commit()
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let ghost = ghostRenderer.view(for: annotation, on: mapView) { return ghost }
            if annotation is TerrainAnchor {
                let identifier = "terrain-route-anchor"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                view.annotation = annotation
                view.image = Self.anchorImage
                view.centerOffset = .zero
                view.displayPriority = .required
                view.collisionMode = .none
                view.zPriority = .min
                view.isHidden = false
                view.isEnabled = false
                view.isAccessibilityElement = false
                return view
            }
            guard let marker, (annotation as AnyObject) === marker else { return nil }
            let identifier = "indoor-rider-arrow"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            // A single real terrain annotation. Its screen center is both
            // the route connection and the camera feedback measurement.
            view.image = Self.arrowImage
            view.centerOffset = .zero
            view.displayPriority = .required
            view.collisionMode = .none
            view.zPriority = .max
            view.canShowCallout = false
            view.isHidden = false
            view.isEnabled = false
            view.isAccessibilityElement = true
            view.accessibilityLabel = "Fahrradposition"
            return view
        }

        // Do not hide these views: MapKit must lay them out on the 3D terrain.
        // Their virtually transparent image only supplies a valid 2x2 view.
        private static let anchorImage: UIImage = {
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
                context.cgContext.setFillColor(UIColor.black.withAlphaComponent(0.01).cgColor)
                context.cgContext.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
        }()

        // Restore the readable orange arrow before the excessive reduction.
        // No black disk, no world-space scaling, no depth-clipped polygon.
        private static let arrowImage: UIImage = {
            UIGraphicsImageRenderer(size: CGSize(width: 24, height: 30)).image { _ in
                let arrow = UIBezierPath()
                arrow.move(to: CGPoint(x: 12, y: 2))
                arrow.addLine(to: CGPoint(x: 3, y: 27))
                arrow.addLine(to: CGPoint(x: 12, y: 21))
                arrow.addLine(to: CGPoint(x: 21, y: 27))
                arrow.close()
                UIColor.systemOrange.setFill()
                arrow.fill()
                UIColor.black.withAlphaComponent(0.8).setStroke()
                arrow.lineWidth = 1.1
                arrow.lineJoinStyle = .round
                arrow.stroke()
            }
        }()

        func detach() {
            invalidateTracking()
            surface = nil
            anchors = [:]
            orderedAnchors = []
            sampledDistances = []
            branchAnchors = []
            branchSignature = nil
            marker = nil
        }
    }

    final class RouteInk: UIView {
        private let aheadLayer = CAShapeLayer()
        private let pastLayer = CAShapeLayer()
        private let signalLayer = CAShapeLayer()
        private let markerMask = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            clipsToBounds = true // only the screen boundary, never 3D objects
            isOpaque = false
            for line in [pastLayer, aheadLayer, signalLayer] {
                line.fillColor = nil
                line.lineCap = .round
                line.lineJoin = .round
                line.lineWidth = CGFloat(IndoorTerrainSamplingPolicy.lineWidthPoints)
                layer.addSublayer(line)
            }
            pastLayer.strokeColor = UIColor.systemGray.cgColor
            signalLayer.strokeColor = UIColor.systemGreen.cgColor
            signalLayer.shadowColor = UIColor.systemGreen.cgColor
            signalLayer.shadowOpacity = 0.8
            signalLayer.shadowRadius = 4
            signalLayer.shadowOffset = .zero
            markerMask.fillRule = .evenOdd
            markerMask.fillColor = UIColor.black.cgColor
            layer.mask = markerMask
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            aheadLayer.frame = bounds
            pastLayer.frame = bounds
            signalLayer.frame = bounds
            markerMask.frame = bounds
            CATransaction.commit()
        }

        func render(samples: [ProjectedSample], rider: CGPoint?, along: Double,
                    freeRide: Bool, zoom: Double, branches: [[CGPoint?]]) {
            guard bounds.width > 0, bounds.height > 0 else { return }
            var projected = samples
            if let rider {
                // Both colors meet at the actual terrain-projected rider.
                projected.removeAll { abs($0.meters - along) < 0.001 }
                let insertion = projected.firstIndex { $0.meters > along } ?? projected.endIndex
                projected.insert(ProjectedSample(meters: along, point: rider), at: insertion)
            }
            let ahead = CGMutablePath(), past = CGMutablePath()
            var lastRun: Int?
            var lastAhead: CGPoint?, lastPast: CGPoint?
            let extent = max(bounds.width, bounds.height)
            func append(_ path: CGMutablePath, last: inout CGPoint?, from: CGPoint, to: CGPoint) {
                if let last, hypot(last.x - from.x, last.y - from.y) < 0.1 {
                    path.addLine(to: to)
                } else {
                    path.move(to: from)
                    path.addLine(to: to)
                }
                last = to
            }
            for edge in IndoorTerrainProjectionContinuity.edges(
                samples: projected, along: along, zoom: zoom, extent: extent) {
                guard let oldPoint = edge.from.point, let point = edge.to.point else { continue }
                if lastRun != edge.run {
                    lastAhead = nil; lastPast = nil
                    lastRun = edge.run
                }
                let old = edge.from, sample = edge.to
                let gap = sample.meters - old.meters
                if freeRide || old.meters >= along {
                    append(ahead, last: &lastAhead, from: oldPoint, to: point)
                } else if sample.meters <= along {
                    append(past, last: &lastPast, from: oldPoint, to: point)
                } else {
                    let fraction = CGFloat((along - old.meters) / gap)
                    let split = rider ?? CGPoint(x: oldPoint.x + (point.x - oldPoint.x) * fraction,
                                                y: oldPoint.y + (point.y - oldPoint.y) * fraction)
                    append(past, last: &lastPast, from: oldPoint, to: split)
                    append(ahead, last: &lastAhead, from: split, to: point)
                }
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            aheadLayer.strokeColor = (freeRide ? UIColor.systemCyan :
                UIColor(red: 0.03, green: 0.53, blue: 1, alpha: 1)).cgColor
            aheadLayer.path = ahead
            pastLayer.path = past
            let signals = CGMutablePath()
            for branch in branches {
                var previous: CGPoint?
                for sample in branch {
                    guard let point = sample else { previous = nil; continue }
                    if let previous, hypot(point.x - previous.x, point.y - previous.y) < extent * 0.8 {
                        signals.addLine(to: point)
                    } else { signals.move(to: point) }
                    previous = point
                }
            }
            signalLayer.path = signals
            signalLayer.opacity = Float(IndoorTurnDirection.blinkOpacity())
            // The native orange arrow remains above the line visually. The
            // transparent cutout is a screen-space mask, not terrain clipping.
            let mask = CGMutablePath()
            mask.addRect(bounds)
            if let rider {
                mask.addEllipse(in: CGRect(x: rider.x - 12, y: rider.y - 12, width: 24, height: 24))
            }
            markerMask.path = mask
        }
    }
}
