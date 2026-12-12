import SwiftUI
import MapKit

/// A comparison surface for one selected historical ride. Recording belongs
/// to the injected application tracker; this view never creates a second one.
struct GhostOutdoorReplayView: View {
    @ObservedObject var ride: RideTracker
    @ObservedObject var sensors: SensorHub
    let source: SelectedRideReplaySource
    @StateObject private var ghost = GhostReplayController()
    @State private var route: [CLLocationCoordinate2D] = []
    @State private var routeRevision = 0
    @State private var loadError: String?
    @State private var generation = UUID()
    @State private var resolving = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveRideMap(coordinates: ride.trackCoordinates, trackID: ride.rideID,
                plannedRoute: route, plannedRouteRevision: routeRevision,
                savedMarkers: [], allowsRouteEditing: false,
                currentCoordinate: ride.currentCoordinate, speedKmh: ride.speedKmh,
                distanceToNextManeuverMeters: nil, courseDegrees: ride.courseDegrees,
                bottomOverlayHeight: 100, cameraPresentation: .compact,
                compactControls: true, cameraOverlayFrame: nil, cockpitFrame: nil,
                activeBikeName: nil, openBikeProfiles: {}, onLongPress: { _ in },
                onRouteLineMove: { _, _ in }, onRouteMarkerMove: { _, _ in },
                ghostMarkers: ghost.markers)
            VStack(alignment: .leading, spacing: 10) {
                GhostComparisonPanel(controller: ghost, compact: true)
                if resolving { ProgressView("Ausgewählte Fahrt wird geladen …").padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10)) }
                if let loadError { Text(loadError).font(.caption).padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10)) }
                Spacer()
            }.padding(12)
        }
        .safeAreaInset(edge: .bottom) { recordingControls }
        .navigationTitle("Outdoor nachfahren")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: source.recordID) { await load() }
        .onChange(of: ride.currentLocationTimestamp) { _, _ in update() }
        .onChange(of: ride.elapsedSeconds) { _, _ in update() }
        .onChange(of: ride.sessionPhase) { _, _ in update() }
        .onChange(of: ride.rideID) { _, _ in update() }
        .onDisappear { generation = UUID(); ghost.cancelLoading() }
    }

    private var recordingControls: some View {
        VStack(spacing: 6) {
            HStack {
                Text(String(format: "%.1f km/h", ride.speedKmh)).font(.headline.monospacedDigit())
                Spacer()
                Text(String(format: "%.2f km", ride.distance / 1000)).font(.headline.monospacedDigit())
            }
            HStack(spacing: 12) {
                if !ride.recoveryAvailable, !ride.hasArchiveAwaitingSave,
                   !ride.active || !ride.isDeclaredOutdoorCycling {
                    Button { ride.startOutdoorCyclingRide() } label: { Label("Outdoor-Nachfahrt starten", systemImage: "record.circle") }
                } else if ride.isRecording {
                    Button { ride.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                } else if ride.isPaused {
                    Button { ride.resume() } label: { Label("Fortsetzen", systemImage: "play.fill") }
                } else if ride.recoveryAvailable {
                    Button { ride.resumeRecoveredRide() } label: { Label("Fahrt fortsetzen", systemImage: "arrow.clockwise") }
                }
                if ride.active {
                    Spacer()
                    Button { ride.stop() } label: { Label("Beenden", systemImage: "stop.fill") }
                }
            }.buttonStyle(.bordered)
            Text(ride.status).font(.caption2).foregroundStyle(.secondary)
        }.padding(12).background(.ultraThinMaterial)
    }

    @MainActor private func load() async {
        let ticket = UUID()
        generation = ticket
        loadError = nil
        resolving = true
        let selected = source
        let worker = Task.detached(priority: .utility) { try GhostReplayLoader.snapshot(source: selected) }
        let deadline = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 25_000_000_000) } catch { return }
            guard generation == ticket, resolving else { return }
            worker.cancel()
            generation = UUID()
            resolving = false
            loadError = "Die ausgewählte Datei konnte nicht rechtzeitig geladen werden. Die Aufzeichnung bleibt verfügbar."
        }
        defer { deadline.cancel() }
        do {
            let snapshot = try await withTaskCancellationHandler(operation: {
                try await worker.value
            }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, generation == ticket, snapshot.source == selected else { return }
            resolving = false
            deadline.cancel()
            route = snapshot.document.primaryRoutePoints.map { .init(latitude: $0.latitude, longitude: $0.longitude) }
            routeRevision &+= 1
            await ghost.load(snapshot: snapshot)
            guard !Task.isCancelled, generation == ticket else { return }
            update()
        } catch {
            guard !Task.isCancelled, generation == ticket else { return }
            resolving = false
            loadError = "Ausgewählte Strecke nicht verfügbar: " + error.localizedDescription
        }
    }

    private func update() {
        ghost.updateOutdoor(rideID: ride.rideID, coordinate: ride.currentCoordinate,
            accuracy: ride.currentHorizontalAccuracy, timestamp: ride.currentLocationTimestamp,
            totalSeconds: Double(ride.elapsedSeconds), activeSeconds: Double(ride.ridingSeconds),
            active: ride.active, paused: ride.isPaused,
            course: ride.speedKmh > 3 ? ride.courseDegrees : nil)
    }
}
