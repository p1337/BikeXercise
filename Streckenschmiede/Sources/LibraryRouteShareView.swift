import SwiftUI
import MapKit

struct LibraryRouteShareRequest: Identifiable, Sendable {
    let source: SelectedRideReplaySource
    let localURL: URL?
    var id: String { source.recordID }
}

struct LibraryRouteShareView: View {
    let request: LibraryRouteShareRequest
    @Environment(\.dismiss) private var dismiss
    @State private var document: GPXDocument?
    @State private var includeTitle = false
    @State private var publicTitle = ""
    @State private var trimStart = 0.0
    @State private var trimEnd = 0.0
    @State private var prepared: Preview?
    @State private var loading = true
    @State private var preparing = false
    @State private var message: String?
    @State private var generation = UUID()

    private struct Preview {
        let id = UUID()
        let export: LibraryRouteShareExport.Prepared
        let url: URL
        let options: LibraryRouteShareOptions
    }

    private var options: LibraryRouteShareOptions {
        LibraryRouteShareOptions(publicTitle: includeTitle ? publicTitle : nil,
            trimStartMeters: trimStart, trimEndMeters: trimEnd)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Die neue Datei enthält Streckenpunkte, vorhandene Höhen und getrennte Abschnitte. Fahrtzeiten, Sensorwerte, private Wegpunkte und Videos werden nicht übernommen.")
                        .font(.subheadline)
                    if loading { ProgressView("Ausgewählte Strecke laden …") }
                }
                if document != nil {
                    Section("Ausschnitt wählen") {
                        Stepper("Start entfernen: \(Int(trimStart)) m", value: $trimStart, in: 0...5000, step: 100)
                        Stepper("Ende entfernen: \(Int(trimEnd)) m", value: $trimEnd, in: 0...5000, step: 100)
                        Text("Die Kürzung endet am nächsten vorhandenen GPS-Punkt. Die Vorschau zeigt den verbleibenden Ausschnitt.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Öffentlicher Titel") {
                        Toggle("Eigenen Titel hinzufügen", isOn: $includeTitle)
                        if includeTitle {
                            TextField("Öffentlicher Streckentitel", text: $publicTitle)
                                .textInputAutocapitalization(.sentences).autocorrectionDisabled()
                        }
                    }
                    Section("Vorschau der Streckenkopie") {
                        if preparing { ProgressView("Streckenkopie vorbereiten …") }
                        if let prepared, prepared.options == options {
                            LibraryRouteSharePreview(segments: prepared.export.segments, revision: prepared.id)
                                .frame(height: 270).listRowInsets(EdgeInsets())
                            Text(String(format: "%.2f km · %d getrennte Abschnitte",
                                prepared.export.distanceMeters / 1000, prepared.export.segments.count))
                                .font(.caption)
                            ShareLink(item: prepared.url) {
                                Label("Streckenkopie teilen", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }.disabled(preparing)
                            Text(LibraryRouteShareExport.fileName).font(.caption).foregroundStyle(.secondary)
                        }
                        if let message { Text(message).font(.caption).foregroundStyle(.orange) }
                    }
                    Section {
                        Text("Auch ein gekürzter Ausschnitt kann Rückschlüsse auf Orte erlauben. Erst die Aktion im Teilen-Menü gibt die Datei weiter.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if let message {
                    Section { Text(message).foregroundStyle(.orange) }
                }
            }
            .navigationTitle("Nur Strecke teilen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .task(id: request.id) { await load() }
            .task(id: options) { if let document { await prepare(document, options: options) } }
        }
    }

    @MainActor private func load() async {
        loading = true
        message = nil
        document = nil
        prepared = nil
        let selected = request
        do {
            let worker = Task.detached(priority: .utility) {
                try LibraryRouteSourceLoader.snapshot(source: selected.source, localURL: selected.localURL)
            }
            let snapshot = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            document = snapshot.document
            loading = false
            await prepare(snapshot.document, options: options)
        } catch {
            guard !Task.isCancelled else { return }
            loading = false
            message = "Die ausgewählte GPS-Datei ist nicht lesbar. Es wurde keine Streckenkopie freigegeben."
        }
    }

    @MainActor private func prepare(_ original: GPXDocument, options selectedOptions: LibraryRouteShareOptions) async {
        let ticket = UUID()
        generation = ticket
        preparing = true
        message = nil
        let oldURL = prepared?.url
        prepared = nil
        defer {
            if generation == ticket { preparing = false }
            if let oldURL { try? FileManager.default.removeItem(at: oldURL.deletingLastPathComponent()) }
        }
        do {
            let worker = Task.detached(priority: .utility) { () throws -> (LibraryRouteShareExport.Prepared, URL) in
                let result = try LibraryRouteShareExport.prepare(original, options: selectedOptions)
                try Task.checkCancellation()
                return (result, try LibraryRouteShareExport.writeTemporaryCopy(result))
            }
            let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, generation == ticket, options == selectedOptions else {
                try? FileManager.default.removeItem(at: result.1.deletingLastPathComponent())
                return
            }
            prepared = Preview(export: result.0, url: result.1, options: selectedOptions)
        } catch {
            guard !Task.isCancelled, generation == ticket else { return }
            message = error.localizedDescription
        }
    }
}

/// Each source segment becomes its own line. The display is simplified from
/// the exact export model, never from the private original or a cached ride URL.
private struct LibraryRouteSharePreview: UIViewRepresentable {
    let segments: [[GPXPoint]]
    let revision: UUID

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        map.delegate = context.coordinator
        map.showsUserLocation = false
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        guard context.coordinator.revision != revision else { return }
        context.coordinator.revision = revision
        map.removeOverlays(map.overlays)
        let nonempty = segments.filter { $0.count >= 2 }
        let budget = max(2, 4096 / max(1, nonempty.count))
        let polylines = nonempty.map { points -> MKPolyline in
            let reduced = LibraryWorldMapGeometry.sample(points.map {
                LibraryRouteCoordinate(latitude: $0.latitude, longitude: $0.longitude)
            }, count: budget)
            let coordinates = reduced.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            return MKPolyline(coordinates: coordinates, count: coordinates.count)
        }
        let overlay = MKMultiPolyline(polylines)
        map.addOverlay(overlay)
        if !overlay.boundingMapRect.isNull {
            map.setVisibleMapRect(overlay.boundingMapRect,
                edgePadding: UIEdgeInsets(top: 28, left: 28, bottom: 28, right: 28), animated: false)
        }
    }
    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        map.delegate = nil
        map.removeOverlays(map.overlays)
    }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var revision: UUID?
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let lines = overlay as? MKMultiPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKMultiPolylineRenderer(multiPolyline: lines)
            renderer.strokeColor = .systemOrange
            renderer.lineWidth = 3
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
    }
}
