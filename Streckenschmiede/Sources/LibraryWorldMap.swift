import SwiftUI
import MapKit

struct LibraryWorldMapView<Detail: View>: View {
    let sources: [LibraryWorldMapSource]
    let memberships: [String: String]
    private let detail: (String) -> Detail
    @State private var routes: [LibraryWorldMapRoute] = []
    @State private var loading = false
    @State private var processed = 0
    @State private var unavailable = 0
    @State private var crowded = false
    @State private var selectedRideID: String?
    @State private var selection: Selection?
    @State private var reloadRequest = UUID()
    @State private var fitRequest = UUID()
    @State private var loadGeneration = UUID()

    private struct Selection: Identifiable {
        let id = UUID()
        let rideIDs: [String]
    }

    init(sources: [LibraryWorldMapSource], memberships: [String: String],
         @ViewBuilder detail: @escaping (String) -> Detail) {
        self.sources = sources
        self.memberships = memberships
        self.detail = detail
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                LibraryOverviewMap(routes: routes, memberships: memberships,
                    selectedRideID: selectedRideID, fitRequest: fitRequest, loading: loading,
                    onSelect: select, onCrowded: { if crowded != $0 { crowded = $0 } })
                if loading {
                    HStack { ProgressView(); Text("\(processed) / \(sources.count) GPS-Fahrten") }
                        .font(.caption).padding(10).background(.regularMaterial, in: Capsule()).padding()
                }
                if !loading && routes.isEmpty {
                    ContentUnavailableView("Keine lesbaren GPS-Strecken", systemImage: "map",
                        description: Text("Fahrten ohne GPS bleiben in der Bibliothek erreichbar."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("\(routes.count) Fahrten mit GPS · Markierung öffnen und konkrete Fahrt wählen")
                if crowded { Text("Hier liegen viele Fahrten. Weiter hineinzoomen oder eine Markierung öffnen.") }
                if unavailable > 0 { Text("\(unavailable) GPS-Dateien für diese Übersicht nicht lesbar; Originale bleiben in der Bibliothek.") }
            }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
        .navigationTitle("Fahrtenweltkarte")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { fitRequest = UUID() } label: { Image(systemName: "viewfinder") }
                    .accessibilityLabel("Alle Fahrten zeigen").disabled(routes.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { reloadRequest = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Fahrtenkarte neu laden")
            }
        }
        .task(id: reloadRequest) { await loadRoutes() }
        .onChange(of: sources.map(\.id)) { _, _ in reloadRequest = UUID() }
        .sheet(item: $selection) { selected in
            NavigationStack {
                selectionContent(selected)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { selection = nil } } }
            }
        }
    }

    @ViewBuilder private func selectionContent(_ selected: Selection) -> some View {
        if selected.rideIDs.count == 1, let id = selected.rideIDs.first {
            detail(id)
        } else {
            List {
                ForEach(selected.rideIDs, id: \.self) { id in
                    if let source = sources.first(where: { $0.id == id }) {
                        NavigationLink {
                            detail(id).onAppear { selectedRideID = id }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(source.title)
                                Text(source.date, format: .dateTime.day().month().year().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(source.sourceLabel + (source.distance.map { String(format: " · %.1f km", $0 / 1000) } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.navigationTitle("\(selected.rideIDs.count) Fahrten")
        }
    }

    private func select(_ ids: [String]) {
        let ids = Set(ids)
        let ordered = sources.filter { ids.contains($0.id) }.sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date
        }.map(\.id)
        guard !ordered.isEmpty else { return }
        if ordered.count == 1 { selectedRideID = ordered[0] }
        selection = Selection(rideIDs: ordered)
    }

    @MainActor private func loadRoutes() async {
        let generation = UUID()
        loadGeneration = generation
        loading = true
        processed = 0
        unavailable = 0
        routes = []
        defer { if loadGeneration == generation { loading = false } }
        let inputs = sources
        for start in stride(from: 0, to: inputs.count, by: 16) {
            guard !Task.isCancelled, loadGeneration == generation else { return }
            let batch = Array(inputs[start..<min(start + 16, inputs.count)])
            let worker = Task.detached(priority: .utility) { () -> ([LibraryWorldMapRoute], Int) in
                var loaded: [LibraryWorldMapRoute] = []
                var failed = 0
                for source in batch {
                    if Task.isCancelled { break }
                    do { loaded.append(try LibraryWorldMapData.load(source)) }
                    catch { if !Task.isCancelled { failed += 1 } }
                }
                return (loaded, failed)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, loadGeneration == generation else { return }
            routes.append(contentsOf: result.0)
            unavailable += result.1
            processed += batch.count
        }
    }
}

private struct LibraryOverviewMap: UIViewRepresentable {
    let routes: [LibraryWorldMapRoute]
    let memberships: [String: String]
    let selectedRideID: String?
    let fitRequest: UUID
    let loading: Bool
    let onSelect: ([String]) -> Void
    let onCrowded: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        map.showsScale = true
        map.showsCompass = true
        map.showsUserLocation = false
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(map)
    }
    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        map.delegate = nil
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: LibraryOverviewMap
        private var annotations: [String: LibraryGroupAnnotation] = [:]
        private var bounds: [String: MKMapRect] = [:]
        private var revisions: [String: String] = [:]
        private var lineStyles: [ObjectIdentifier: (UIColor, CGFloat)] = [:]
        private var lastFitRequest: UUID?
        private var completedInitialFit = false
        private var userMoved = false
        private var settingViewport = false

        init(_ parent: LibraryOverviewMap) { self.parent = parent }

        func update(_ map: MKMapView) {
            let ids = Set(parent.routes.map(\.id))
            bounds = bounds.filter { ids.contains($0.key) }
            revisions = revisions.filter { ids.contains($0.key) }
            for route in parent.routes where revisions[route.id] != route.revision {
                var rect = MKMapRect.null
                for point in route.segments.flatMap({ $0 }) {
                    let p = MKMapPoint(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
                    rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 1, height: 1))
                }
                bounds[route.id] = rect
                revisions[route.id] = route.revision
            }
            let grouped = Dictionary(grouping: parent.routes) { parent.memberships[$0.id] ?? $0.id }
            for id in Array(annotations.keys) where grouped[id] == nil {
                if let annotation = annotations.removeValue(forKey: id) { map.removeAnnotation(annotation) }
            }
            for (id, members) in grouped {
                guard let representative = members.first(where: { $0.id == id }) ?? members.first else { continue }
                let anchor = representative.anchor
                let coordinate = CLLocationCoordinate2D(latitude: anchor.latitude, longitude: anchor.longitude)
                if let annotation = annotations[id] {
                    annotation.coordinate = coordinate
                    annotation.rideIDs = members.map(\.id)
                } else {
                    let annotation = LibraryGroupAnnotation(groupID: id, coordinate: coordinate, rideIDs: members.map(\.id))
                    annotations[id] = annotation
                    map.addAnnotation(annotation)
                }
            }
            for annotation in map.annotations {
                if let view = map.view(for: annotation) as? MKMarkerAnnotationView { configure(view, annotation: annotation) }
            }
            if parent.routes.isEmpty {
                completedInitialFit = false
                userMoved = false
            } else if lastFitRequest != parent.fitRequest {
                lastFitRequest = parent.fitRequest
                fitAll(map)
            } else if !parent.loading && !completedInitialFit {
                completedInitialFit = true
                if !userMoved { fitAll(map) }
            }
            render(map)
        }

        private func fitAll(_ map: MKMapView) {
            let rect = bounds.values.reduce(MKMapRect.null) { $0.union($1) }
            guard !rect.isNull else { return }
            settingViewport = true
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 60, left: 36, bottom: 60, right: 36), animated: true)
        }

        private func render(_ map: MKMapView) {
            let width = map.visibleMapRect.size.width * MKMetersPerMapPointAtLatitude(map.centerCoordinate.latitude)
            var visible = parent.routes.filter { bounds[$0.id]?.intersects(map.visibleMapRect) == true || $0.id == parent.selectedRideID }
            if width > 150_000 {
                visible = visible.filter { $0.id == parent.selectedRideID }
            } else if width > 25_000 {
                let grouped: [String: [LibraryWorldMapRoute]] = Dictionary(grouping: visible, by: { route in
                    parent.memberships[route.id] ?? route.id
                })
                var bundled: [LibraryWorldMapRoute] = []
                for (groupID, members) in grouped {
                    if let selectedID = parent.selectedRideID,
                       let selected = members.first(where: { $0.id == selectedID }) {
                        bundled.append(selected)
                    } else if let representative = members.first(where: { $0.id == groupID }) {
                        bundled.append(representative)
                    } else if let first = members.first {
                        bundled.append(first)
                    }
                }
                visible = bundled
            }
            visible.sort {
                if ($0.id == parent.selectedRideID) != ($1.id == parent.selectedRideID) { return $0.id == parent.selectedRideID }
                return $0.source.date == $1.source.date ? $0.id < $1.id : $0.source.date > $1.source.date
            }
            let crowded = visible.count > 150
            let shown = Array(visible.prefix(150))
            map.removeOverlays(map.overlays)
            lineStyles.removeAll(keepingCapacity: true)
            for route in shown.reversed() {
                let selected = route.id == parent.selectedRideID
                let segments = width > 25_000 && !selected ? route.overview : route.segments
                for segment in segments where segment.count >= 2 {
                    let coordinates = segment.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
                    let alpha: CGFloat = selected || parent.selectedRideID == nil ? 0.9 : 0.35
                    lineStyles[ObjectIdentifier(line)] = (color(route.id).withAlphaComponent(alpha), selected ? 6 : 2.5)
                    map.addOverlay(line, level: .aboveRoads)
                }
            }
            DispatchQueue.main.async { [weak self] in self?.parent.onCrowded(crowded) }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            if !settingViewport, lastFitRequest != nil { userMoved = true }
        }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            settingViewport = false
            render(mapView)
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            let style = lineStyles[ObjectIdentifier(line)] ?? (.systemOrange, 2.5)
            renderer.strokeColor = style.0
            renderer.lineWidth = style.1
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is LibraryGroupAnnotation || annotation is MKClusterAnnotation else { return nil }
            let reuse = annotation is MKClusterAnnotation ? "library-cluster" : "library-group"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) as? MKMarkerAnnotationView ??
                MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: reuse)
            view.annotation = annotation
            configure(view, annotation: annotation)
            return view
        }
        private func configure(_ view: MKMarkerAnnotationView, annotation: MKAnnotation) {
            let ids = rideIDs(annotation)
            view.canShowCallout = false
            view.clusteringIdentifier = annotation is LibraryGroupAnnotation ? "library-routes" : nil
            view.glyphText = String(ids.count)
            view.markerTintColor = ids.contains(parent.selectedRideID ?? "") ? .systemYellow : .systemOrange
            view.displayPriority = .defaultHigh
            view.accessibilityLabel = "\(ids.count) Fahrten mit GPS. Zum Auswählen öffnen."
        }
        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }
            let ids = rideIDs(annotation)
            if annotation is MKClusterAnnotation {
                let rect = ids.compactMap { bounds[$0] }.reduce(MKMapRect.null) { $0.union($1) }
                if !rect.isNull {
                    settingViewport = true
                    mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 70, left: 40, bottom: 70, right: 40), animated: true)
                }
            }
            mapView.deselectAnnotation(annotation, animated: false)
            parent.onSelect(ids)
        }
        private func rideIDs(_ annotation: MKAnnotation) -> [String] {
            if let group = annotation as? LibraryGroupAnnotation { return group.rideIDs }
            if let cluster = annotation as? MKClusterAnnotation { return Array(Set(cluster.memberAnnotations.flatMap { rideIDs($0) })) }
            return []
        }
        private func color(_ id: String) -> UIColor {
            UIColor(hue: CGFloat(LibraryWorldMapGeometry.hue(for: id)), saturation: 0.78, brightness: 0.95, alpha: 1)
        }
    }
}

private final class LibraryGroupAnnotation: NSObject, MKAnnotation {
    let groupID: String
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var rideIDs: [String]
    var title: String? { "\(rideIDs.count) Fahrten" }
    init(groupID: String, coordinate: CLLocationCoordinate2D, rideIDs: [String]) {
        self.groupID = groupID
        self.coordinate = coordinate
        self.rideIDs = rideIDs
        super.init()
    }
}
