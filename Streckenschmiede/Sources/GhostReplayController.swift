import Foundation
import Combine
import CoreLocation

@MainActor
final class GhostReplayController: ObservableObject {
    enum DisplayMode: String, CaseIterable {
        case both = "Original und Bestzeit"
        case original = "Original"
        case best = "Bestzeit"
        func includes(_ role: GhostReferenceSet.Role) -> Bool {
            self == .both || role == .combined || (self == .original ? role == .original : role == .best)
        }
    }
    @Published private(set) var references: GhostReferenceSet?
    @Published private(set) var frame: GhostLiveFrame?
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?
    @Published private(set) var enabled = true
    @Published private(set) var displayMode = DisplayMode.both
    private(set) var snapshot: SelectedRideReplaySnapshot?
    private var generation = UUID()
    private var worker: Task<GhostReferenceSet, Error>?
    private var loadTimeout: Task<Void, Never>?
    private var session: GhostLiveComparisonSession?
    private var clock = GhostReplayClock()
    private var indoorStarted = false
    private var outdoorRideID: UUID?
    private var loadedKey: String?
    private var preferenceKey: String?
    private var captureActiveOrigin: Double?
    private var captureFinishActive: Double?
    private var captureInvalidated = false
    private var coverageMessage: String?

    var trainingRoute: GhostTrainingRoute? {
        guard coverageMessage == nil, let snapshot, let references else { return nil }
        return .init(recordID: snapshot.source.recordID, revision: snapshot.revisionSHA256,
                     length: references.route.length)
    }

    var trainingObservation: GhostTrainingObservation? {
        guard let route = trainingRoute, let frame, let meters = frame.progressMeters,
              let origin = captureActiveOrigin else { return nil }
        let finished = frame.state == .finished
        return .init(route: route, activeSeconds: (captureFinishActive ?? clock.active) - origin,
                     meters: meters, valid: !captureInvalidated && clock.valid, finished: finished)
    }

    var markers: [GhostMapMarker] {
        guard enabled else { return [] }
        return visibleComparisons.map {
            .init(id: $0.id, role: $0.role, coordinate: $0.coordinate, heading: $0.heading)
        }
    }

    var visibleComparisons: [GhostLiveFrame.Comparison] {
        guard enabled else { return [] }
        return (frame?.comparisons ?? []).filter { displayMode.includes($0.role) }
    }

    func setDisplayMode(_ value: DisplayMode) {
        displayMode = value
        if let preferenceKey { UserDefaults.standard.set(value.rawValue, forKey: preferenceKey + ".references") }
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        if let preferenceKey { UserDefaults.standard.set(value, forKey: preferenceKey) }
    }

    func load(snapshot: SelectedRideReplaySnapshot, originalTraining: LibraryTrainingSession? = nil) async {
        // The full immutable training digest is calculated by the worker.
        // Encoding a potentially long measured series must not block the UI.
        let trainingKey = originalTraining.map { $0.id.uuidString + ":" + String($0.endedAt.timeIntervalSince1970) } ?? ""
        let key = snapshot.source.recordID + ":" + snapshot.revisionSHA256 + ":" + trainingKey
        guard loadedKey != key else { return }
        worker?.cancel()
        loadTimeout?.cancel()
        let ticket = UUID()
        generation = ticket
        self.snapshot = snapshot
        references = nil
        session = nil
        frame = nil
        loadedKey = nil
        indoorStarted = false
        outdoorRideID = nil
        clock = GhostReplayClock()
        captureActiveOrigin = nil
        captureFinishActive = nil
        captureInvalidated = false
        coverageMessage = nil
        isLoading = true
        message = nil
        preferenceKey = "ghostEnabled." + snapshot.source.recordID
        enabled = UserDefaults.standard.object(forKey: preferenceKey!) == nil
            ? true : UserDefaults.standard.bool(forKey: preferenceKey!)
        displayMode = DisplayMode(rawValue: UserDefaults.standard.string(forKey: preferenceKey! + ".references") ?? "") ?? .both
        let task = Task.detached(priority: .utility) { try GhostReplayLoader.load(snapshot: snapshot, originalTraining: originalTraining) }
        worker = task
        loadTimeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 25_000_000_000) } catch { return }
            guard let self, self.generation == ticket, self.isLoading else { return }
            self.generation = UUID()
            self.worker?.cancel()
            self.worker = nil
            self.loadTimeout = nil
            self.isLoading = false
            self.message = "Ghost-Prüfung dauert zu lange. Die Nachfahrt bleibt verfügbar; beim nächsten Öffnen wird erneut geprüft."
        }
        do {
            let result = try await withTaskCancellationHandler(operation: {
                try await task.value
            }, onCancel: { task.cancel() })
            guard !Task.isCancelled, generation == ticket else { return }
            references = result
            session = GhostLiveComparisonSession(references: result)
            loadedKey = key
            loadTimeout?.cancel(); loadTimeout = nil
            isLoading = false
            worker = nil
            if result.entries.isEmpty { message = "Keine gültige Ghost-Zeitreihe. Du kannst die Strecke trotzdem nachfahren." }
        } catch {
            guard !Task.isCancelled, generation == ticket else { return }
            loadTimeout?.cancel(); loadTimeout = nil
            isLoading = false
            worker = nil
            message = "Ghost nicht verfügbar: " + error.localizedDescription
        }
    }

    func cancelLoading() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        loadTimeout?.cancel(); loadTimeout = nil
        isLoading = false
    }

    func clear() {
        cancelLoading()
        snapshot = nil
        references = nil
        session = nil
        frame = nil
        message = nil
        loadedKey = nil
        indoorStarted = false
        outdoorRideID = nil
        captureActiveOrigin = nil
        captureFinishActive = nil
        captureInvalidated = false
        coverageMessage = nil
        clock = GhostReplayClock()
    }

    func validateVideoCoverage(start: CLLocationCoordinate2D?, end: CLLocationCoordinate2D?, distance: Double) {
        guard let references else { return }
        let route = references.route
        let complete = route.coversPlayback(
            start: start.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
            end: end.map { .init(latitude: $0.latitude, longitude: $0.longitude) }, distance: distance)
        if !complete {
            coverageMessage = "Das Video zeigt nur einen Abschnitt. Für diesen Ausschnitt gibt es keinen vollständigen Streckenvergleich."
            captureInvalidated = true
            frame = .init(state: .unavailable(coverageMessage!), basis: references.basis,
                          comparisons: [], progressMeters: nil, comparisonSeconds: nil)
        }
    }

    func startIndoor(restart: Bool = true, at uptime: Double = ProcessInfo.processInfo.systemUptime) {
        if indoorStarted, !restart {
            clock.update(at: uptime, running: true)
            return
        }
        clock.start(at: uptime)
        indoorStarted = true
        outdoorRideID = nil
        captureActiveOrigin = nil
        captureFinishActive = nil
        captureInvalidated = false
        session = references.map { GhostLiveComparisonSession(references: $0) }
        frame = nil
        if let reason = coverageMessage, let references {
            captureInvalidated = true
            frame = .init(state: .unavailable(reason), basis: references.basis,
                          comparisons: [], progressMeters: nil, comparisonSeconds: nil)
        }
    }

    func updateIndoor(coordinate: CLLocationCoordinate2D?, heading: Double?, running: Bool, finished: Bool = false,
                      uptime: Double = ProcessInfo.processInfo.systemUptime, now: Date = Date()) {
        guard indoorStarted, coverageMessage == nil else { return }
        clock.update(at: uptime, running: running)
        guard clock.valid else {
            frame = references.map { .init(state: .unavailable("Vergleichsuhr unterbrochen. Ghost neu starten."),
                basis: $0.basis, comparisons: [], progressMeters: nil, comparisonSeconds: nil) }
            return
        }
        update(.init(coordinate: coordinate.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
            horizontalAccuracy: coordinate == nil ? nil : 0,
            fixTimestamp: coordinate == nil ? nil : now.timeIntervalSince1970,
            now: now.timeIntervalSince1970, totalSeconds: clock.total,
            activeSeconds: clock.active, paused: !running, course: heading, finishRequested: finished))
        if let frame {
            if frame.progressMeters == 0, frame.comparisonSeconds == 0, captureActiveOrigin == nil {
                captureActiveOrigin = clock.active
            }
            if case .unavailable = frame.state { captureInvalidated = true }
            if frame.state == .finished, captureFinishActive == nil { captureFinishActive = clock.active }
        }
    }

    func suspendIndoor(reason: String, uptime: Double = ProcessInfo.processInfo.systemUptime) {
        guard indoorStarted, let references else { return }
        clock.update(at: uptime, running: false)
        captureInvalidated = true
        frame = .init(state: .unavailable(reason), basis: references.basis,
                      comparisons: [], progressMeters: nil, comparisonSeconds: nil)
    }

    func updateOutdoor(rideID: UUID, coordinate: CLLocationCoordinate2D?, accuracy: Double?,
                       timestamp: Date?, totalSeconds: Double, activeSeconds: Double,
                       active: Bool, paused: Bool, course: Double?, now: Date = Date()) {
        if outdoorRideID != rideID {
            outdoorRideID = rideID
            session = references.map { GhostLiveComparisonSession(references: $0) }
            frame = nil
        }
        guard active else { return }
        update(.init(coordinate: coordinate.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
            horizontalAccuracy: accuracy, fixTimestamp: timestamp?.timeIntervalSince1970,
            now: now.timeIntervalSince1970, totalSeconds: totalSeconds,
            activeSeconds: activeSeconds, paused: paused, course: course))
    }

    private func update(_ observation: GhostLiveObservation) {
        guard var current = session else { return }
        let next = current.update(observation)
        session = current
        frame = next
    }
}
