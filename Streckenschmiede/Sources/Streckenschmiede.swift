import SwiftUI
import CoreLocation
import CoreBluetooth
import Foundation
import MapKit
import UniformTypeIdentifiers
import UIKit

@main
@MainActor
struct StreckenschmiedeApp: App {
    @State private var showsLaunchMark = true
    @Environment(\.scenePhase) private var healthScenePhase

    init() {
        // Empty Store configuration is a no-op. A configured build listens for
        // verified Store updates before its first training entry is rendered.
        ProAccessStore.shared.useStoreProvider(StoreKitProAccessStore.shared)
        WatchHeartRateMonitor.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            MainView()
                .buttonStyle(RideGlassButtonStyle())
                .toggleStyle(RideGlassToggleStyle())
                .overlay {
                    if showsLaunchMark {
                        ZStack {
                            Color.white.ignoresSafeArea()
                            Image("LaunchMark")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 180, height: 180)
                                .accessibilityLabel("BikeXercise")
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityAddTraits(.isImage)
                        .allowsHitTesting(false)
                    }
                }
                .task {
                    ProAccessStore.shared.refresh()
                    guard showsLaunchMark else { return }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    showsLaunchMark = false
                }
                #if HEALTHKIT_ENABLED
                .task { await HealthRouteLibrary.shared.refresh() }
                .onChange(of: healthScenePhase) { _, phase in
                    if phase == .active { Task { await HealthRouteLibrary.shared.refresh() } }
                }
                #endif
        }
    }
}
final class RideTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var sessionPhase: RideSessionPhase = .idle
    @Published var distance = 0.0
    @Published var points = 0
    @Published var trackCoordinates: [CLLocationCoordinate2D] = []
    @Published var currentCoordinate: CLLocationCoordinate2D?
    @Published var currentLocationTimestamp: Date?
    @Published var currentHorizontalAccuracy: Double?
    @Published var courseDegrees: Double?
    @Published var speedKmh = 0.0
    @Published var averageSpeedKmh = 0.0
    @Published var maximumSpeedKmh = 0.0
    @Published var elevation = 0.0
    @Published var gradePercent: Double?
    @Published var ascent = 0.0
    @Published var descent = 0.0
    @Published var elapsedSeconds = 0
    @Published var ridingSeconds = 0
    @Published var pausedSeconds = 0
    @Published var exportURL: URL?
    @Published private(set) var rideHistory: [RideArchiveEntry] = []
    @Published var status = "Bereit"
    @Published private(set) var rideID = UUID()
    @Published private(set) var startedAt: Date?
    @Published private(set) var isManuallyStopped = false
    private let location = CLLocationManager()
    private let sessionEngine: RideSessionEngine
    private var archiveRetryPolicy = ArchiveForegroundRetryPolicy()
    private var archiveRetryTimer: Timer?
    private var scheduledArchiveRetryTicket: ArchiveForegroundRetryPolicy.Ticket?
    @Published private(set) var hasUnsavedSession = false
    var hasArchiveAwaitingSave: Bool { sessionEngine.snapshot?.phase == .finished }
    private let autoPause = GPSEvidenceAutoPause()
    private let healthActivityMonitor = HealthRideActivityMonitor()
    private var gradeEstimator = RideGradeEstimator()
    private enum PendingAction { case newRide, explicitNewRide, recoveredRide }
    private var pendingActionAfterAuthorization: PendingAction?
    private var elapsedTimer: Timer?
    private var applicationIsActive = false
    private var sensorSnapshotProvider: ((Date) -> RideSensorSnapshot)?
    private static let manualStopDateKey = "rideManualStopDate"
    private static let manualStopRideIDKey = "rideManualStopRideID"

    var active: Bool { sessionPhase == .recording || sessionPhase == .paused }
    var isRecording: Bool { sessionPhase == .recording }
    var isPaused: Bool { sessionPhase == .paused }
    var isAutoPaused: Bool { isPaused && autoPause.isAutomaticallyPaused }
    var isDeclaredOutdoorCycling: Bool { sessionEngine.snapshot?.healthActivityOrigin != nil }
    var healthExportOwnership: RideSessionOwnershipEvidence { sessionEngine.ownershipEvidence() }
    var autoPauseDiagnostic: AutoPauseDiagnostic { autoPause.diagnostic }
    var autoPauseDiagnosticReason: String {
        switch autoPauseDiagnostic.reason {
        case .reset: return "Noch kein Stillstandsnachweis"
        case .disabled: return "Funktion deaktiviert"
        case .invalidFix: return "GPS-Messung nicht ausreichend"
        case .staleFix: return "GPS-Messung zu alt"
        case .duplicateOrOutOfOrder: return "Doppelte oder verspätete GPS-Messung"
        case .gpsGap: return "GPS-Unterbrechung"
        case .uncertainSpeed: return "Geschwindigkeit nicht eindeutig unter der Pausengrenze"
        case .positionMoved: return "Positionsänderung außerhalb der Messunsicherheit"
        case .stationary: return "Stillstandsnachweis wird geprüft"
        case .moving: return "Bewegung nachgewiesen"
        case .paused: return "Automatisch pausiert"
        case .resumed: return "Automatisch fortgesetzt"
        }
    }
    var recoveryAvailable: Bool { sessionPhase == .recoveryRequired }
    var hasRideData: Bool {
        points > 0
            || distance > 0
            || rideHistory.contains(where: { $0.rideID == rideID })
    }

    var recordingMode: OutdoorRecordingMode {
        OutdoorRecordingMode(rawValue: UserDefaults.standard.string(forKey: "outdoorRecordingMode") ?? "") ?? .automatic
    }

    private func recordingContext(now: Date) -> OutdoorRecordingContext {
        let phase: OutdoorRecordingPhase
        if sessionEngine.hasPendingArchive { phase = .pendingArchive }
        else if recoveryAvailable { phase = .recovery }
        else if isRecording { phase = .active }
        else if isPaused { phase = .paused }
        else { phase = .idle }
        let allowed = location.authorizationStatus == .authorizedWhenInUse || location.authorizationStatus == .authorizedAlways
        return OutdoorRecordingContext(
            mode: recordingMode, phase: phase,
            authorized: allowed && CLLocationManager.locationServicesEnabled(),
            startedAt: startedAt,
            manuallyStoppedAt: UserDefaults.standard.object(forKey: Self.manualStopDateKey) as? Date,
            now: now
        )
    }

    func recordingModeDidChange() {
        objectWillChange.send()
        // Keep the existing session; do not start or finish on a settings tap.
        updateLocationMode()
    }

    private var autoPauseConfiguration: AutoPauseConfiguration {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: "rideAutoPauseEnabled") == nil
            ? true
            : defaults.bool(forKey: "rideAutoPauseEnabled")
        let speed = defaults.object(forKey: "rideAutoPauseSpeedKmh") == nil
            ? 2.5
            : defaults.double(forKey: "rideAutoPauseSpeedKmh")
        let delay = defaults.object(forKey: "rideAutoPauseDelaySeconds") == nil
            ? 10
            : defaults.double(forKey: "rideAutoPauseDelaySeconds")
        return AutoPauseConfiguration(
            enabled: enabled,
            pauseBelowKmh: min(max(speed, 1), 8),
            pauseDelaySeconds: min(max(delay, 3), 30)
        )
    }

    var isAutoPauseEnabledForRide: Bool {
        autoPauseConfiguration.enabled && !autoPause.temporarilyDisabled
    }

    func changeAutoPause(enabled: Bool, temporarily: Bool = false) {
        if !temporarily {
            UserDefaults.standard.set(enabled, forKey: "rideAutoPauseEnabled")
        }
        let action = autoPause.setTemporarilyDisabled(!enabled && temporarily, at: Date(),
                                                       configuration: autoPauseConfiguration)
        if action == .resume && isPaused { resume() }
        updateAutoPauseSampling()
        objectWillChange.send()
    }

    func autoPausePreferencesDidChange() {
        let action = autoPause.configurationChanged(at: Date(), configuration: autoPauseConfiguration)
        if action == .resume && isPaused { resume() }
        updateAutoPauseSampling()
        objectWillChange.send()
    }

    var elapsedMilliseconds: Int64 {
        Int64(elapsedSeconds) * 1_000
    }

    func useSensorSnapshotProvider(_ provider: @escaping (Date) -> RideSensorSnapshot) {
        sensorSnapshotProvider = provider
    }

    override init() {
        sessionEngine = RideSessionEngine()
        super.init()
        location.delegate = self
        location.activityType = .fitness
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = 5
        syncFromSession(now: Date())
        rideHistory = (try? RideArchiveStore.load()) ?? []
        restoreManualStop(now: Date())
        if sessionEngine.hasPendingArchive {
            status = "Abgeschlossene Fahrt wartet auf Speicherung"
        } else if recoveryAvailable {
            status = "Unterbrochene Fahrt gefunden"
            startElapsedTimer()
        }
    }

    func activateDailyTracking() {
        if sessionEngine.hasPendingArchive, !finishSession(now: Date(), automatic: true) {
            updateLocationMode()
            return
        }
        guard CLLocationManager.locationServicesEnabled() else {
            status = "Ortungsdienste am iPhone einschalten"
            return
        }
        if location.authorizationStatus == .notDetermined {
            if pendingActionAfterAuthorization == nil { pendingActionAfterAuthorization = .newRide }
            status = "Standortfreigabe wird angefordert"
            location.requestWhenInUseAuthorization()
            return
        }
        guard location.authorizationStatus == .authorizedWhenInUse
                || location.authorizationStatus == .authorizedAlways else {
            status = "Standortzugriff in Einstellungen erlauben"
            return
        }
        ensureAutomaticDailyRide(now: Date())
        updateLocationMode()
    }

    func setApplicationActive(_ isActive: Bool) {
        applicationIsActive = isActive
        refreshArchiveRetryTimer()
        if isActive {
            activateDailyTracking()
        } else {
            updateLocationMode()
        }
    }

    func start() {
        let now = Date()
        if sessionEngine.hasPendingArchive, !finishSession(now: now) { return }
        guard CLLocationManager.locationServicesEnabled() else {
            status = "Ortungsdienste am iPhone einschalten"
            return
        }
        switch OutdoorRecordingPolicy.decide(.explicitStart, recordingContext(now: now)) {
        case .requireRecoveryDecision:
            status = "Vorherige Fahrt fortsetzen oder speichern"
        case .requireAuthorization:
            if location.authorizationStatus == .notDetermined {
                pendingActionAfterAuthorization = .explicitNewRide
                status = "Standortfreigabe wird angefordert"
                location.requestWhenInUseAuthorization()
            } else {
                status = "Standortzugriff in Einstellungen erlauben"
            }
        case .start:
            setManualStop(false, now: now)
            beginRecording(now: now, explicitlyCycling: true)
        default:
            break
        }
    }

    /// An existing automatic day remains its own unknown-activity archive.
    /// Positive cycling provenance begins only on this new explicit start.
    func startOutdoorCyclingRide() {
        if active, !isDeclaredOutdoorCycling {
            guard finishSession(now: Date()) else { return }
        }
        start()
    }

    private func beginRecording(now: Date = Date(), explicitlyCycling: Bool = false) {
        defer { refreshPersistenceWarning() }
        guard !sessionEngine.hasPendingArchive else {
            status = "Vorherige Fahrt muss zuerst gesichert werden"
            return
        }
        #if targetEnvironment(simulator)
        let physicalDevice = false
        #else
        let physicalDevice = true
        #endif
        guard let started = sessionEngine.start(now: now, outdoorCycling: explicitlyCycling,
                                                physicalDevice: physicalDevice), started.phase == .recording else {
            status = "Fahrt konnte nicht gestartet werden: " + (sessionEngine.lastPersistenceError ?? "Sitzungsidentität unklar")
            return
        }
        autoPause.reset()
        trackCoordinates = []
        distance = 0
        points = 0
        speedKmh = 0
        averageSpeedKmh = 0
        maximumSpeedKmh = 0
        elevation = 0
        gradePercent = nil
        gradeEstimator.reset()
        ascent = 0
        descent = 0
        elapsedSeconds = 0
        ridingSeconds = 0
        pausedSeconds = 0
        exportURL = nil
        syncFromSession(now: now)
        startElapsedTimer()
        startLocationUpdates()
        if explicitlyCycling {
            healthActivityMonitor.start(rideID: started.rideID, since: started.startedAt) { [weak self] id in
                guard let self, self.sessionEngine.snapshot?.rideID == id else { return }
                self.sessionEngine.excludeHealthActivity(.automotive)
            }
        } else { healthActivityMonitor.stop() }
        status = sessionEngine.lastPersistenceError == nil
            ? (explicitlyCycling ? "Outdoor-Radfahrt läuft" : "Tagesaufzeichnung aktiv")
            : "Aufzeichnung aktiv · Sicherung fehlgeschlagen"
    }

    func pause() {
        guard isRecording else { return }
        autoPause.manualPause()
        sessionEngine.pause(now: Date())
        syncFromSession(now: Date())
        updateLocationMode()
        status = "Fahrt pausiert"
    }

    func resume() {
        guard isPaused else { return }
        guard location.authorizationStatus == .authorizedWhenInUse
                || location.authorizationStatus == .authorizedAlways else {
            status = "Standortzugriff in Einstellungen erlauben"
            return
        }
        autoPause.manualResume()
        gradeEstimator.reset()
        sessionEngine.resume(now: Date())
        syncFromSession(now: Date())
        startLocationUpdates()
        status = "Aufzeichnung läuft"
    }

    func resumeRecoveredRide() {
        guard recoveryAvailable else { return }
        guard CLLocationManager.locationServicesEnabled() else {
            status = "Ortungsdienste am iPhone einschalten"
            return
        }
        if location.authorizationStatus == .notDetermined {
            pendingActionAfterAuthorization = .recoveredRide
            status = "Standortfreigabe wird angefordert"
            location.requestWhenInUseAuthorization()
            return
        }
        guard location.authorizationStatus == .authorizedWhenInUse
                || location.authorizationStatus == .authorizedAlways else {
            status = "Standortzugriff in Einstellungen erlauben"
            return
        }
        beginRecoveredRecording()
    }

    private func beginRecoveredRecording(now: Date = Date()) {
        autoPause.reset()
        gradeEstimator.reset()
        sessionEngine.resume(now: now)
        syncFromSession(now: now)
        startElapsedTimer()
        startLocationUpdates()
        status = "Tagesaufzeichnung fortgesetzt"
    }

    func finishRecoveredRide() {
        guard recoveryAvailable else { return }
        finishSession()
    }

    private func startElapsedTimer() {
        elapsedTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Date()
            if self.isRecording && self.isAutoPauseEnabledForRide &&
               self.autoPause.tick(uptime: ProcessInfo.processInfo.systemUptime,
                                   configuration: self.autoPauseConfiguration) == .pause {
                self.applyAutomaticPause(now: now)
            }
            self.syncDurations(now: now)
        }
        elapsedTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func applyAutomaticPause(now: Date) {
        guard isRecording, autoPause.isAutomaticallyPaused else { return }
        sessionEngine.pause(now: now)
        syncFromSession(now: now)
        updateLocationMode()
        status = "Auto-Pause · Bewegung startet wieder"
    }

    private func startLocationUpdates() { updateLocationMode() }

    private func updateAutoPauseSampling() {
        let sampling = AutoPauseSamplingPolicy.sampling(
            autoPauseEnabled: isAutoPauseEnabledForRide,
            recording: isRecording,
            autoPaused: isAutoPaused
        )
        // A nonzero distance filter may suppress stationary fixes entirely.
        location.distanceFilter = sampling == .continuous ? kCLDistanceFilterNone : 5
    }

    private func updateLocationMode() {
        updateAutoPauseSampling()
        let allowed = location.authorizationStatus == .authorizedWhenInUse
            || location.authorizationStatus == .authorizedAlways
        let mode = LocationModePolicy.mode(
            isAuthorized: allowed,
            servicesEnabled: CLLocationManager.locationServicesEnabled(),
            applicationIsActive: applicationIsActive,
            isRecording: isRecording || autoPause.isAutomaticallyPaused
        )
        switch mode {
        case .off:
            location.stopUpdatingLocation()
            location.allowsBackgroundLocationUpdates = false
            location.showsBackgroundLocationIndicator = false
            location.pausesLocationUpdatesAutomatically = true
        case .recordingBackground:
            location.allowsBackgroundLocationUpdates = true
            location.showsBackgroundLocationIndicator = true
            location.pausesLocationUpdatesAutomatically = false
            location.startUpdatingLocation()
        case .foregroundLive:
            location.allowsBackgroundLocationUpdates = false
            location.showsBackgroundLocationIndicator = false
            location.pausesLocationUpdatesAutomatically = false
            location.startUpdatingLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        defer { refreshPersistenceWarning() }
        let allowed = manager.authorizationStatus == .authorizedAlways
            || manager.authorizationStatus == .authorizedWhenInUse
        if let pendingActionAfterAuthorization {
            if manager.authorizationStatus == .notDetermined { return }
            self.pendingActionAfterAuthorization = nil
            if allowed {
                switch pendingActionAfterAuthorization {
                case .newRide: ensureAutomaticDailyRide(now: Date())
                case .explicitNewRide: start()
                case .recoveredRide: resumeRecoveredRide()
                }
                updateLocationMode()
            } else {
                status = "Standortzugriff verweigert"
            }
        } else if allowed {
            ensureAutomaticDailyRide(now: Date())
            updateLocationMode()
        } else if manager.authorizationStatus != .notDetermined {
            sessionEngine.markHealthSpeedCoverageGap()
            sessionEngine.persistHealthSpeedEvidenceIfDue(now: Date())
            manager.stopUpdatingLocation()
        }
    }

    func stop() {
        guard active || recoveryAvailable || sessionEngine.hasPendingArchive else { return }
        setManualStop(true, now: Date())
        finishSession()
        if status == "Tagesfahrt gesichert" {
            status = "Fahrt gestoppt und gesichert"
        }
    }

    func resetCurrentRideAndStartFresh() {
        defer { refreshPersistenceWarning() }
        let snapshot = sessionEngine.snapshot
        let ownership = sessionEngine.ownershipEvidence()
        // The persisted and in-memory owner must agree before the explicit
        // reset can delete anything or clear the session. A stale UI ride ID
        // is not permission to delete another ride.
        guard case .verified(let owners) = ownership,
              owners == Set([snapshot?.rideID].compactMap { $0 }),
              snapshot.map({ $0.rideID == rideID }) ?? true else {
            status = "Route kann nicht sicher zurückgesetzt werden: Sitzungsidentität unklar"
            return
        }
        do {
            let archive = try RideArchiveStore.load()
            if let archivedEntry = archive.first(where: { $0.rideID == rideID }) {
                rideHistory = try HealthExportLocalArchive.delete(archivedEntry, ownership: ownership)
            } else {
                guard let documents = FileManager.default.urls(
                    for: .documentDirectory, in: .userDomainMask
                ).first else {
                    throw RideResetUnindexedFilePolicy.Failure.fileIdentityUnverified
                }
                let expectedGPXData = try snapshot.map { _ in try currentRideGPXData() }
                try RideResetUnindexedFilePolicy.removeIfVerified(
                    rideID: rideID, snapshotRideID: snapshot?.rideID,
                    startedAt: snapshot?.startedAt, ownership: ownership,
                    archive: archive, documents: documents, uiExportURL: exportURL,
                    expectedGPXData: expectedGPXData
                )
            }
        } catch {
            status = "Route konnte nicht sicher zurückgesetzt werden: \(error.localizedDescription)"
            return
        }

        guard sessionEngine.clearPersistedSession() else {
            status = "Route konnte nicht vollständig zurückgesetzt werden: " + (sessionEngine.lastPersistenceError ?? "Sitzungsdatei")
            return
        }
        autoPause.reset()
        healthActivityMonitor.stop()
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        resetDisplayedRideState()
        try? HealthExportLocalArchive.recoverPending(ownership: sessionEngine.ownershipEvidence())
        start()
        if active {
            status = "Route auf 0 gesetzt · neue Fahrt läuft"
        }
    }

    @discardableResult
    private func finishSession(now: Date = Date(), automatic: Bool = false,
                               retryTicket: ArchiveForegroundRetryPolicy.Ticket? = nil) -> Bool {
        defer { refreshPersistenceWarning() }
        let uptime = ProcessInfo.processInfo.systemUptime
        let actualOwner = sessionEngine.snapshot?.rideID
        archiveRetryPolicy.context(owner: actualOwner, pending: hasArchiveAwaitingSave,
                                   foreground: applicationIsActive, now: uptime)
        let trigger: ArchiveForegroundRetryPolicy.Trigger
        if let retryTicket { trigger = .timer(retryTicket) }
        else { trigger = automatic ? .automaticEvent : .explicitUser }
        guard let owner = actualOwner,
              let attempt = archiveRetryPolicy.begin(owner: owner, trigger: trigger, now: uptime) else { return false }
        var retryOutcome: ArchiveForegroundRetryPolicy.Outcome = .unsafeOrUnclassified
        defer {
            archiveRetryPolicy.complete(attempt, outcome: retryOutcome,
                pending: sessionEngine.snapshot?.rideID == owner && hasArchiveAwaitingSave,
                now: ProcessInfo.processInfo.systemUptime)
        }
        autoPause.reset()
        guard let completed = sessionEngine.finish(now: now), completed.phase == .finished else { return false }
        healthActivityMonitor.stop()
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        syncFromSession(now: now)
        updateLocationMode()
        guard !sessionEngine.samples.isEmpty else {
            guard sessionEngine.clearFinalizedSession(matching: completed) else {
                status = "Leere Sitzung konnte nicht entfernt werden: " + (sessionEngine.lastPersistenceError ?? "Sitzungsdatei")
                retryOutcome = archiveRetryFailure(sessionEngine.lastPersistenceUnderlyingError, owner: owner)
                return false
            }
            sessionPhase = .finished
            status = "Keine GPS-Daten"
            retryOutcome = .saved
            return true
        }
        do {
            exportURL = try writeDailyGPX(now: now)
            guard sessionEngine.clearFinalizedSession(matching: completed) else {
                status = "Fahrt archiviert; Sitzungsdatei konnte nicht entfernt werden: " + (sessionEngine.lastPersistenceError ?? "Sitzungsdatei")
                retryOutcome = archiveRetryFailure(sessionEngine.lastPersistenceUnderlyingError, owner: owner)
                return false
            }
            sessionPhase = .finished
            status = "Tagesfahrt gesichert"
            retryOutcome = .saved
            Task { @MainActor in HealthExportController.shared.rideFinalized(completed.rideID) }
            return true
        } catch {
            status = "Fahrt konnte nicht archiviert werden; bleibt zur Wiederholung gespeichert: " + error.localizedDescription
            retryOutcome = archiveRetryFailure(error, owner: owner)
            return false
        }
    }

    func retryPendingArchive() {
        guard hasArchiveAwaitingSave else { return }
        _ = finishSession()
    }

    func prepareDailyExport() {
        if sessionEngine.hasPendingArchive { _ = finishSession(); return }
        guard !sessionEngine.samples.isEmpty else {
            status = "Noch keine Fahrpunkte für den Export"
            return
        }
        do {
            exportURL = try writeDailyGPX(now: Date())
            status = "Tages-GPX bereit"
        } catch {
            status = error.localizedDescription
        }
    }

    func refreshRideHistory(includeCurrentDay: Bool = true) {
        // A history refresh must not bypass the pending-archive retry budget.
        // Ordinary active-ride exports retain their existing behavior.
        if includeCurrentDay, hasArchiveAwaitingSave {
            _ = finishSession(automatic: true)
            return
        }
        do {
            if includeCurrentDay, !sessionEngine.samples.isEmpty {
                exportURL = try writeDailyGPX(now: Date())
            } else {
                rideHistory = try RideArchiveStore.load()
            }
        } catch {
            status = "Historie konnte nicht geladen werden"
        }
    }

    func historyGPXURL(for entry: RideArchiveEntry) -> URL? {
        guard let url = RideArchiveStore.gpxURL(for: entry),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url
    }

    func deleteHistoryEntry(_ entry: RideArchiveEntry) {
        let ownership = sessionEngine.ownershipEvidence()
        guard case .verified = ownership else {
            status = "Fahrt konnte nicht gelöscht werden: Sitzungsidentität unklar"
            return
        }
        guard ownership.allowsAutomaticReconciliation(for: entry.rideID),
              RideHistoryDeletionPolicy.allowsDeletion(rideID: entry.rideID,
                snapshotRideID: sessionEngine.snapshot?.rideID,
                activeRideID: active ? rideID : nil) else {
            status = "Die aktuelle oder noch nicht vollständig archivierte Fahrt kann nicht aus der Historie gelöscht werden"
            return
        }
        do {
            rideHistory = try HealthExportLocalArchive.delete(entry, ownership: ownership)
            if exportURL?.lastPathComponent == entry.gpxFileName {
                exportURL = nil
            }
            status = "Fahrt gelöscht"
        } catch {
            status = "Fahrt konnte nicht gelöscht werden: \(error.localizedDescription)"
        }
    }

    private func archiveRetryFailure(_ error: Error?, owner: UUID) -> ArchiveForegroundRetryPolicy.Outcome {
        guard sessionEngine.snapshot?.rideID == owner, hasArchiveAwaitingSave,
              ArchiveRetryStorageFailurePolicy.allowsAutomaticRetry(error),
              sessionEngine.ownershipEvidence() == .verified([owner]) else { return .unsafeOrUnclassified }
        return .transientStorageFailure
    }

    private func refreshArchiveRetryTimer() {
        let uptime = ProcessInfo.processInfo.systemUptime
        archiveRetryPolicy.context(owner: sessionEngine.snapshot?.rideID,
            pending: hasArchiveAwaitingSave, foreground: applicationIsActive, now: uptime)
        let next = archiveRetryPolicy.ticket
        guard next != scheduledArchiveRetryTicket else { return }
        archiveRetryTimer?.invalidate()
        archiveRetryTimer = nil
        scheduledArchiveRetryTicket = next
        guard let next else { return }
        let timer = Timer(timeInterval: max(0.001, next.due - uptime), repeats: false) { [weak self] _ in
            guard let self, self.scheduledArchiveRetryTicket == next else { return }
            self.archiveRetryTimer = nil
            self.scheduledArchiveRetryTicket = nil
            _ = self.finishSession(automatic: true, retryTicket: next)
        }
        archiveRetryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func refreshPersistenceWarning() {
        let pending = RideArchiveRetryGate.needsWarning(
            archiveAwaitingSave: hasArchiveAwaitingSave,
            persistenceFailed: sessionEngine.lastPersistenceError != nil
        )
        if hasUnsavedSession != pending { hasUnsavedSession = pending }
        refreshArchiveRetryTimer()
    }

    func persistNow() {
        sessionEngine.persistNow(now: Date())
        refreshPersistenceWarning()
        if sessionEngine.lastPersistenceError != nil, active {
            status = "Fahrt läuft · Sicherung fehlgeschlagen"
        }
    }

    private func captureHealthSpeedFix(_ point: CLLocation, receivedAt: Date, includeBoundaryFix: Bool = false) {
        sessionEngine.captureRawHealthSpeed(
            speedMetersPerSecond: point.speed,
            speedAccuracyMetersPerSecond: point.speedAccuracy,
            horizontalAccuracyMeters: point.horizontalAccuracy,
            softwareSimulated: point.sourceInformation?.isSimulatedBySoftware,
            timestamp: point.timestamp, receivedAt: receivedAt,
            includeBoundaryFix: includeBoundaryFix
        )
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations updates: [CLLocation]) {
        let evidenceReceiptTime = Date()
        let evidenceRideID = isRecording ? sessionEngine.snapshot?.rideID : nil
        defer {
            sessionEngine.persistHealthSpeedEvidenceIfDue(now: evidenceReceiptTime)
            refreshPersistenceWarning()
        }
        // Capture every raw fix before live-map selection, AutoPause or GPX
        // filtering. An ambiguous automatic day boundary stays unverified.
        if evidenceRideID != nil, let rideStart = sessionEngine.snapshot?.startedAt {
            for fix in updates {
                if recordingMode == .automatic &&
                    !Calendar.autoupdatingCurrent.isDate(fix.timestamp, inSameDayAs: rideStart) {
                    sessionEngine.markHealthSpeedCoverageGap()
                    continue
                }
                captureHealthSpeedFix(fix, receivedAt: evidenceReceiptTime)
            }
        }
        guard let point = updates.last(where: {
            $0.horizontalAccuracy >= 0
                && $0.horizontalAccuracy < 100
                && abs($0.timestamp.timeIntervalSinceNow) < 30
        }) else {
            if active {
                _ = autoPause.evaluate(fix: nil, now: Date(), configuration: autoPauseConfiguration,
                                       uptime: ProcessInfo.processInfo.systemUptime)
            }
            return
        }
        let displayObservations = updates.map { fix in
            LiveLocationDisplayPolicy.Observation(latitude: fix.coordinate.latitude,
                longitude: fix.coordinate.longitude, horizontalAccuracy: fix.horizontalAccuracy,
                timestamp: fix.timestamp)
        }
        if let displayIndex = LiveLocationDisplayPolicy.newestIndex(in: displayObservations,
            after: currentLocationTimestamp, receivedAt: evidenceReceiptTime) {
            let live = updates[displayIndex]
            currentCoordinate = live.coordinate
            currentLocationTimestamp = live.timestamp
            currentHorizontalAccuracy = live.horizontalAccuracy
            if live.verticalAccuracy >= 0 { elevation = live.altitude }
            speedKmh = live.speed >= 0 ? live.speed * 3.6 : 0
            if live.course >= 0, live.speed >= 0.8 { courseDegrees = live.course }
        }

        // A display-only rejection must not discard recording samples or raw
        // Health evidence; their original batch and validation continue below.
        ensureAutomaticDailyRide(now: point.timestamp)
        guard active else { return }
        let autoPauseAction = autoPause.evaluate(
            fix: AutoPauseFix(latitude: point.coordinate.latitude,
                              longitude: point.coordinate.longitude,
                              horizontalAccuracy: point.horizontalAccuracy,
                              speedMetersPerSecond: point.speed,
                              speedAccuracyMetersPerSecond: point.speedAccuracy,
                              timestamp: point.timestamp),
            now: Date(),
            configuration: autoPauseConfiguration,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        let didAutoResume = autoPauseAction == .resume && isPaused
        switch autoPauseAction {
        case .pause where isRecording:
            applyAutomaticPause(now: Date())
            return
        case .resume where isPaused:
            gradeEstimator.reset()
            sessionEngine.resume(now: Date())
            syncFromSession(now: Date())
            updateLocationMode()
            status = "Aufzeichnung automatisch fortgesetzt"
        default:
            break
        }
        guard isRecording else { return }
        let recordingUpdates = didAutoResume ? [point] : updates
        if evidenceRideID != sessionEngine.snapshot?.rideID || evidenceRideID == nil {
            // New ride or resume: do not double-count the previous recording.
            // Retain the resume boundary fix conservatively; the engine ignores
            // observations earlier than the current ride's start.
            for fix in recordingUpdates {
                captureHealthSpeedFix(fix, receivedAt: evidenceReceiptTime,
                                      includeBoundaryFix: didAutoResume)
            }
        }
        var acceptedPoint = false
        for point in recordingUpdates {
            let sensorSnapshot = sensorSnapshotProvider?(point.timestamp) ?? .empty
            let sample = RideSample(
                latitude: point.coordinate.latitude,
                longitude: point.coordinate.longitude,
                altitude: point.altitude,
                horizontalAccuracy: point.horizontalAccuracy,
                verticalAccuracy: point.verticalAccuracy,
                speedMetersPerSecond: point.speed,
                courseDegrees: point.course,
                timestamp: point.timestamp,
                heartRateBpm: sensorSnapshot.heartRateBpm,
                cadenceRpm: sensorSnapshot.cadenceRpm,
                powerWatts: sensorSnapshot.powerWatts,
                temperatureCelsius: sensorSnapshot.temperatureCelsius,
                speedAccuracyMetersPerSecond: point.speedAccuracy.isFinite ? point.speedAccuracy : nil,
                courseAccuracyDegrees: point.courseAccuracy.isFinite ? point.courseAccuracy : nil,
                isSimulatedBySoftware: point.sourceInformation?.isSimulatedBySoftware,
                heartRateIsDirectBluetooth: sensorSnapshot.heartRateIsDirectBluetooth,
                heartRateMeasuredStart: sensorSnapshot.heartRateMeasuredStart,
                heartRateMeasuredEnd: sensorSnapshot.heartRateMeasuredEnd,
                cadenceMeasuredAt: sensorSnapshot.cadenceMeasuredAt,
                powerMeasuredAt: sensorSnapshot.powerMeasuredAt
            )
            if sessionEngine.append(sample, now: Date()) {
                gradeEstimator.append(sample)
                acceptedPoint = true
            }
        }
        if acceptedPoint { syncFromSession(now: Date()) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        defer { refreshPersistenceWarning() }
        if active {
            _ = autoPause.evaluate(fix: nil, now: Date(), configuration: autoPauseConfiguration,
                                   uptime: ProcessInfo.processInfo.systemUptime)
        }
        sessionEngine.markHealthSpeedCoverageGap()
        sessionEngine.persistHealthSpeedEvidenceIfDue(now: Date())
        let locationError = error as? CLError
        if locationError?.code == .locationUnknown {
            if !active { status = "GPS-Position wird gesucht" }
            return
        }
        if locationError?.code == .denied {
            status = "Standortzugriff in Einstellungen erlauben"
        } else {
            status = active ? "GPS vorübergehend nicht verfügbar" : "GPS-Position nicht verfügbar"
        }
    }

    private func syncFromSession(now: Date) {
        refreshPersistenceWarning()
        guard let snapshot = sessionEngine.snapshot else { return }
        let changedRide = rideID != snapshot.rideID
        if sessionPhase != snapshot.phase { sessionPhase = snapshot.phase }
        if changedRide { rideID = snapshot.rideID }
        if startedAt != snapshot.startedAt { startedAt = snapshot.startedAt }
        if distance != snapshot.distanceMeters { distance = snapshot.distanceMeters }
        if maximumSpeedKmh != snapshot.maximumSpeedKmh { maximumSpeedKmh = snapshot.maximumSpeedKmh }
        let grade = snapshot.phase == .recording ? gradeEstimator.gradePercent : nil
        if gradePercent != grade { gradePercent = grade }
        if ascent != snapshot.ascentMeters { ascent = snapshot.ascentMeters }
        if descent != snapshot.descentMeters { descent = snapshot.descentMeters }

        let count = snapshot.samples.count
        if points != count { points = count }
        // Append only newly recorded coordinates. Timer updates do not
        // allocate or publish a complete copy of the GPS track every second.
        if changedRide || trackCoordinates.count > count {
            trackCoordinates = snapshot.samples.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }
        } else if trackCoordinates.count < count {
            let newCoordinates = snapshot.samples.dropFirst(trackCoordinates.count).map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }
            trackCoordinates.append(contentsOf: newCoordinates)
        }
        // The live GPS feed is authoritative for the map. A recording filter
        // can reject a sample; never rewind a newer live fix to the older
        // accepted recording point. Restore a saved fix only when necessary.
        if let latest = snapshot.samples.last,
           currentCoordinate == nil || latest.timestamp > (currentLocationTimestamp ?? .distantPast) {
            speedKmh = snapshot.latestSpeedKmh
            currentCoordinate = CLLocationCoordinate2D(latitude: latest.latitude, longitude: latest.longitude)
            currentLocationTimestamp = latest.timestamp
            currentHorizontalAccuracy = latest.horizontalAccuracy
            if latest.verticalAccuracy >= 0 { elevation = latest.altitude }
            if latest.courseDegrees >= 0, latest.speedMetersPerSecond >= 1 {
                courseDegrees = latest.courseDegrees
            }
        }
        syncDurations(now: now)
    }

    private func syncDurations(now: Date) {
        let durations = sessionEngine.durations(at: now)
        let total = max(0, Int(durations.totalSeconds))
        let riding = max(0, Int(durations.ridingSeconds))
        let paused = max(0, Int(durations.pausedSeconds))
        if elapsedSeconds != total { elapsedSeconds = total }
        if ridingSeconds != riding { ridingSeconds = riding }
        if pausedSeconds != paused { pausedSeconds = paused }
        let average = riding > 0 ? distance / Double(riding) * 3.6 : 0
        if averageSpeedKmh != average { averageSpeedKmh = average }
    }

    private func ensureAutomaticDailyRide(now: Date) {
        if sessionEngine.hasPendingArchive, !finishSession(now: now, automatic: true) { return }
        let context = recordingContext(now: now)
        switch OutdoorRecordingPolicy.decide(.automaticTick, context) {
        case .archive:
            guard finishSession(now: now, automatic: true) else { return }
            setManualStop(false, now: now)
            beginRecording(now: now)
        case .start:
            setManualStop(false, now: now)
            beginRecording(now: now)
        case .resumeRecovery:
            setManualStop(false, now: now)
            beginRecoveredRecording(now: now)
        default:
            break
        }
    }

    private func currentRideGPXData() throws -> Data {
        try RideSampleGPXMapper.encode(samples: sessionEngine.samples)
    }

    private func writeDailyGPX(now: Date) throws -> URL {
        guard let snapshot = sessionEngine.snapshot else {
            throw NSError(
                domain: "Streckenschmiede.RideArchive",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Keine Tagesfahrt vorhanden"]
            )
        }
        if snapshot.phase == .finished {
            try sessionEngine.requireDurableFinishedSnapshot(now: now)
        }
        try HealthExportLocalArchive.requireArchiveWritable(snapshot)
        let gpxData = try RideSampleGPXMapper.encode(samples: snapshot.samples)
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.calendar = .autoupdatingCurrent
        dateFormatter.timeZone = .autoupdatingCurrent
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let archive = try RideArchiveStore.load()
        let existing = archive.first { $0.rideID == snapshot.rideID }
        let day = existing?.dayIdentifier ?? dateFormatter.string(from: snapshot.startedAt)
        let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let destination = try RideArchiveGPXIdentity.resolve(
            rideID: snapshot.rideID, startedAt: snapshot.startedAt,
            finalizedAt: snapshot.phase == .finished ? snapshot.endedAt : nil,
            archive: archive, documents: documents, gpxData: gpxData
        )
        let url = destination.url
        if destination.needsWrite {
            try gpxData.write(to: url, options: .atomic)
        }
        let durations = sessionEngine.durations(at: now)
        let entry = RideArchiveEntry(
            dayIdentifier: day,
            rideID: snapshot.rideID,
            startedAt: snapshot.startedAt,
            updatedAt: max(now, snapshot.endedAt ?? now),
            distanceMeters: snapshot.distanceMeters,
            totalSeconds: max(0, Int(durations.totalSeconds)),
            ridingSeconds: max(0, Int(durations.ridingSeconds)),
            pausedSeconds: max(0, Int(durations.pausedSeconds)),
            maximumSpeedKmh: snapshot.maximumSpeedKmh,
            ascentMeters: snapshot.ascentMeters,
            descentMeters: snapshot.descentMeters,
            pointCount: snapshot.samples.count,
            gpxFileName: url.lastPathComponent,
            finalizedAt: snapshot.phase == .finished ? snapshot.endedAt : nil,
            healthSpeedEvidence: snapshot.healthSpeedEvidence,
            healthPauseTimeline: snapshot.healthPauseTimeline,
            healthActivityOrigin: snapshot.healthActivityOrigin
        )
        rideHistory = try RideArchiveStore.upsert(entry)
        try HealthExportLocalArchive.preserveBeforeSessionClear(snapshot)
        return url
    }

    private func restoreManualStop(now: Date) {
        let defaults = UserDefaults.standard
        guard let stoppedAt = defaults.object(forKey: Self.manualStopDateKey) as? Date,
              (recordingMode == .manual || stoppedAt > now || Calendar.autoupdatingCurrent.isDate(stoppedAt, inSameDayAs: now)) else {
            setManualStop(false, now: now)
            return
        }
        isManuallyStopped = true
        if let rawRideID = defaults.string(forKey: Self.manualStopRideIDKey),
           let stoppedRideID = UUID(uuidString: rawRideID) {
            rideID = stoppedRideID
        }
        status = "Fahrt gestoppt"
    }

    private func setManualStop(_ stopped: Bool, now: Date) {
        isManuallyStopped = stopped
        let defaults = UserDefaults.standard
        if stopped {
            defaults.set(now, forKey: Self.manualStopDateKey)
            defaults.set(rideID.uuidString, forKey: Self.manualStopRideIDKey)
        } else {
            defaults.removeObject(forKey: Self.manualStopDateKey)
            defaults.removeObject(forKey: Self.manualStopRideIDKey)
        }
    }

    private func resetDisplayedRideState() {
        refreshPersistenceWarning()
        sessionPhase = .idle
        rideID = UUID()
        startedAt = nil
        trackCoordinates = []
        distance = 0
        points = 0
        speedKmh = 0
        averageSpeedKmh = 0
        maximumSpeedKmh = 0
        gradePercent = nil
        gradeEstimator.reset()
        ascent = 0
        descent = 0
        elapsedSeconds = 0
        ridingSeconds = 0
        pausedSeconds = 0
        exportURL = nil
    }
}
private enum AppMode: Hashable {
    case outdoor
    case indoor
}

struct MainView: View {

    @StateObject private var ride = RideTracker()
    @StateObject private var sensors = SensorHub()
    @StateObject private var bikeProfiles = BikeProfileManager()
    @StateObject private var camera = CameraLiveModel()
    @AppStorage("osmAutoCacheOutdoor") private var osmAutoCacheOutdoor = true
    @State private var outdoorOSMTask: Task<Void, Never>?
    @State private var lastOutdoorOSMPosition: CLLocationCoordinate2D?
    @State private var lastOutdoorOSMAttempt = Date.distantPast
    @State private var outdoorOSMFailures = 0
    @State private var outdoorOSMGeneration = UUID()
    @State private var showingCameraFeed = false
    @State private var showingSettings = false
    @State private var showingFreeIndoorRide = false
    @State private var showingRecordedIndoorRides = false
    @AppStorage("rideCameraPresentationV1") private var cameraPresentation: CameraCockpitPresentation = .compact
    @State private var cameraDrag = CameraPlacementDrag()
    @State private var cameraFrames = CameraCockpitFrames()
    @State private var pendingCameraSlot: Int?
    @State private var pendingFloatingDrop: CGPoint?
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedMode: AppMode = .outdoor
    @State private var importing = false
    @State private var showingRoutePlanner = false
    @State private var showingCameraSync = false
    @State private var showingBikeProfiles = false
    @State private var routePlan: RideRoutePlan?
    @State private var routeMessage: String
    @State private var mapMarkers: [SavedMapMarker]
    @State private var plannedMapDestination: CLLocationCoordinate2D?
    @State private var mapActionError: String?
    @State private var confirmingRouteClear = false
    @State private var rideScreenIsVisible = false
    @AppStorage("rideKeepDisplayAwake") private var rideKeepDisplayAwake = true
    @AppStorage("rideRoutingProfile") private var rideRoutingProfileRaw = BicycleRoutingProfile.preferCycleways.rawValue
    @AppStorage("valhallaEndpoint") private var valhallaEndpoint = ValhallaEndpointPolicy.publicTestEndpoint

    init() {
        do {
            let restored = try RoutePlanStore.load()
            _routePlan = State(initialValue: restored)
            _routeMessage = State(initialValue:
                restored?.summary ?? "Noch keine Strecke importiert"
            )
        } catch {
            try? RoutePlanStore.clear()
            _routePlan = State(initialValue: nil)
            _routeMessage = State(initialValue:
                "Gespeicherte Route konnte nicht geladen werden"
            )
        }
        do {
            _mapMarkers = State(initialValue: try MapMarkerStore.load())
            _mapActionError = State(initialValue: nil)
        } catch {
            _mapMarkers = State(initialValue: [])
            _mapActionError = State(initialValue:
                "Gespeicherte Kartenpunkte konnten nicht geladen werden: \(error.localizedDescription)"
            )
        }
        _plannedMapDestination = State(initialValue: nil)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let docked = selectedMode == .outdoor && cameraPresentation == .docked
                let split = CameraDockLayoutPolicy.usesColumns(size: geometry.size, docked: docked)
                let dockFrame = CameraDockLayoutPolicy.dockFrame(in: CGRect(origin: .zero, size: geometry.size))
                // AnyLayout preserves the identity of the map and live camera on rotation.
                let layout = split ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    if docked {
                        CameraDashboardPreview(
                            model: camera,
                            remote: camera.remote,
                            presentation: .docked,
                            onPresentation: { cameraPresentation = $0 },
                            openSettings: { showingCameraFeed = true }
                        )
                        .frame(width: dockFrame.width, height: dockFrame.height)
                        .clipped()
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(key: CameraCockpitFramesKey.self,
                                    value: CameraCockpitFrames(dock: proxy.frame(in: .global)))
                            }
                        }
                        .modifier(CameraPlacementGesture(drag: cameraDrag,
                            onDrop: { placeCamera(at: $0, in: geometry.frame(in: .global)) }))
                    }
                    ZStack(alignment: .topTrailing) {
                if selectedMode == .outdoor {
                RideDashboard(
                    ride: ride,
                    sensors: sensors,
                    camera: camera,
                    cameraPresentation: $cameraPresentation,
                    landscapeDocked: split,
                    pendingCameraSlot: $pendingCameraSlot,
                    pendingFloatingDrop: $pendingFloatingDrop,
                    cameraDrag: cameraDrag,
                    onCameraDrop: { placeCamera(at: $0, in: geometry.frame(in: .global)) },
                    openCameraFeed: { showingCameraFeed = true },
                    activeBikeName: bikeProfiles.activeProfile?.name,
                    openBikeProfiles: { showingBikeProfiles = true },
                    routePlan: routePlan,
                    mapMarkers: visibleMapMarkers,
                    clearRoute: requestRouteClear,
                    openRoutePlanner: openRoutePlanner,
                    planRouteAtMapPoint: planRouteAtMapPoint,
                    addIntermediateMapPoint: addIntermediateMapPoint,
                    insertIntermediateMapPoint: insertIntermediateMapPoint,
                    saveWaypoint: saveWaypoint,
                    moveRouteMarker: moveRouteMarker,
                    rerouteActiveRoute: rerouteActiveRoute
                )
                } else {
                    indoorView
                }

                if !docked { statusClockBackdrop }
                modeToolbar
                    .padding(.top, docked ? 4 : -18)
                    .padding(.trailing, 10)
                    }
                    .frame(width: split ? geometry.size.width - dockFrame.width : geometry.size.width,
                           height: docked && !split ? max(0, geometry.size.height - dockFrame.height) : geometry.size.height)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    CameraPlacementGhost(drag: cameraDrag, frames: cameraFrames,
                                         root: geometry.frame(in: .global))
                        .allowsHitTesting(false)
                }
                .onPreferenceChange(CameraCockpitFramesKey.self) { frames in
                    if cameraFrames != frames { cameraFrames = frames }
                }
            }
            .background(.black)
            .onAppear {
                rideScreenIsVisible = true
                ProAccessStore.shared.refresh()
                applyDisplayAwakePolicy(rideScreenIsVisible: true)
            }
            .onDisappear {
                rideScreenIsVisible = false
                applyDisplayAwakePolicy(rideScreenIsVisible: false)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showingFreeIndoorRide) {
                IndoorWorldView(mode: .free, sensors: sensors)
            }
            .navigationDestination(isPresented: $showingRecordedIndoorRides) {
                recordedIndoorRides
            }
            .navigationDestination(isPresented: $showingSettings) {
                SettingsView(
                    ride: ride,
                    bikeProfiles: bikeProfiles,
                    sensors: sensors,
                    mapMarkers: $mapMarkers,
                    activeRoute: $routePlan,
                    hasActiveRoute: routePlan != nil,
                    planRoute: openRoutePlanner,
                    importRoute: { importing = true },
                    clearRoute: requestRouteClear,
                    openCameraSync: { showingCameraSync = true },
                    openCameraFeed: { showingCameraFeed = true },
                    renameWaypoint: renameWaypoint,
                    deleteWaypoint: deleteWaypoint,
                    replaceIntermediatePoints: replaceIntermediatePoints
                )
            }
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [.gpx, .tcx, .fit, .commaSeparatedText, .xml]
        ) { result in
            do {
                let url = try result.get()
                importRouteFile(from: url, source: "Dateien")
            } catch {
                routeMessage = "Import fehlgeschlagen: \(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showingRoutePlanner, onDismiss: {
            plannedMapDestination = nil
        }) {
            RoutePlannerView(
                origin: ride.currentCoordinate,
                initialDestinationCoordinate: plannedMapDestination,
                bikeKind: bikeProfiles.activeProfile?.kind,
                onSelectRoute: selectPlannedRoute
            )
        }
        .sheet(isPresented: $showingCameraSync) {
            CameraSyncView(ride: ride)
        }
        .sheet(isPresented: $showingCameraFeed) {
            CameraFeedView(model: camera, ride: ride, showInCockpit: {
                selectedMode = .outdoor
                cameraPresentation = .docked
                showingSettings = false
                showingCameraFeed = false
            })
        }
        .sheet(isPresented: $showingBikeProfiles) {
            NavigationStack {
                BikeProfilesView(manager: bikeProfiles, sensors: sensors)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Fertig") { showingBikeProfiles = false }
                        }
                    }
            }
        }
        .onOpenURL { url in
            importRouteFile(from: url, source: "Geteilt")
        }
        .alert(
            "Kartenaktion fehlgeschlagen",
            isPresented: Binding(
                get: { mapActionError != nil },
                set: { if !$0 { mapActionError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(mapActionError ?? "Unbekannter Fehler")
        }
        .confirmationDialog(
            "Route wirklich beenden?",
            isPresented: $confirmingRouteClear,
            titleVisibility: .visible
        ) {
            Button("Route beenden", role: .destructive) {
                clearRoute()
            }
            Button("Weiter navigieren", role: .cancel) {}
        } message: {
            Text("Ziel und Zwischenziele verschwinden von der Karte. Gespeicherte Wegpunkte bleiben erhalten.")
        }
        .onAppear {
            camera.attachRide(ride)
            ride.useSensorSnapshotProvider { timestamp in
                sensors.recordingSnapshot(at: timestamp)
            }
            HealthExportController.shared.useOwnershipProvider { [weak ride] in
                ride?.healthExportOwnership ?? .unknown
            }
            ride.setApplicationActive(scenePhase == .active)
            HealthExportController.shared.setApplicationActive(scenePhase == .active)
            sensors.setHealthForegroundActive(scenePhase == .active)
            prefetchOutdoorOSM()
        }
        .onChange(of: ride.currentLocationTimestamp) { _, _ in prefetchOutdoorOSM() }
        .onChange(of: osmAutoCacheOutdoor) { _, enabled in
            if enabled {
                lastOutdoorOSMPosition = nil
                lastOutdoorOSMAttempt = .distantPast
                prefetchOutdoorOSM()
            } else {
                outdoorOSMGeneration = UUID()
                outdoorOSMTask?.cancel()
                outdoorOSMTask = nil
            }
        }
        .onAppear {
            sensors.onBikeConfigurationChanged = { [weak manager = bikeProfiles] id, configuration in
                manager?.updateSensorConfiguration(for: id, configuration: configuration)
            }
            applyActiveBikeProfile()
        }
        .onAppear { removeOrphanedRouteMarkers() }
        .onChange(of: bikeProfiles.activeProfile) { _, _ in
            applyActiveBikeProfile()
        }
        .onChange(of: ride.sessionPhase) { _, _ in
            applyDisplayAwakePolicy()
            sensors.setForegroundActive(scenePhase == .active || ride.isRecording || ride.isAutoPaused)
        }
        .onChange(of: camera.phoneRecording) { _, _ in applyDisplayAwakePolicy() }
        .onChange(of: rideKeepDisplayAwake) { _, _ in
            applyDisplayAwakePolicy()
        }
        .onChange(of: scenePhase) { _, phase in
            ride.setApplicationActive(phase == .active)
            HealthExportController.shared.setApplicationActive(phase == .active)
            sensors.setHealthForegroundActive(phase == .active)
            sensors.setForegroundActive(phase == .active || ride.isRecording || ride.isAutoPaused)
            applyDisplayAwakePolicy(applicationIsActive: phase == .active)
            if phase == .background || phase == .inactive {
                ride.persistNow()
            }
            if phase == .background {
                camera.applicationBackgrounded()
                outdoorOSMGeneration = UUID()
                outdoorOSMTask?.cancel()
                outdoorOSMTask = nil
            }
            if phase == .active {
                camera.applicationForegrounded()
                camera.refreshAddresses()
                prefetchOutdoorOSM()
            }
        }
        .tint(Color(red:1,green:0.57,blue:0))
        .preferredColorScheme(.dark)
    }

    /// Cache real surroundings from the existing authorized location feed.
    /// No new GPS permission, continuous location manager or background
    /// location service is created just for OSM prefetching.
    private func prefetchOutdoorOSM() {
        guard osmAutoCacheOutdoor, scenePhase == .active, outdoorOSMTask == nil,
              let position = ride.currentCoordinate,
              CLLocationCoordinate2DIsValid(position),
              let timestamp = ride.currentLocationTimestamp,
              abs(timestamp.timeIntervalSinceNow) <= 60,
              let accuracy = ride.currentHorizontalAccuracy,
              accuracy >= 0, accuracy <= 100 else { return }
        let now = Date()
        let cooldown: Double = outdoorOSMFailures == 0 ? 45 :
            min(300, 60 * pow(2, Double(min(outdoorOSMFailures - 1, 3))))
        guard now.timeIntervalSince(lastOutdoorOSMAttempt) >= cooldown else { return }
        if let previous = lastOutdoorOSMPosition {
            let a = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
            let b = CLLocation(latitude: position.latitude, longitude: position.longitude)
            guard a.distance(from: b) >= 250 else { return }
        }
        lastOutdoorOSMAttempt = now
        let token = UUID()
        outdoorOSMGeneration = token
        outdoorOSMTask = Task { @MainActor in
            defer { if outdoorOSMGeneration == token { outdoorOSMTask = nil } }
            do {
                _ = try await IndoorRoadNetwork.fetch(around: position, radius: 300)
                guard !Task.isCancelled, outdoorOSMGeneration == token else { return }
                lastOutdoorOSMPosition = position
                outdoorOSMFailures = 0
            } catch {
                guard !Task.isCancelled, outdoorOSMGeneration == token else { return }
                outdoorOSMFailures += 1
            }
        }
    }

    private func placeCamera(at point: CGPoint, in root: CGRect) {
        guard root.width > 0, root.height > 0 else { return }
        switch cameraFrames.destination(at: point, root: root) {
        case .dock:
            cameraPresentation = .docked
        case .slot(let slot):
            pendingCameraSlot = slot
            cameraPresentation = .compact
        case .floating:
            pendingFloatingDrop = point
            cameraPresentation = .floating
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func applyDisplayAwakePolicy(
        applicationIsActive: Bool? = nil,
        rideScreenIsVisible: Bool? = nil
    ) {
        let shouldDisableIdleTimer = RideDisplayAwakePolicy.shouldDisableIdleTimer(
            preferenceEnabled: rideKeepDisplayAwake,
            applicationIsActive: applicationIsActive ?? (scenePhase == .active),
            rideIsActive: ride.active,
            rideScreenIsVisible: rideScreenIsVisible ?? self.rideScreenIsVisible
        )
        let keepAwakeForCapture = (applicationIsActive ?? (scenePhase == .active)) && camera.hasPhoneRecording
        let keepAwake = shouldDisableIdleTimer || keepAwakeForCapture
        if UIApplication.shared.isIdleTimerDisabled != keepAwake {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
    }

    private var statusClockBackdrop: some View {
        Capsule()
            .fill(.clear)
            .modifier(RideClearGlass(shape: Capsule()))
            .frame(width: 92, height: 34)
            .offset(x: 42, y: -40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
    }

    private var modeToolbar: some View {
        HStack(spacing: 2) {
            modeButton(.outdoor, image: "OutdoorTab", label: "Outdoor")
            modeButton(.indoor, image: "IndoorTab", label: "Indoor")
            Button { showingSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .modifier(RideGlyphContrast())
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RideHapticPlainButtonStyle())
            .foregroundStyle(.orange)
            .accessibilityLabel("Einstellungen")
        }
        .padding(2)
        .modifier(RideClearGlass(shape: Capsule(), interactive: true))
    }

    private func modeButton(_ mode: AppMode, image: String, label: String) -> some View {
        Button { selectedMode = mode } label: {
            Image(image)
                .resizable()
                .scaledToFit()
                .frame(width: 25, height: 25)
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .foregroundStyle(selectedMode == mode ? .orange : .white.opacity(0.62))
        .modifier(RideGlyphContrast())
        .overlay(Circle().strokeBorder(selectedMode == mode ? Color.white.opacity(0.6) : Color.clear, lineWidth: 1))
        .accessibilityLabel(label)
        .accessibilityAddTraits(selectedMode == mode ? .isSelected : [])
    }

    private func indoorLaunchTile(_ title: String, icon: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.orange)
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: 48)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: 140)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.16)))
        .contentShape(RoundedRectangle(cornerRadius: 22))
    }

    private var recordedIndoorRides: some View {
        UnifiedRideLibrary(ride: ride, sensors: sensors, activeRoute: routePlan)
    }

    private var indoorView: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Button { showingFreeIndoorRide = true } label: {
                        indoorLaunchTile("Freie Fahrt", icon: "globe.europe.africa")
                    }
                    .buttonStyle(.plain)
                    Button { showingRecordedIndoorRides = true } label: {
                        indoorLaunchTile("Aufgezeichnete Fahrten", icon: "map.fill")
                    }
                    .buttonStyle(.plain)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section("Live-Sensordaten") {
                HStack {
                    SensorValue(title: "Puls", value: sensors.heartRateBpm.map { "\($0) bpm" } ?? "–")
                    SensorValue(title: "Kadenz", value: sensors.cadenceRpm.map { String(format: "%.0f rpm", $0) } ?? "–")
                    SensorValue(title: "Leistung", value: sensors.powerWatts.map { "\($0) W" } ?? "–")
                }
                HStack {
                    SensorValue(title: "Balance", value: sensors.pedalBalancePercent.map { String(format: "%.1f %%", $0) } ?? "–")
                    SensorValue(title: "Temperatur", value: sensors.temperatureCelsius.map { String(format: "%.1f °C", $0) } ?? "–")
                    SensorValue(title: "Sensorakku", value: sensors.batteryPercent.map { "\($0) %" } ?? "–")
                }
                SensorValue(title: "Kalorien", value: sensors.totalEnergyKcal.map { "\($0) kcal" } ?? "–")
            }
            Section("Puls und Blutsauerstoff") {
                VitalSignsSummary(sensors: sensors)
            }
            TrainerControlPanel(sensors: sensors)
            Section("Fahrradsensoren und Trainer") {
                Text(sensors.status)
                    .foregroundStyle(.secondary)
                Text(sensors.clickStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    sensors.scan()
                } label: {
                    Label("Sensoren, Trainer und Clicks suchen", systemImage: "dot.radiowaves.left.and.right")
                }
                NavigationLink {
                    SensorSourceSelectionView(sensors: sensors)
                } label: {
                    Label("Messquellen wählen", systemImage: "switch.2")
                }
                ForEach(sensors.devices) { device in
                    SensorDeviceRow(
                        device: device,
                        isSelectedTrainer: sensors.trainerDeviceID == device.id,
                        toggleConnection: { sensors.toggleConnection(device.id) },
                        selectTrainer: { sensors.selectTrainer(device.id) },
                        assignClick: { sensors.assignClick(device.id, to: $0) },
                        forgetDevice: { sensors.forgetDevice(device.id) },
                        isConnectionRequested: sensors.isConnectionRequested(device.id),
                        isForgotten: sensors.isDeviceForgotten(device.id),
                        isForgetting: sensors.isForgettingDevice(device.id)
                    )
                }
            }
            Section("Trainingsprogramme") {
                NavigationLink {
                    IndoorWorkoutPlanLibraryView(sensors: sensors)
                } label: {
                    Label("Vorlagen und eigene Pläne", systemImage: "list.bullet.rectangle.portrait")
                }
                Text("FTP wird je Gerät lokal eingestellt. ERG-Ziele werden nur nach ausdrücklich angeforderter FTMS-Steuerung gesendet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Eigene Pläne werden lokal gespeichert. Kalenderfortschritt, Geistfahrt und RLV folgen in getrennten, getesteten Stufen.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .top) {
            HStack {
                Text("Indoor")
                    .font(.largeTitle.bold())
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .background(.black)
        }
    }

    private func importRouteFile(from url: URL, source: String) {
        do {
            let document = try RideRouteFileLoader.loadDocument(url)
            let coordinates = document.primaryRoutePoints.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }
            selectedMode = .outdoor
            let name = document.primaryName ?? url.deletingPathExtension().lastPathComponent
            let points = coordinates.map {
                RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
            }
            let format = url.pathExtension.uppercased()
            let summary = "\(name) · \(coordinates.count) Punkte · \(format) · \(source)"
            activateRoute(RideRoutePlan(
                destinationName: name,
                providerName: format.isEmpty ? "Datei" : format,
                summary: summary,
                distanceMeters: NavigationProgressEngine.routeLengthMeters(points),
                expectedTravelTime: 0,
                points: points,
                maneuvers: []
            ))
        } catch {
            routeMessage = "Import fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    private func applyActiveBikeProfile() {
        bikeProfiles.initializeSensorConfigurations(legacy: sensors.currentBikeSensorConfiguration())
        sensors.applyBikeProfile(bikeProfiles.activeProfile)
    }

    private func activateRoute(_ plan: RideRoutePlan) {
        guard let destination = plan.points.last else {
            routeMessage = "Route enthält kein Ziel"
            return
        }
        do {
            let updatedMarkers = try MapMarkerStore.replacingRouteMarkers(
                destination: destination,
                destinationTitle: routeMarkerTitle(plan.destinationName),
                intermediates: plan.intermediatePoints,
                in: mapMarkers
            )
            try persistRouteUpdate(plan, markers: updatedMarkers)
        } catch {
            routeMessage = "\(plan.summary) · Aktivierung fehlgeschlagen"
        }
    }

    private func openRoutePlanner() {
        plannedMapDestination = nil
        showingRoutePlanner = true
    }

    private func planRouteAtMapPoint(_ coordinate: CLLocationCoordinate2D) {
        plannedMapDestination = coordinate
        showingRoutePlanner = true
    }

    private func selectPlannedRoute(_ selectedPlan: RideRoutePlan) {
        Task { await applySelectedDestination(selectedPlan) }
    }

    @MainActor
    private func applySelectedDestination(_ selectedPlan: RideRoutePlan) async {
        guard let origin = ride.currentCoordinate,
              let destination = selectedPlan.points.last else {
            mapActionError = "Aktuelle GPS-Position oder neues Ziel fehlt."
            return
        }
        let previousPlan = routePlan
        let intermediates = previousPlan.map { routeIntermediates($0) } ?? []
        do {
            let orderedStops = try orderedStops(
                origin: origin,
                intermediates: intermediates,
                destination: destination
            )
            let updatedPlan: RideRoutePlan
            if intermediates.isEmpty {
                updatedPlan = selectedPlan
            } else {
                updatedPlan = try await calculateRoutePlan(
                    currentPlan: selectedPlan,
                    orderedStops: orderedStops
                )
            }
            guard routePlan == previousPlan else {
                throw mapRouteError(code: 8, message: "Die aktive Route wurde inzwischen geändert")
            }
            let updatedMarkers = try MapMarkerStore.replacingRouteMarkers(
                destination: destination,
                destinationTitle: routeMarkerTitle(selectedPlan.destinationName),
                intermediates: intermediates,
                in: mapMarkers
            )
            try persistRouteUpdate(updatedPlan, markers: updatedMarkers)
        } catch {
            mapActionError = "Neues Ziel konnte nicht übernommen werden: \(error.localizedDescription)"
        }
    }

    private func saveWaypoint(_ coordinate: CLLocationCoordinate2D) {
        _ = appendMapMarker(kind: .waypoint, coordinate: coordinate)
    }

    private func addIntermediateMapPoint(_ coordinate: CLLocationCoordinate2D) {
        Task { await calculateRouteThroughMapPoint(coordinate) }
    }

    private func insertIntermediateMapPoint(
        _ coordinate: CLLocationCoordinate2D,
        at insertionIndex: Int
    ) {
        Task {
            await calculateRouteThroughMapPoint(
                coordinate,
                insertionIndex: insertionIndex
            )
        }
    }

    private func moveRouteMarker(id: UUID, to coordinate: CLLocationCoordinate2D) {
        Task { await applyMovedRouteMarker(id: id, coordinate: coordinate) }
    }

    @MainActor
    private func applyMovedRouteMarker(
        id: UUID,
        coordinate: CLLocationCoordinate2D
    ) async {
        guard let currentPlan = routePlan,
              currentPlan.supportsAutomaticRerouting,
              let marker = mapMarkers.first(where: { $0.id == id }),
              marker.kind != .waypoint,
              let currentDestination = currentPlan.points.last,
              let origin = ride.currentCoordinate else {
            mapActionError = "Nur Ziel und Zwischenziele einer berechneten Fahrradroute können verschoben werden."
            return
        }
        var intermediates = routeIntermediates(currentPlan)
        var destination = currentDestination
        if marker.kind == .destination {
            destination = RoutePoint(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
        } else {
            let orderedMarkers = mapMarkers
                .filter { $0.kind == .intermediate }
                .sorted { $0.createdAt < $1.createdAt }
            guard let index = orderedMarkers.firstIndex(where: { $0.id == id }),
                  intermediates.indices.contains(index) else {
                mapActionError = "Das verschobene Zwischenziel konnte nicht eindeutig zugeordnet werden."
                return
            }
            intermediates[index] = RoutePoint(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
        }
        do {
            let stops = try orderedStops(
                origin: origin,
                intermediates: intermediates,
                destination: destination
            )
            let updatedPlan = try await calculateRoutePlan(
                currentPlan: currentPlan,
                orderedStops: stops
            )
            guard routePlan == currentPlan else {
                throw mapRouteError(code: 8, message: "Die aktive Route wurde inzwischen geändert")
            }
            let updatedMarkers = try MapMarkerStore.replacingRouteMarkers(
                destination: destination,
                destinationTitle: routeMarkerTitle(currentPlan.destinationName),
                intermediates: intermediates,
                in: mapMarkers
            )
            try persistRouteUpdate(updatedPlan, markers: updatedMarkers)
        } catch {
            mapActionError = "Routenpunkt konnte nicht verschoben werden: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func calculateRouteThroughMapPoint(
        _ coordinate: CLLocationCoordinate2D,
        insertionIndex: Int? = nil
    ) async {
        guard let currentPlan = routePlan else {
            mapActionError = "Ein Zwischenziel benötigt GPS und eine aktive Route."
            return
        }
        let existingIntermediates = routeIntermediates(currentPlan)
        let newIntermediate = RoutePoint(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        let updatedIntermediates: [RoutePoint]
        if let insertionIndex {
            guard let inserted = RouteIntermediatePlanner.inserting(
                newIntermediate,
                at: insertionIndex,
                in: existingIntermediates
            ) else {
                mapActionError = "Der gezogene Routenpunkt konnte nicht eingeordnet werden."
                return
            }
            updatedIntermediates = inserted
        } else {
            guard existingIntermediates.count < RideRoutePlan.maximumIntermediatePoints else {
                mapActionError = "Es können höchstens \(RideRoutePlan.maximumIntermediatePoints) Zwischenziele aktiv sein."
                return
            }
            updatedIntermediates = existingIntermediates + [newIntermediate]
        }
        do {
            try await replaceIntermediatePoints(updatedIntermediates)
        } catch {
            mapActionError = "Zwischenziel konnte nicht berechnet werden: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func replaceIntermediatePoints(_ intermediates: [RoutePoint]) async throws {
        guard let origin = ride.currentCoordinate,
              let currentPlan = routePlan,
              let finalPoint = currentPlan.points.last else {
            throw mapRouteError(
                code: 3,
                message: "Aktuelle GPS-Position oder aktive Route fehlt"
            )
        }
        let orderedStops = try orderedStops(
            origin: origin,
            intermediates: intermediates,
            destination: finalPoint
        )
        let updatedPlan = try await calculateRoutePlan(
            currentPlan: currentPlan,
            orderedStops: orderedStops
        )
        let updatedMarkers = try MapMarkerStore.replacingIntermediateMarkers(
            with: intermediates,
            in: mapMarkers
        )
        try persistRouteUpdate(updatedPlan, markers: updatedMarkers)
    }

    private func routeIntermediates(_ plan: RideRoutePlan) -> [RoutePoint] {
        if !plan.intermediatePoints.isEmpty { return plan.intermediatePoints }
        return mapMarkers
            .filter { $0.kind == .intermediate }
            .sorted { $0.createdAt < $1.createdAt }
            .map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private func orderedStops(
        origin: CLLocationCoordinate2D,
        intermediates: [RoutePoint],
        destination: RoutePoint
    ) throws -> [RoutePoint] {
        guard let stops = RouteIntermediatePlanner.orderedStops(
            origin: RoutePoint(latitude: origin.latitude, longitude: origin.longitude),
            intermediates: intermediates,
            destination: destination
        ) else {
            throw mapRouteError(
                code: 4,
                message: "Es können höchstens \(RideRoutePlan.maximumIntermediatePoints) Zwischenziele aktiv sein"
            )
        }
        return stops
    }

    private func routeMarkerTitle(_ requested: String) -> String {
        let clean = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Ziel" : String(clean.prefix(200))
    }

    @MainActor
    private func rerouteActiveRoute(
        from origin: RoutePoint,
        afterDistanceAlongRouteMeters distance: Double
    ) async -> Bool {
        guard let currentPlan = routePlan,
              currentPlan.supportsAutomaticRerouting,
              let finalPoint = currentPlan.points.last else {
            return false
        }
        let remainingIntermediates = RouteIntermediatePlanner.remainingIntermediates(
            in: currentPlan,
            afterDistanceAlongRouteMeters: distance
        )
        guard let orderedStops = RouteIntermediatePlanner.orderedStops(
            origin: origin,
            intermediates: remainingIntermediates,
            destination: finalPoint
        ) else {
            return false
        }
        do {
            let updatedPlan = try await calculateRoutePlan(
                currentPlan: currentPlan,
                orderedStops: orderedStops
            )
            // A slow MapKit response must never resurrect a route that the
            // rider ended or replace one selected in the meantime.
            guard routePlan == currentPlan else { return false }
            let updatedMarkers = try MapMarkerStore.replacingIntermediateMarkers(
                with: remainingIntermediates,
                in: mapMarkers
            )
            try persistRouteUpdate(updatedPlan, markers: updatedMarkers)
            return true
        } catch {
            // The old route stays active. The dashboard keeps warning and the
            // pure reroute policy throttles the next retry.
            return false
        }
    }

    @MainActor
    private func calculateRoutePlan(
        currentPlan: RideRoutePlan,
        orderedStops: [RoutePoint]
    ) async throws -> RideRoutePlan {
        if routingProvider(for: currentPlan) == .osmValhalla {
            let profile = routingProfile(for: currentPlan)
            let provider = try ValhallaRouteProvider(endpointString: valhallaEndpoint)
            guard let plan = try await provider.routes(
                stops: orderedStops,
                destinationName: currentPlan.destinationName,
                profile: profile,
                bikeKind: bikeProfiles.activeProfile?.kind,
                alternateCount: 0
            ).first else {
                throw mapRouteError(code: 9, message: "Valhalla lieferte keine OSM-Fahrradroute")
            }
            return plan
        }

        var routes: [MKRoute] = []
        for index in 0..<(orderedStops.count - 1) {
            let start = orderedStops[index]
            let end = orderedStops[index + 1]
            routes.append(try await appleCyclingRoute(
                from: CLLocationCoordinate2D(
                    latitude: start.latitude,
                    longitude: start.longitude
                ),
                to: CLLocationCoordinate2D(
                    latitude: end.latitude,
                    longitude: end.longitude
                )
            ))
        }
        var routeCoordinates: [CLLocationCoordinate2D] = []
        for route in routes {
            let legCoordinates = coordinates(of: route.polyline)
            if let firstOfLeg = legCoordinates.first,
               let lastOfRoute = routeCoordinates.last,
               abs(firstOfLeg.latitude - lastOfRoute.latitude) < 0.000_001,
               abs(firstOfLeg.longitude - lastOfRoute.longitude) < 0.000_001 {
                routeCoordinates.append(contentsOf: legCoordinates.dropFirst())
            } else {
                routeCoordinates.append(contentsOf: legCoordinates)
            }
        }
        guard routeCoordinates.count > 1 else {
            throw mapRouteError(code: 1, message: "Apple lieferte keine Routengeometrie")
        }
        let points = routeCoordinates.map {
            RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
        }
        let maneuvers = routeManeuvers(for: routes, combinedPoints: points)
        let distance = routes.reduce(0) { $0 + $1.distance }
        let duration = routes.reduce(0) { $0 + $1.expectedTravelTime }
        let intermediates = Array(orderedStops.dropFirst().dropLast())
        let count = intermediates.count
        let waypointText = count == 1 ? "1 Zwischenziel" : "\(count) Zwischenziele"
        let routeDetails = "\(formatMapRouteDistance(distance)) · \(formatMapRouteDuration(duration))"
        let summary = count == 0
            ? "\(currentPlan.destinationName) · \(routeDetails)"
            : "\(currentPlan.destinationName) · über \(waypointText) · \(routeDetails)"
        let providerName = count == 0
            ? "Apple Fahrrad"
            : "Apple Fahrrad · \(waypointText)"
        return RideRoutePlan(
            destinationName: currentPlan.destinationName,
            providerName: providerName,
            summary: summary,
            distanceMeters: distance,
            expectedTravelTime: duration,
            points: points,
            maneuvers: maneuvers,
            intermediatePoints: intermediates,
            routingProviderID: RoutingProviderKind.appleCycling.rawValue
        )
    }

    private func routingProvider(for plan: RideRoutePlan) -> RoutingProviderKind {
        if let rawValue = plan.routingProviderID,
           let provider = RoutingProviderKind(rawValue: rawValue) {
            return provider
        }
        return plan.providerName.hasPrefix("OSM Valhalla") ? .osmValhalla : .appleCycling
    }

    private func routingProfile(for plan: RideRoutePlan) -> BicycleRoutingProfile {
        if let rawValue = plan.routingProfileID,
           let profile = BicycleRoutingProfile(rawValue: rawValue) {
            return profile
        }
        return BicycleRoutingProfile(rawValue: rideRoutingProfileRaw) ?? .preferCycleways
    }

    private func persistRouteUpdate(
        _ plan: RideRoutePlan,
        markers updatedMarkers: [SavedMapMarker]
    ) throws {
        let previousMarkers = mapMarkers
        do {
            try MapMarkerStore.save(updatedMarkers)
            try RoutePlanStore.save(plan)
        } catch {
            try? MapMarkerStore.save(previousMarkers)
            throw error
        }
        mapMarkers = updatedMarkers
        routePlan = plan
        routeMessage = plan.summary
    }

    private func mapRouteError(code: Int, message: String) -> NSError {
        NSError(
            domain: "Streckenschmiede.MapRoute",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    private func appleCyclingRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async throws -> MKRoute {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
        request.transportType = MKDirectionsTransportType(rawValue: 1 << 3)
        request.requestsAlternateRoutes = false
        request.departureDate = Date()
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else {
            throw NSError(
                domain: "Streckenschmiede.MapRoute",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Keine Apple-Fahrradroute gefunden"]
            )
        }
        return route
    }

    private func coordinates(of polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        guard polyline.pointCount > 0 else { return [] }
        var values = Array(
            repeating: CLLocationCoordinate2D(),
            count: polyline.pointCount
        )
        polyline.getCoordinates(
            &values,
            range: NSRange(location: 0, length: polyline.pointCount)
        )
        return values
    }

    private func routeManeuvers(
        for routes: [MKRoute],
        combinedPoints: [RoutePoint]
    ) -> [RouteManeuver] {
        var fallbackDistance = 0.0
        var result: [RouteManeuver] = []
        for route in routes {
            for step in route.steps {
                defer { fallbackDistance += step.distance }
                let instruction = step.instructions
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !instruction.isEmpty else { continue }
                let stepStart = coordinates(of: step.polyline).first.map {
                    RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
                }
                let distanceAlong = stepStart.flatMap {
                    NavigationProgressEngine.distanceAlongRoute(
                        to: $0,
                        route: combinedPoints
                    )
                } ?? fallbackDistance
                result.append(RouteManeuver(
                    instruction: instruction,
                    distanceAlongRouteMeters: distanceAlong
                ))
            }
        }
        return result
    }

    @discardableResult
    private func appendMapMarker(
        kind: SavedMapMarkerKind,
        coordinate: CLLocationCoordinate2D
    ) -> Bool {
        let number = mapMarkers.filter { $0.kind == kind }.count + 1
        let title: String
        switch kind {
        case .destination: title = number == 1 ? "Ziel" : "Ziel \(number)"
        case .intermediate: title = "Zwischenziel \(number)"
        case .waypoint: title = "Wegpunkt \(number)"
        }
        let marker = SavedMapMarker(
            id: UUID(),
            title: title,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            kind: kind,
            createdAt: Date()
        )
        let updated = mapMarkers + [marker]
        do {
            try MapMarkerStore.save(updated)
            mapMarkers = updated
            return true
        } catch {
            mapActionError = "Kartenpunkt konnte nicht gespeichert werden: \(error.localizedDescription)"
            return false
        }
    }

    private func formatMapRouteDistance(_ meters: CLLocationDistance) -> String {
        meters >= 1_000
            ? String(format: "%.1f km", meters / 1_000)
            : String(format: "%.0f m", meters)
    }

    private func formatMapRouteDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return minutes >= 60
            ? "\(minutes / 60):\(String(format: "%02d", minutes % 60)) Std"
            : "\(minutes) Min"
    }

    private var visibleMapMarkers: [SavedMapMarker] {
        routePlan == nil
            ? MapMarkerStore.preservingOnlyWaypoints(from: mapMarkers)
            : mapMarkers
    }

    private func requestRouteClear() {
        guard routePlan != nil else { return }
        confirmingRouteClear = true
    }

    private func removeOrphanedRouteMarkers() {
        guard routePlan == nil else { return }
        let remaining = MapMarkerStore.preservingOnlyWaypoints(from: mapMarkers)
        guard remaining != mapMarkers else { return }
        do {
            try MapMarkerStore.save(remaining)
            mapMarkers = remaining
        } catch {
            mapActionError = "Alte Routenpunkte konnten nicht entfernt werden: \(error.localizedDescription)"
        }
    }

    private func clearRoute() {
        let previousMarkers = mapMarkers
        let remainingMarkers = MapMarkerStore.preservingOnlyWaypoints(from: previousMarkers)
        do {
            try MapMarkerStore.save(remainingMarkers)
            try RoutePlanStore.clear()
            mapMarkers = remainingMarkers
            routePlan = nil
            plannedMapDestination = nil
            routeMessage = "Keine aktive Route"
        } catch {
            try? MapMarkerStore.save(previousMarkers)
            mapMarkers = previousMarkers
            mapActionError = "Route konnte nicht vollständig beendet werden: \(error.localizedDescription)"
        }
    }

    private func renameWaypoint(id: UUID, title: String) throws {
        let updated = try MapMarkerStore.renamingWaypoint(
            id: id,
            to: title,
            in: mapMarkers
        )
        try MapMarkerStore.save(updated)
        mapMarkers = updated
    }

    private func deleteWaypoint(id: UUID) throws {
        let updated = try MapMarkerStore.removingWaypoint(
            id: id,
            from: mapMarkers
        )
        try MapMarkerStore.save(updated)
        mapMarkers = updated
    }
}

private enum CameraDropDestination: Equatable {
    case dock, slot(Int), floating
}

private struct CameraCockpitFrames: Equatable {
    var cockpit: CGRect?
    var floating: CGRect?
    var dock: CGRect?
    var slots: [Int: CGRect] = [:]

    func destination(at point: CGPoint, root: CGRect) -> CameraDropDestination {
        if let dock, dock.contains(point) { return .dock }
        // The narrow strip above the data fields is the docking zone.
        if CameraDockLayoutPolicy.isDockEdge(point, root: root, reach: 27) { return .dock }
        if let cockpit, cockpit.insetBy(dx: -10, dy: -10).contains(point),
           let nearest = slots.min(by: { a, b in
               let ax = a.value.midX - point.x, ay = a.value.midY - point.y
               let bx = b.value.midX - point.x, by = b.value.midY - point.y
               return ax * ax + ay * ay < bx * bx + by * by
           }) {
            return .slot(nearest.key)
        }
        if CameraDockLayoutPolicy.isDockEdge(point, root: root, reach: 65) { return .dock }
        return .floating
    }
}

private struct CameraCockpitFramesKey: PreferenceKey {
    static var defaultValue = CameraCockpitFrames()
    static func reduce(value: inout CameraCockpitFrames, nextValue: () -> CameraCockpitFrames) {
        let next = nextValue()
        if let cockpit = next.cockpit { value.cockpit = cockpit }
        if let floating = next.floating { value.floating = floating }
        if let dock = next.dock { value.dock = dock }
        value.slots.merge(next.slots) { _, newest in newest }
    }
}

/// Keep drag-only updates out of the expensive navigation view's body.
private final class CameraPlacementDrag: ObservableObject {
    @Published var location: CGPoint?
}

private struct CameraPlacementGesture: ViewModifier {
    let drag: CameraPlacementDrag
    let onDrop: (CGPoint) -> Void
    @GestureState private var moving = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($moving) { _, state, _ in state = true }
                .onChanged { drag.location = $0.location }
                .onEnded { value in
                    drag.location = nil
                    onDrop(value.location)
                }
        )
        .onChange(of: moving) { _, active in
            if !active { drag.location = nil }
        }
    }
}

private struct CameraPlacementGhost: View {
    @ObservedObject var drag: CameraPlacementDrag
    let frames: CameraCockpitFrames
    let root: CGRect

    var body: some View {
        if let point = drag.location {
            let destination = frames.destination(at: point, root: root)
            ZStack(alignment: .topLeading) {
                if case .slot(let slot) = destination, let frame = frames.slots[slot] {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(.orange, lineWidth: 3)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX - root.minX, y: frame.midY - root.minY)
                }
                if destination == .dock {
                    let dock = CameraDockLayoutPolicy.dockFrame(in: root)
                    let split = root.width > root.height
                    Rectangle().fill(.orange.opacity(0.18))
                        .overlay(alignment: split ? .trailing : .bottom) {
                            Rectangle().fill(.orange)
                                .frame(width: split ? 3 : nil, height: split ? nil : 3)
                        }
                        .frame(width: dock.width, height: dock.height)
                        .position(x: dock.midX - root.minX, y: dock.midY - root.minY)
                }
                VStack(spacing: 5) {
                    Image(systemName: "video.fill").font(.title2)
                    Text(destination == .dock ? (root.width > root.height ? "Links andocken" : "Oben andocken") :
                         destination == .floating ? "Frei platzieren" : "Ins Datenfeld")
                        .font(.caption.bold())
                }
                .foregroundStyle(.white)
                .frame(width: 132, height: 74)
                .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.orange, lineWidth: 2))
                .position(x: min(max(66, point.x-root.minX), max(66, root.width-66)),
                          y: min(max(37, point.y-root.minY-25), max(37, root.height-37)))
            }
            .frame(width: root.width, height: root.height)
            .accessibilityHidden(true)
        }
    }
}

private struct RideDashboard: View {
    @ObservedObject var ride: RideTracker
    @ObservedObject var sensors: SensorHub
    @ObservedObject var camera: CameraLiveModel
    @Binding var cameraPresentation: CameraCockpitPresentation
    var landscapeDocked = false
    @Binding var pendingCameraSlot: Int?
    @Binding var pendingFloatingDrop: CGPoint?
    let cameraDrag: CameraPlacementDrag
    let onCameraDrop: (CGPoint) -> Void
    let openCameraFeed: () -> Void
    let activeBikeName: String?
    let openBikeProfiles: () -> Void
    let routePlan: RideRoutePlan?
    let mapMarkers: [SavedMapMarker]
    let clearRoute: () -> Void
    let openRoutePlanner: () -> Void
    let planRouteAtMapPoint: (CLLocationCoordinate2D) -> Void
    let addIntermediateMapPoint: (CLLocationCoordinate2D) -> Void
    let insertIntermediateMapPoint: (CLLocationCoordinate2D, Int) -> Void
    let saveWaypoint: (CLLocationCoordinate2D) -> Void
    let moveRouteMarker: (UUID, CLLocationCoordinate2D) -> Void
    let rerouteActiveRoute: (RoutePoint, Double) async -> Bool
    @State private var showingMusicControls = false
    @State private var showingMusicLibrary = false
    @State private var editingCockpitSlot: Int?
    @State private var cockpitSlotFrames: [Int: CGRect] = [:]
    @State private var cockpitFrame: CGRect?
    @State private var floatingFrame: CGRect?
    @AppStorage("rideCameraSpanV1") private var cameraSpan = 1
    @AppStorage("rideCameraFallbackFieldV1") private var cameraFallbackRaw = ""
    @AppStorage("rideCameraFloatingX") private var floatingX = 0.0
    @AppStorage("rideCameraFloatingY") private var floatingY = 0.35
    @State private var cachedRouteCoordinates: [CLLocationCoordinate2D] = []
    @State private var routeGeometryRevision = 0
    @State private var confirmingRideReset = false
    @State private var pendingMapCoordinate: CLLocationCoordinate2D?
    @State private var showingMapActionDialog = false
    @State private var routeDeviationMonitor = RouteDeviationMonitor()
    @State private var routeDeviationWarningActive = false
    @State private var routeProgressTracker = RouteProgressTracker()
    @State private var trackedNavigationProgress: NavigationProgress?
    @State private var navigationHints = NavigationHintPresentation()
    @GestureState private var navigationHintDragOffset: CGFloat = 0
    @State private var routeReroutePolicy = RouteReroutePolicy()
    @State private var routeRerouteInFlight = false
    @State private var routeRerouteFailed = false
    @State private var routeRerouteRequestID: UUID?
    @State private var routeWarningHapticPolicy = RouteWarningHapticPolicy()
    @State private var routeWarningHapticTrigger = 0
    @State private var navigationSpeechPolicy = NavigationSpeechPolicy()
    @StateObject private var navigationSpeechController = NavigationSpeechController()
    @AppStorage("rideMusicControlsEnabled") private var rideMusicControlsEnabled = false
    @AppStorage("navigationAutomaticReroutingEnabled") private var automaticReroutingEnabled = true
    @AppStorage("navigationDeviationHapticsEnabled") private var deviationHapticsEnabled = true
    @AppStorage("navigationSpokenGuidanceEnabled") private var spokenGuidanceEnabled = false
    @AppStorage("navigationSpeechVolume") private var navigationSpeechVolume = 0.8
    @AppStorage("navigationSpeechDucksOtherAudio") private var navigationSpeechDucksOtherAudio = false
    @AppStorage("rideCockpitFieldCount") private var rideCockpitFieldCount = 6
    @AppStorage("rideCockpitTextSizeV2") private var rideCockpitTextSizeRaw = "large"
    @AppStorage("rideCockpitField0") private var rideCockpitField0 = RideDataField.speed.rawValue
    @AppStorage("rideCockpitField1") private var rideCockpitField1 = RideDataField.distance.rawValue
    @AppStorage("rideCockpitField2") private var rideCockpitField2 = RideDataField.averageSpeed.rawValue
    @AppStorage("rideCockpitField3") private var rideCockpitField3 = RideDataField.maximumSpeed.rawValue
    @AppStorage("rideCockpitField4") private var rideCockpitField4 = RideDataField.ridingTime.rawValue
    @AppStorage("rideCockpitField5") private var rideCockpitField5 = RideDataField.elevation.rawValue
    @AppStorage("rideCockpitField6") private var rideCockpitField6 = RideDataField.heartRate.rawValue
    @AppStorage("rideCockpitField7") private var rideCockpitField7 = RideDataField.power.rawValue

    var body: some View {
        ZStack {
            LiveRideMap(
                coordinates: ride.trackCoordinates,
                trackID: ride.rideID,
                plannedRoute: cachedRouteCoordinates,
                plannedRouteRevision: routeGeometryRevision,
                savedMarkers: mapMarkers,
                allowsRouteEditing: routePlan?.supportsAutomaticRerouting == true,
                currentCoordinate: ride.currentCoordinate,
                speedKmh: ride.speedKmh,
                distanceToNextManeuverMeters: navigationProgress?.distanceToNextManeuverMeters,
                courseDegrees: ride.courseDegrees,
                bottomOverlayHeight: navigationHintsVisible ? (landscapeDocked ? 58 : 82) : 0,
                cameraPresentation: cameraPresentation,
                compactControls: landscapeDocked,
                cameraOverlayFrame: cameraPresentation == .floating ? floatingFrame : nil,
                cockpitFrame: cockpitFrame,
                activeBikeName: activeBikeName,
                openBikeProfiles: openBikeProfiles,
                onLongPress: presentMapActions,
                onRouteLineMove: insertIntermediateMapPoint,
                onRouteMarkerMove: moveRouteMarker
            )
            .ignoresSafeArea(edges: landscapeDocked ? [] : (cameraPresentation == .docked ? .bottom : .all))

            VStack(spacing: 0) {
                if !cockpitSlots.isEmpty {
                    Group {
                        if landscapeDocked { landscapeFieldStrip } else { cockpitOverlay }
                    }
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: CameraCockpitFramesKey.self,
                                    value: CameraCockpitFrames(cockpit: geometry.frame(in: .global))
                                )
                            }
                        }
                }
                Spacer(minLength: 0)
                if navigationHintsVisible, let navigationProgress {
                    navigationBanner(navigationProgress)
                        .offset(y: navigationHintDragOffset)
                        .opacity(max(0.35, 1 - Double(navigationHintDragOffset) / 180))
                        .gesture(
                            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                                .updating($navigationHintDragOffset) { value, offset, _ in
                                    if value.translation.height > abs(value.translation.width) {
                                        offset = max(0, value.translation.height)
                                    }
                                }
                                .onEnded { value in
                                    if NavigationHintPresentation.shouldHide(
                                        horizontal: Double(value.translation.width),
                                        vertical: Double(value.translation.height),
                                        predictedVertical: Double(value.predictedEndTranslation.height)
                                    ) {
                                        hideNavigationHints()
                                    }
                                }
                        )
                        .padding(.bottom, landscapeDocked ? 88 : 132)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, cameraPresentation == .docked ? 50 : 34)

            if landscapeDocked {
                HStack(spacing: 4) {
                    routePlannerLauncher
                    if rideMusicControlsEnabled { musicLauncher }
                    rideControlButton
                }
                .padding(.leading, 6)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if rideMusicControlsEnabled && showingMusicControls {
                    AppleMusicRideFlyout(
                        openLibrary: { showingMusicLibrary = true },
                        close: { withAnimation(.snappy) { showingMusicControls = false } }
                    )
                    .padding(.leading, 52)
                    .padding(.top, 52)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .trailing, spacing: 12) {
                    routePlannerLauncher
                    if rideMusicControlsEnabled {
                        if showingMusicControls {
                            AppleMusicRideFlyout(
                                openLibrary: { showingMusicLibrary = true },
                                close: {
                                    withAnimation(.snappy) { showingMusicControls = false }
                                }
                            )
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        } else {
                            musicLauncher
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    rideControlButton
                }
                .padding(.trailing, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
        }
        .overlay {
            if cameraPresentation == .floating {
                GeometryReader { geometry in
                    floatingCamera(in: geometry)
                }
            }
        }
        .onPreferenceChange(CameraCockpitFramesKey.self) { frames in
            if cockpitFrame != frames.cockpit { cockpitFrame = frames.cockpit }
            if floatingFrame != frames.floating { floatingFrame = frames.floating }
            if cockpitSlotFrames != frames.slots { cockpitSlotFrames = frames.slots }
        }
        .onChange(of: pendingCameraSlot) { _, slot in
            if let slot {
                moveCamera(to: slot)
                pendingCameraSlot = nil
            }
        }
        .onChange(of: cameraPresentation) { old, new in
            if old != .compact && new == .compact && cameraSlot == nil && pendingCameraSlot == nil {
                moveCamera(to: visibleFieldCount - 1)
            }
        }
        .background(Color.black)
        .sensoryFeedback(.warning, trigger: routeWarningHapticTrigger)
        .overlay {
            if let slot = editingCockpitSlot {
                GeometryReader { geo in
                    let root = geo.frame(in: .global)
                    let usable = landscapeDocked ? CGRect(x: root.minX, y: root.minY + 48,
                        width: root.width, height: max(0, root.height - 48)) : root
                    let panel = CameraDockLayoutPolicy.pickerFrame(in: usable, anchor: cockpitSlotFrames[slot])
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.12)
                            .contentShape(Rectangle())
                            .onTapGesture { closeCockpitPicker() }
                            .accessibilityHidden(true)
                        CockpitFieldPicker(
                            slot: slot,
                            selected: selectedCockpitField(at: slot),
                            systemImage: fieldSystemImage,
                            onSelect: { candidate in
                                selectCockpitField(candidate, slot: slot)
                                closeCockpitPicker()
                            },
                            close: closeCockpitPicker
                        )
                        .id(slot)
                        .frame(width: panel.width, height: panel.height)
                        .position(x: panel.midX - root.minX, y: panel.midY - root.minY)
                    }
                }
                .transition(.opacity)
                .zIndex(20)
            }
        }
        .sheet(isPresented: $showingMusicLibrary) {
            AppleMusicPlayerSheet()
        }
        .confirmationDialog(
            "Aufgezeichnete Route auf 0 setzen?",
            isPresented: $confirmingRideReset,
            titleVisibility: .visible
        ) {
            Button("Route und Messwerte löschen", role: .destructive) {
                ride.resetCurrentRideAndStartFresh()
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die aktuelle Route, ihre Zeiten und Messwerte werden gelöscht. Danach beginnt eine leere neue Fahrt.")
        }
        .confirmationDialog(
            "Kartenpunkt verwenden",
            isPresented: $showingMapActionDialog,
            titleVisibility: .visible
        ) {
            Button("Als Ziel") { usePendingMapCoordinate(planRouteAtMapPoint) }
            Button("Als Zwischenziel") { usePendingMapCoordinate(addIntermediateMapPoint) }
                .disabled(routePlan == nil)
            Button("Als Wegpunkt speichern") { usePendingMapCoordinate(saveWaypoint) }
            Button("Abbrechen", role: .cancel) { pendingMapCoordinate = nil }
        } message: {
            Text(routePlan == nil
                 ? "Für ein Zwischenziel zuerst eine Route aktivieren."
                 : "Ziel und Zwischenziel werden geroutet; ein Wegpunkt bleibt lokal gespeichert.")
        }
        .onAppear {
            ride.activateDailyTracking()
            updateRouteGeometry()
            updateNavigationProgress(at: ride.currentLocationTimestamp)
        }
        .onChange(of: rideMusicControlsEnabled) { _, enabled in
            if !enabled {
                showingMusicControls = false
                showingMusicLibrary = false
            }
        }
        .onChange(of: spokenGuidanceEnabled) { _, enabled in
            if !enabled {
                navigationSpeechController.stop()
                var policy = navigationSpeechPolicy
                policy.reset()
                navigationSpeechPolicy = policy
            }
        }
        .onChange(of: ride.currentLocationTimestamp) { _, timestamp in
            updateNavigationProgress(at: timestamp)
        }
        .onChange(of: routePlan) { previous, next in
            navigationHints.routeChanged(from: previous, to: next)
            updateRouteGeometry()
            resetNavigationProgress()
            updateNavigationProgress(at: ride.currentLocationTimestamp)
        }
    }

    // Drag inside the map-only region, leaving the action rail and
    // navigation controls reachable. Relative coordinates survive rotation.
    @ViewBuilder private func floatingCamera(in geometry: GeometryProxy) -> some View {
        let bounds = geometry.frame(in: .global)
        let size = geometry.size
        let top = max(42, (cockpitFrame?.maxY ?? bounds.minY + 34) - bounds.minY + 8)
        let bottom = max(top, size.height - (navigationHintsVisible ? 232 : 150))
        let usableWidth = max(0, size.width - 92)
        let width = min(240, size.width * 0.51, usableWidth - 12, (bottom - top) * 16 / 9)
        if width >= 100 {
            let height = width * 9 / 16
            let minX = 6 + width / 2
            let maxX = max(minX, usableWidth - 6 - width / 2)
            let minY = top + height / 2
            let maxY = max(minY, bottom - height / 2)
            let x = min(maxX, max(minX, minX + CGFloat(floatingX) * (maxX - minX)))
            let y = min(maxY, max(minY, minY + CGFloat(floatingY) * (maxY - minY)))
            CameraDashboardPreview(
                model: camera,
                remote: camera.remote,
                presentation: .floating,
                onPresentation: { cameraPresentation = $0 },
                openSettings: openCameraFeed
            )
            .frame(width: width, height: height)
            .clipped()
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: CameraCockpitFramesKey.self,
                        value: CameraCockpitFrames(floating: proxy.frame(in: .global))
                    )
                }
            }
            .modifier(CameraPlacementGesture(drag: cameraDrag, onDrop: onCameraDrop))
            .onAppear {
                applyFloatingDrop(bounds: bounds, minX: minX, maxX: maxX, minY: minY, maxY: maxY)
            }
            .onChange(of: pendingFloatingDrop) { _, _ in
                applyFloatingDrop(bounds: bounds, minX: minX, maxX: maxX, minY: minY, maxY: maxY)
            }
            .accessibilityHint("Ziehen zum Verschieben. Antippen zum Andocken.")
            .position(x: x, y: y)
        } else {
            // Fall back to a dock when the viewport is too short.
            Color.clear
                .allowsHitTesting(false)
                .task { if cameraPresentation == .floating { cameraPresentation = .docked } }
        }
    }

    private func applyFloatingDrop(bounds: CGRect, minX: CGFloat, maxX: CGFloat,
                                   minY: CGFloat, maxY: CGFloat) {
        guard let point = pendingFloatingDrop else { return }
        let x = min(maxX, max(minX, point.x - bounds.minX))
        let y = min(maxY, max(minY, point.y - bounds.minY))
        if maxX > minX { floatingX = Double((x - minX) / (maxX - minX)) }
        if maxY > minY { floatingY = Double((y - minY) / (maxY - minY)) }
        pendingFloatingDrop = nil
    }

    @ViewBuilder private var routePlannerLauncher: some View {
        if routePlan != nil {
            Menu {
                if navigationHints.isHidden {
                    Button {
                        withAnimation(.snappy) { navigationHints.show() }
                    } label: {
                        Label("Streckenhinweise anzeigen", systemImage: "chevron.up")
                    }
                } else {
                    Button(action: hideNavigationHints) {
                        Label("Streckenhinweise ausblenden", systemImage: "chevron.down")
                    }
                }
                Button(action: openRoutePlanner) {
                    Label("Neues Ziel planen", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                Divider()
                Button(role: .destructive, action: clearRoute) {
                    Label("Route beenden", systemImage: "xmark.circle")
                }
            } label: {
                routeLauncherLabel
            }
            .buttonStyle(RideHapticPlainButtonStyle())
            .foregroundStyle(Color.green)
            .accessibilityLabel("Aktive Zielroute")
            .accessibilityHint("Streckenhinweise anzeigen, neues Ziel planen oder Route beenden")
        } else {
            Button(action: openRoutePlanner) {
                routeLauncherLabel
            }
            .buttonStyle(RideHapticPlainButtonStyle())
            .foregroundStyle(Color.orange)
            .accessibilityLabel("Zielroute planen")
            .accessibilityHint("Adresse suchen und Fahrradnavigation ab der aktuellen Position starten")
        }
    }

    private var routeLauncherLabel: some View {
        VStack(spacing: 5) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 24, weight: .semibold))
            Text("Ziel")
                .font(.caption2.weight(.bold))
        }
        .frame(width: landscapeDocked ? 44 : 76, height: landscapeDocked ? 42 : 66)
        .modifier(RideGlyphContrast())
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 25, style: .continuous), interactive: true))
        .contentShape(Rectangle())
    }

    private var musicLauncher: some View {
        Button {
            withAnimation(.snappy) { showingMusicControls = true }
        } label: {
            ZStack {
                Image(systemName: "music.note")
                    .font(.system(size: 20, weight: .black))
                    .offset(x: -5, y: 4)
                Image(systemName: "music.note")
                    .font(.system(size: 16, weight: .black))
                    .offset(x: 6, y: -5)
            }
            .frame(width: landscapeDocked ? 44 : 76, height: landscapeDocked ? 42 : 88)
            .modifier(RideGlyphContrast())
            .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 25, style: .continuous), interactive: true))
            .contentShape(Rectangle())
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .foregroundStyle(.orange)
        .accessibilityLabel("Musiksteuerung öffnen")
    }

    private var rideControlButton: some View {
        HStack(spacing: 6) {
            // In portrait the control stays right-aligned; in the docked
            // landscape toolbar the status extends inward from the left.
            if ride.isAutoPaused && !landscapeDocked { autoPauseStatusLabel }
            rideControlMenu
            if ride.isAutoPaused && landscapeDocked { autoPauseStatusLabel }
        }
    }

    private var autoPauseStatusLabel: some View {
        Text("Autopause")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            // This is a status label, not a second button. The menu already
            // exposes the corresponding accessibility value.
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var rideControlMenu: some View {
        Menu {
            Button(action: toggleRidePause) {
                Label(
                    ride.isRecording ? "Pausieren" : (ride.isPaused || ride.recoveryAvailable ? "Fortsetzen" : "Radfahrt starten"),
                    systemImage: ride.isRecording ? "pause.fill" : "play.fill"
                )
            }
            if ride.active && !ride.isDeclaredOutdoorCycling {
                Button(action: ride.startOutdoorCyclingRide) {
                    Label("Radfahrt starten · Tagesaufzeichnung sichern", systemImage: "bicycle")
                }
            }
            Button {
                ride.stop()
            } label: {
                Label("Stoppen und speichern", systemImage: "stop.fill")
            }
            .disabled(!(ride.active || ride.recoveryAvailable))

            if ride.hasUnsavedSession {
                Text("Sicherung ausstehend · App nicht beenden")
            }
            if ride.hasArchiveAwaitingSave {
                Button(action: ride.retryPendingArchive) {
                    Label("Speicherung erneut versuchen", systemImage: "arrow.clockwise")
                }
            }

            if ride.isAutoPauseEnabledForRide {
                Button("Autopause für diese Fahrt deaktivieren") {
                    ride.changeAutoPause(enabled: false, temporarily: true)
                }
                .disabled(!ride.active)
                Button("Autopause dauerhaft deaktivieren") {
                    ride.changeAutoPause(enabled: false)
                }
            } else {
                Button("Autopause aktivieren") {
                    ride.changeAutoPause(enabled: true)
                }
            }

            Divider()

            Button(role: .destructive) {
                confirmingRideReset = true
            } label: {
                Label("Auf 0 setzen", systemImage: "arrow.counterclockwise")
            }
            .disabled(!ride.hasRideData)
        } label: {
            Image(systemName: rideControlIcon)
                .font(.system(size: ride.isAutoPaused ? 15 : 19, weight: .black))
                .frame(width: landscapeDocked ? (ride.isAutoPaused ? 68 : 44) : 76, height: landscapeDocked ? 42 : 88)
                .modifier(RideGlyphContrast())
                .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 25, style: .continuous), interactive: true))
                .overlay(alignment: .topTrailing) {
                    if ride.hasUnsavedSession {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.orange)
                            .padding(3)
                            .background(.regularMaterial, in: Circle())
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .foregroundStyle(.orange)
        .accessibilityLabel("Fahrtsteuerung")
        .accessibilityValue(rideControlAccessibilityValue)
    }

    private var rideControlIcon: String {
        if ride.isManuallyStopped { return "stop.fill" }
        return ride.isRecording ? "pause.fill" : "play.fill"
    }

    private var rideControlAccessibilityValue: String {
        (ride.hasUnsavedSession ? "Sicherung prüfen. " : "") + rideControlBaseAccessibilityValue
    }

    private var rideControlBaseAccessibilityValue: String {
        if ride.isManuallyStopped { return "Fahrt gestoppt" }
        if ride.isAutoPaused { return "Automatisch pausiert" }
        if ride.isPaused { return "Manuell pausiert" }
        if ride.recoveryAvailable { return "Unterbrochene Fahrt gefunden" }
        if ride.isRecording { return "Tagesaufzeichnung läuft" }
        return ride.recordingMode == .manual ? "Bereit für manuelle Aufzeichnung" : "Tagesaufzeichnung wird automatisch aktiviert"
    }

    private func toggleRidePause() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if ride.isRecording {
            ride.pause()
        } else if ride.isPaused {
            ride.resume()
        } else if ride.recoveryAvailable {
            ride.resumeRecoveredRide()
        } else {
            ride.start()
        }
    }

    private func presentMapActions(_ coordinate: CLLocationCoordinate2D) {
        pendingMapCoordinate = coordinate
        showingMapActionDialog = true
    }

    private func usePendingMapCoordinate(
        _ action: (CLLocationCoordinate2D) -> Void
    ) {
        guard let pendingMapCoordinate else { return }
        self.pendingMapCoordinate = nil
        action(pendingMapCoordinate)
    }

    private var visibleFieldCount: Int {
        CockpitConfiguration.normalizedFieldCount(rideCockpitFieldCount)
    }

    private var cameraSlot: Int? {
        (0..<visibleFieldCount).first { fieldBinding(for: $0).wrappedValue == RideDataField.cameraFeed.rawValue }
    }

    private var cockpitSlots: [Int] { Array(0..<visibleFieldCount) }

    private var cameraBlock: CameraCockpitBlock? {
        guard cameraPresentation == .compact, let slot = cameraSlot else { return nil }
        return CameraCockpitGridPolicy.block(slot: slot, fieldCount: visibleFieldCount, requestedSpan: cameraSpan)
    }

    private var cellHeight: CGFloat {
        switch cockpitTextSize {
        case .compact: return 46
        case .medium: return 62
        case .large: return 112
        }
    }

    /// In a half-screen landscape map, a horizontal field strip keeps the
    /// configured font size and count without covering the entire map.
    private var landscapeFieldStrip: some View {
        GeometryReader { geometry in
            let cellWidth = CameraDockLayoutPolicy.stripCellWidth(
                available: geometry.size.width, fieldCount: visibleFieldCount, textSize: cockpitTextSize)
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 4) {
                    ForEach(cockpitSlots, id: \.self) { slot in
                        cockpitFieldMenu(slot: slot)
                            .frame(width: cellWidth, height: cellHeight)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(key: CameraCockpitFramesKey.self,
                                        value: CameraCockpitFrames(slots: [slot: proxy.frame(in: .global)]))
                                }
                            }
                    }
                }
            }
        }
        .frame(height: cellHeight + 4)
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 16))
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }

    private var cockpitOverlay: some View {
        let columns = CameraCockpitGridPolicy.columns(for: visibleFieldCount)
        let rows = visibleFieldCount / columns
        let gap: CGFloat = 4
        let block = cameraBlock
        let height = CGFloat(rows) * cellHeight + CGFloat(rows - 1) * gap
        return GeometryReader { geometry in
            let cellWidth = max(1, (geometry.size.width - CGFloat(columns - 1) * gap) / CGFloat(columns))
            ZStack(alignment: .topLeading) {
                // All original slot drop zones remain addressable, including
                // slots temporarily covered by a larger camera tile.
                ForEach(cockpitSlots, id: \.self) { slot in
                    Color.clear
                        .frame(width: cellWidth, height: cellHeight)
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(key: CameraCockpitFramesKey.self,
                                    value: CameraCockpitFrames(slots: [slot: proxy.frame(in: .global)]))
                            }
                        }
                        .offset(x: CGFloat(slot % columns) * (cellWidth + gap),
                                y: CGFloat(slot / columns) * (cellHeight + gap))
                        .allowsHitTesting(false)
                }
                ForEach(cockpitSlots, id: \.self) { slot in
                    if let block, let cameraSlot, slot == block.anchor {
                        let width = CGFloat(block.width) * cellWidth + CGFloat(block.width - 1) * gap
                        let tileHeight = CGFloat(block.height) * cellHeight + CGFloat(block.height - 1) * gap
                        cockpitFieldMenu(slot: cameraSlot, expandedHeight: tileHeight)
                            .frame(width: width, height: tileHeight)
                            .offset(x: CGFloat(slot % columns) * (cellWidth + gap),
                                    y: CGFloat(slot / columns) * (cellHeight + gap))
                    } else if block?.slots.contains(slot) != true {
                        cockpitFieldMenu(slot: slot)
                            .frame(width: cellWidth, height: cellHeight)
                            .offset(x: CGFloat(slot % columns) * (cellWidth + gap),
                                    y: CGFloat(slot / columns) * (cellHeight + gap))
                    }
                }
            }
        }
        .frame(height: height)
        .padding(.horizontal, 7)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 16))
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }

    private func fallbackField(at slot: Int) -> String {
        if let f = RideDataField(rawValue: cameraFallbackRaw), f != .cameraFeed { return f.rawValue }
        return CockpitConfiguration.defaultFields[slot].rawValue
    }

    private func moveCamera(to slot: Int) {
        guard (0..<visibleFieldCount).contains(slot) else { return }
        if let previous = cameraSlot, previous == slot {
            cameraPresentation = .compact
            return
        }
        let target = fieldBinding(for: slot).wrappedValue
        if let previous = cameraSlot {
            fieldBinding(for: previous).wrappedValue = fallbackField(at: previous)
        }
        cameraFallbackRaw = target == RideDataField.cameraFeed.rawValue ?
            CockpitConfiguration.defaultFields[slot].rawValue : target
        fieldBinding(for: slot).wrappedValue = RideDataField.cameraFeed.rawValue
        cameraPresentation = .compact
    }

    private func resizeCamera(to span: Int) {
        cameraSpan = span
        if visibleFieldCount < span {
            rideCockpitFieldCount = span
        }
    }

    @ViewBuilder private func cockpitFieldMenu(slot: Int, expandedHeight: CGFloat? = nil) -> some View {
        let binding = fieldBinding(for: slot)
        let configured = CockpitConfiguration.field(rawValue: binding.wrappedValue, slot: slot)
        let detached = configured == .cameraFeed && cameraPresentation != .compact
        let field = detached ? CockpitConfiguration.field(rawValue: fallbackField(at: slot), slot: slot) : configured
        if field == .cameraFeed {
            Button {
                if camera.isLive { cameraPresentation = .docked }
                else { openCameraFeed() }
            } label: {
                CameraCockpitCell(model: camera, remote: camera.remote, textSize: cockpitTextSize,
                                  expandedHeight: expandedHeight)
            }
            .buttonStyle(RideHapticPlainButtonStyle())
            .modifier(CameraPlacementGesture(drag: cameraDrag, onDrop: onCameraDrop))
            .contextMenu {
                Menu("Größe im Cockpit") {
                    ForEach([1, 2, 4], id: \.self) { span in
                        Button {
                            resizeCamera(to: span)
                        } label: {
                            Label(span == 1 ? "1 Datenfeld" : "\(span) Datenfelder",
                                  systemImage: cameraSpan == span ? "checkmark" : "rectangle")
                        }
                    }
                }
                if camera.isLive {
                    Button { cameraPresentation = .docked } label: {
                        Label("Oben andocken", systemImage: "rectangle.topthird.inset.filled")
                    }
                    Button { cameraPresentation = .floating } label: {
                        Label("Frei verschieben", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                    }
                }
                if camera.isLive {
                    Menu {
                        CameraOrientationMenuItems(model: camera)
                    } label: {
                        Label("Bildausrichtung", systemImage: "rotate.right")
                    }
                }
                Button(action: openCameraFeed) { Label("Kameraeinstellungen", systemImage: "gearshape") }
                Button { openCockpitPicker(slot) } label: {
                    Label("Datenfeld ändern", systemImage: "list.bullet")
                }
            }
        } else {
            let display = fieldDisplay(field)
            let source = fieldSource(field)
            Button { openCockpitPicker(slot) } label: {
            CockpitFieldCell(
                title: field.title,
                value: display.value,
                unit: display.unit,
                source: source.compactLabel,
                textSize: cockpitTextSize
            )
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .accessibilityLabel(
            "Datenfeld \(slot + 1): \(field.title), \(display.value) \(display.unit), Quelle \(source.accessibilityLabel)"
        )
        .accessibilityHint("Antippen, um den angezeigten Wert zu ändern")
        }
    }

    private func openCockpitPicker(_ slot: Int) {
        withAnimation(.easeOut(duration: 0.16)) { editingCockpitSlot = slot }
    }

    private func closeCockpitPicker() {
        withAnimation(.easeOut(duration: 0.16)) { editingCockpitSlot = nil }
    }

    private func selectedCockpitField(at slot: Int) -> RideDataField {
        let field = CockpitConfiguration.field(rawValue: fieldBinding(for: slot).wrappedValue, slot: slot)
        if field == .cameraFeed && cameraPresentation != .compact {
            return CockpitConfiguration.field(rawValue: fallbackField(at: slot), slot: slot)
        }
        return field
    }

    private func selectCockpitField(_ candidate: RideDataField, slot: Int) {
        guard (0..<visibleFieldCount).contains(slot) else { return }
        let binding = fieldBinding(for: slot)
        let configured = CockpitConfiguration.field(rawValue: binding.wrappedValue, slot: slot)
        if candidate == .cameraFeed {
            moveCamera(to: slot)
        } else if configured == .cameraFeed && cameraPresentation != .compact {
            cameraFallbackRaw = candidate.rawValue
        } else {
            binding.wrappedValue = candidate.rawValue
            if configured == .cameraFeed { cameraFallbackRaw = "" }
        }
    }

    private var cockpitTextSize: CockpitTextSize {
        // The camera layout must never override the rider's selected font size.
        return CockpitConfiguration.textSize(
            rawValue: rideCockpitTextSizeRaw,
            fieldCount: visibleFieldCount
        )
    }

    private func fieldBinding(for slot: Int) -> Binding<String> {
        switch slot {
        case 0: $rideCockpitField0
        case 1: $rideCockpitField1
        case 2: $rideCockpitField2
        case 3: $rideCockpitField3
        case 4: $rideCockpitField4
        case 5: $rideCockpitField5
        case 6: $rideCockpitField6
        default: $rideCockpitField7
        }
    }

    private func fieldDisplay(_ field: RideDataField) -> (value: String, unit: String) {
        switch field {
        case .speed: (String(format: "%.0f", ride.speedKmh), "km/h")
        case .distance: (String(format: "%.2f", ride.distance / 1_000), "km")
        case .averageSpeed: (String(format: "%.0f", ride.averageSpeedKmh), "km/h")
        case .maximumSpeed: (String(format: "%.0f", ride.maximumSpeedKmh), "km/h")
        case .ridingTime: (formatDuration(ride.ridingSeconds), "")
        case .totalTime: (formatDuration(ride.elapsedSeconds), "")
        case .pausedTime: (formatDuration(ride.pausedSeconds), "")
        case .elevation: (String(format: "%.0f", ride.elevation), "m")
        case .grade: (ride.gradePercent.map { String(format: "%+.1f", $0) } ?? "–", "%")
        case .ascent: (String(format: "%.0f", ride.ascent), "m")
        case .descent: (String(format: "%.0f", ride.descent), "m")
        case .heartRate: (sensors.heartRateBpm.map { String($0) } ?? "–", "bpm")
        case .cadence: (sensors.cadenceRpm.map { String(format: "%.0f", $0) } ?? "–", "rpm")
        case .power: (sensors.powerWatts.map { String($0) } ?? "–", "W")
        case .powerBalance: (sensors.pedalBalancePercent.map { String(format: "%.1f", $0) } ?? "–", "%")
        case .temperature: (sensors.temperatureCelsius.map { String(format: "%.1f", $0) } ?? "–", "°C")
        case .sensorBattery: (sensors.batteryPercent.map { String($0) } ?? "–", "%")
        case .calories: (sensors.totalEnergyKcal.map { String($0) } ?? "–", "kcal")
        case .cameraFeed: (camera.isLive ? "LIVE" : "Bitte erst Kamera verbinden", "")
        }
    }

    private func fieldSource(_ field: RideDataField) -> RideMetricSource {
        if field == .grade, ride.gradePercent == nil { return .unavailable }
        switch field.sourceKind {
        case .bluetooth, .ftms:
            return sensors.source(for: field)
        default:
            return .builtIn(field.sourceKind)
        }
    }

    private func fieldSystemImage(_ field: RideDataField) -> String {
        switch field {
        case .speed: "speedometer"
        case .distance: "point.topleft.down.to.point.bottomright.curvepath"
        case .averageSpeed: "gauge.with.dots.needle.33percent"
        case .maximumSpeed: "gauge.with.dots.needle.100percent"
        case .ridingTime: "timer"
        case .totalTime: "clock"
        case .pausedTime: "pause.circle"
        case .elevation: "mountain.2"
        case .grade: "percent"
        case .ascent: "arrow.up.right"
        case .descent: "arrow.down.right"
        case .heartRate: "heart.fill"
        case .cadence: "arrow.triangle.2.circlepath"
        case .power: "bolt.fill"
        case .powerBalance: "arrow.left.arrow.right"
        case .temperature: "thermometer.medium"
        case .sensorBattery: "battery.75percent"
        case .calories: "flame.fill"
        case .cameraFeed: "video"
        }
    }

    private func updateRouteGeometry() {
        cachedRouteCoordinates = routePlan?.points.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        } ?? []
        routeGeometryRevision &+= 1
    }

    private var navigationProgress: NavigationProgress? {
        trackedNavigationProgress
    }

    private var navigationHintsVisible: Bool {
        navigationHints.isVisible(hasRoute: routePlan != nil, hasProgress: navigationProgress != nil)
    }

    private func hideNavigationHints() {
        withAnimation(.snappy) { navigationHints.hide() }
    }

    private func updateNavigationProgress(at timestamp: Date?) {
        guard let timestamp, let routePlan, let coordinate = ride.currentCoordinate else {
            resetNavigationProgress()
            return
        }
        var tracker = routeProgressTracker
        let progress = tracker.observe(
            position: RoutePoint(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            ),
            plan: routePlan,
            at: timestamp
        )
        routeProgressTracker = tracker
        trackedNavigationProgress = progress
        guard let progress else { return }
        var monitor = routeDeviationMonitor
        routeDeviationWarningActive = monitor.observe(
            distanceFromRouteMeters: progress.distanceFromRouteMeters,
            at: timestamp
        )
        routeDeviationMonitor = monitor
        var hapticPolicy = routeWarningHapticPolicy
        let shouldPlayWarningHaptic = hapticPolicy.observe(
            warningActive: routeDeviationWarningActive,
            enabled: deviationHapticsEnabled,
            at: timestamp
        )
        routeWarningHapticPolicy = hapticPolicy
        if shouldPlayWarningHaptic {
            routeWarningHapticTrigger &+= 1
        }
        var speechPolicy = navigationSpeechPolicy
        let speechCue = speechPolicy.observe(
            progress: progress,
            warningActive: routeDeviationWarningActive,
            enabled: spokenGuidanceEnabled,
            at: timestamp
        )
        navigationSpeechPolicy = speechPolicy
        if let speechCue {
            navigationSpeechController.speak(
                speechCue,
                volume: navigationSpeechVolume,
                ducksOtherAudio: navigationSpeechDucksOtherAudio
            )
        }
        if !routeDeviationWarningActive {
            routeRerouteFailed = false
        }
        var reroutePolicy = routeReroutePolicy
        let shouldReroute = reroutePolicy.observe(
            warningActive: routeDeviationWarningActive && automaticReroutingEnabled,
            supportsRerouting: routePlan.supportsAutomaticRerouting,
            requestInFlight: routeRerouteInFlight,
            at: timestamp
        )
        routeReroutePolicy = reroutePolicy
        if shouldReroute {
            requestAutomaticReroute(
                from: RoutePoint(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude
                ),
                afterDistanceAlongRouteMeters: progress.distanceAlongRouteMeters
            )
        }
    }

    private func requestAutomaticReroute(
        from origin: RoutePoint,
        afterDistanceAlongRouteMeters distance: Double
    ) {
        let requestID = UUID()
        routeRerouteRequestID = requestID
        routeRerouteInFlight = true
        routeRerouteFailed = false
        Task { @MainActor in
            let succeeded = await rerouteActiveRoute(origin, distance)
            guard routeRerouteRequestID == requestID else { return }
            routeRerouteRequestID = nil
            routeRerouteInFlight = false
            routeRerouteFailed = !succeeded
        }
    }

    private func resetNavigationProgress() {
        var tracker = routeProgressTracker
        tracker.reset()
        routeProgressTracker = tracker
        trackedNavigationProgress = nil
        var reroutePolicy = routeReroutePolicy
        reroutePolicy.reset()
        routeReroutePolicy = reroutePolicy
        routeRerouteRequestID = nil
        routeRerouteInFlight = false
        routeRerouteFailed = false
        var hapticPolicy = routeWarningHapticPolicy
        hapticPolicy.reset()
        routeWarningHapticPolicy = hapticPolicy
        var speechPolicy = navigationSpeechPolicy
        speechPolicy.reset()
        navigationSpeechPolicy = speechPolicy
        navigationSpeechController.stop()
        resetRouteDeviation()
    }

    private func resetRouteDeviation() {
        var monitor = routeDeviationMonitor
        monitor.reset()
        routeDeviationMonitor = monitor
        routeDeviationWarningActive = false
    }

    private func navigationBanner(_ progress: NavigationProgress) -> some View {
        let isOffRoute = routeDeviationWarningActive
        let instruction = routeRerouteInFlight
            ? "Route wird neu berechnet …"
            : isOffRoute
            ? "Route verlassen · \(formatRouteDistance(progress.distanceFromRouteMeters)) entfernt"
            : (progress.nextManeuver?.instruction ?? "Route bis zum Ziel folgen")
        let maneuverDistance = progress.distanceToNextManeuverMeters.map(formatRouteDistance)
        let remainingTime = progress.remainingTravelTime.map(formatRouteDuration)
        return HStack(spacing: 10) {
            Image(systemName: isOffRoute
                  ? "exclamationmark.triangle.fill"
                  : (progress.nextManeuver?.kind.systemImageName ?? "flag.checkered"))
                .font(.title2.weight(.bold))
                .foregroundStyle(isOffRoute ? .red : .orange)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(instruction)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                HStack(spacing: 7) {
                    if let maneuverDistance, progress.nextManeuver != nil, !isOffRoute {
                        Text("in \(maneuverDistance)")
                    }
                    Text("Rest \(formatRouteDistance(progress.remainingDistanceMeters))")
                    if let remainingTime { Text(remainingTime) }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                if isOffRoute, !routeRerouteInFlight {
                    Text(rerouteStatusText)
                        .font(.caption2)
                        .foregroundStyle(routeRerouteFailed ? .red : .secondary)
                }
            }
            Spacer(minLength: 0)
            hideNavigationHintsButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 14)))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isOffRoute ? Color.red.opacity(0.8) : Color.orange.opacity(0.55))
        )
        .accessibilityElement(children: .contain)
    }

    private var rerouteStatusText: String {
        guard automaticReroutingEnabled else {
            return "Automatische Neuberechnung ist ausgeschaltet"
        }
        guard routePlan?.supportsAutomaticRerouting == true else {
            return "Importierte Route bleibt unverändert"
        }
        return routeRerouteFailed
            ? "Neuberechnung fehlgeschlagen · späterer Versuch folgt"
            : "Neuberechnung startet bei anhaltender Abweichung"
    }

    private var hideNavigationHintsButton: some View {
        Button(action: hideNavigationHints) {
            Image(systemName: "chevron.down")
                .font(.caption.weight(.black))
                .frame(width: 36, height: 36)
                .modifier(RideGlassControl())
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .accessibilityLabel("Streckenhinweise ausblenden")
        .accessibilityHint("Die Route und Navigation bleiben aktiv")
    }

    private func formatRouteDistance(_ meters: Double) -> String {
        meters >= 1_000
            ? String(format: "%.1f km", meters / 1_000)
            : String(format: "%.0f m", meters)
    }

    private func formatRouteDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return minutes >= 60
            ? "\(minutes / 60):\(String(format: "%02d", minutes % 60)) Std"
            : "\(minutes) Min"
    }

}

/// A stable local SwiftUI scroll view, not a transient UIKit Menu or a
/// separate sheet. Its identity and options are independent of live metrics.
private struct CockpitFieldPicker: View {
    let slot: Int
    let selected: RideDataField
    let systemImage: (RideDataField) -> String
    let onSelect: (RideDataField) -> Void
    let close: () -> Void

    private let fields = [RideDataField.cameraFeed] + RideDataField.allCases.filter { $0 != .cameraFeed }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Datenfeld \(slot + 1)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Auswahl schließen")
            }
            .padding(.leading, 16)
            .padding(.trailing, 5)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(fields) { field in
                        Button { onSelect(field) } label: {
                            HStack(spacing: 13) {
                                Image(systemName: systemImage(field))
                                    .foregroundStyle(.orange)
                                    .frame(width: 25)
                                Text(field.title)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 4)
                                if selected == field {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.orange)
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected == field ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.20), lineWidth: 0.8))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 7)
        .accessibilityElement(children: .contain)
    }
}

private struct CockpitFieldCell: View {
    let title: String
    let value: String
    let unit: String
    let source: String
    let textSize: CockpitTextSize

    private var titleSize: CGFloat {
        switch textSize {
        case .compact: 8
        case .medium: 10
        case .large: 16
        }
    }

    private var valueSize: CGFloat {
        switch textSize {
        case .compact: 15
        case .medium: 23
        case .large: 72
        }
    }

    private var cellHeight: CGFloat {
        switch textSize {
        case .compact: 46
        case .medium: 62
        case .large: 112
        }
    }

    var body: some View {
        VStack(spacing: textSize == .compact ? 1 : 2) {
            Text(unit.isEmpty ? title : "\(title) (\(unit))")
                .font(.system(size: titleSize, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            numericValue
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: cellHeight, maxHeight: cellHeight)
        .background(.clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.16), lineWidth: 0.75))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }

    private var numericValue: some View {
        Text(value)
            .font(.system(size: valueSize, weight: .bold, design: .default))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(1)
            .modifier(RideGlyphContrast())
    }

}

private struct SensorValue: View {
    let title: String
    let value: String
    var source: String? = nil

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let source {
                Text(source)
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TrainerControlPanel: View {
    @ObservedObject var sensors: SensorHub
    @ObservedObject private var proAccess = ProAccessStore.shared
    @State private var showingProHint = false
    @State private var resistanceTarget = 0.0
    @State private var powerTarget = 150.0
    @State private var gradeTarget = 0.0

    var body: some View {
        Section("Trainer / FTMS-Steuerung") {
            HStack {
                Text("Trainersteuerung")
                Spacer()
                ProFeatureBadge(feature: .indoorTraining)
            }
            if sensors.trainerStopGate.state == .manualRequired {
                Text("Stopp des bisherigen Trainers nicht bestätigt. Trainer manuell sicher anhalten. Bluetooth ersetzt keinen physischen Stopp.")
                    .font(.caption)
                    .foregroundStyle(.red)
                Button("Manuell angehalten – neu verbinden") { sensors.reconnectTrainerAfterManualStop() }
                    .disabled(!sensors.trainerCanReconnectAfterFault)
                Button("Manuellen Stopp bestätigen") { sensors.acknowledgeManualTrainerStop() }
                    .disabled(!sensors.trainerCanAcknowledgeManualStop)
            }
            if !sensors.trainerProtocolDiagnostics.isEmpty {
                DisclosureGroup("FTMS-Diagnose") {
                    Text(sensors.trainerProtocolDiagnostics.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            if sensors.trainerDeviceID == nil {
                Text("FTMS-Trainer verbinden und darunter „Als Trainer steuern“ wählen.")
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(sensors.trainerName ?? "FTMS-Trainer")
                            .font(.headline)
                        Text(sensors.trainerControlStatus)
                            .font(.caption)
                            .foregroundStyle(sensors.trainerHasControl ? .orange : .secondary)
                    }
                    Spacer()
                    if sensors.trainerCommandInFlight { ProgressView() }
                }

                Button("Steuerung anfordern") { performProAction { sensors.requestTrainerControl() } }
                    .buttonStyle(RideGlassButtonStyle())
                    .tint(proAccess.hasPro ? .orange : .green.opacity(0.45))
                    .disabled(!sensors.trainerCanRequestControl)

                HStack(spacing: 12) {
                    Button(sensors.trainerIsRunning ? "Läuft" : "Start") { performProAction { sensors.startTrainer() } }
                        .buttonStyle(RideGlassButtonStyle())
                        .tint(.green)
                        .disabled(!sensors.trainerCanStart || sensors.trainerIsRunning)
                    Button("Pause") { sensors.pauseTrainer() }
                        .buttonStyle(RideGlassButtonStyle())
                        .disabled(!controlsReady || !sensors.trainerIsRunning)
                    Button("STOPP") { sensors.emergencyStopTrainer() }
                        .buttonStyle(RideGlassButtonStyle())
                        .tint(.red)
                }
                .controlSize(.large)

                if sensors.trainerCapabilities.resistance,
                   let range = sensors.trainerResistanceRange {
                    targetControl(
                        title: "Widerstand",
                        value: resistanceTarget,
                        unit: "",
                        decrement: { resistanceTarget = adjusted(resistanceTarget, range: range, direction: -1) },
                        increment: { resistanceTarget = adjusted(resistanceTarget, range: range, direction: 1) },
                        apply: { sensors.setTrainerResistance(resistanceTarget) }
                    )
                }

                if sensors.trainerCapabilities.power,
                   let range = sensors.trainerPowerControlRange {
                    targetControl(
                        title: "ERG-Leistung",
                        value: powerTarget,
                        unit: "W",
                        decrement: { powerTarget = adjusted(powerTarget, range: range, direction: -1) },
                        increment: { powerTarget = adjusted(powerTarget, range: range, direction: 1) },
                        apply: { sensors.setTrainerPower(Int(powerTarget.rounded())) }
                    )
                }

                if let range = safeGradeRange {
                    targetControl(
                        title: sensors.trainerCapabilities.indoorBikeSimulation ? "Simulierte Steigung" : "Steigung",
                        value: gradeTarget,
                        unit: "%",
                        decrement: { gradeTarget = adjusted(gradeTarget, range: range, direction: -1) },
                        increment: { gradeTarget = adjusted(gradeTarget, range: range, direction: 1) },
                        apply: { sensors.setTrainerGrade(gradeTarget) }
                    )
                }

                Text("Zielwerte beachten den gemeldeten Bereich und bekannte Modellgrenzen. Bestätigt wird der tatsächlich gesendete Wert.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: synchronizeTargets)
        .onChange(of: sensors.trainerDeviceID) { _, _ in synchronizeTargets() }
        .onChange(of: sensors.trainerResistanceRange) { _, _ in synchronizeTargets() }
        .onChange(of: sensors.trainerPowerControlRange) { _, _ in synchronizeTargets() }
        .onChange(of: sensors.trainerGradeControlRange) { _, _ in synchronizeTargets() }
        .popover(isPresented: $showingProHint) {
            Text("Diese Funktion ist nur für Pro.")
                .font(.callout)
                .padding()
                .presentationCompactAdaptation(.popover)
        }
    }

    private func performProAction(_ action: () -> Void) {
        guard proAccess.allows(.indoorTraining) else {
            showingProHint = true
            return
        }
        action()
    }

    private var controlsReady: Bool {
        sensors.trainerOrdinaryControlsReady
    }

    private var safeGradeRange: FTMSValueRange? {
        sensors.trainerGradeControlRange
    }

    @ViewBuilder
    private func targetControl(
        title: String,
        value: Double,
        unit: String,
        decrement: @escaping () -> Void,
        increment: @escaping () -> Void,
        apply: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: unit == "W" ? "%.0f %@" : "%.1f %@", value, unit))
                    .font(.headline.monospacedDigit())
            }
            HStack(spacing: 12) {
                Button(action: decrement) { Image(systemName: "minus").frame(minWidth: 42, minHeight: 42) }
                    .buttonStyle(RideGlassButtonStyle())
                Button(action: increment) { Image(systemName: "plus").frame(minWidth: 42, minHeight: 42) }
                    .buttonStyle(RideGlassButtonStyle())
                Button("Übernehmen") { performProAction(apply) }
                    .buttonStyle(RideGlassButtonStyle())
                    .tint(proAccess.hasPro ? .orange : .green.opacity(0.45))
                    .frame(minHeight: 52)
                    .disabled(!controlsReady)
            }
        }
        .padding(.vertical, 4)
    }

    private func adjusted(_ value: Double, range: FTMSValueRange, direction: Double) -> Double {
        let current = (try? TrainerTargetLimitPolicy.target(value, range: range)) ?? range.minimum
        let step = range.increment > 0 ? range.increment : 1
        return (try? TrainerTargetLimitPolicy.target(current + direction * step, range: range)) ?? current
    }

    private func synchronizeTargets() {
        if let range = sensors.trainerResistanceRange {
            let candidate = sensors.trainerTargetResistance ?? sensors.resistanceLevel ?? max(0, range.minimum)
            resistanceTarget = (try? TrainerTargetLimitPolicy.target(candidate, range: range)) ?? range.minimum
        }
        if let range = sensors.trainerPowerControlRange {
            let candidate = Double(sensors.trainerTargetPower ?? sensors.powerWatts ?? 150)
            powerTarget = (try? TrainerTargetLimitPolicy.target(candidate, range: range)) ?? range.minimum
        }
        if let range = safeGradeRange {
            gradeTarget = (try? TrainerTargetLimitPolicy.target(sensors.trainerTargetGrade ?? 0, range: range)) ?? range.minimum
        }
    }
}

struct SensorDeviceRow: View {
    let device: SensorDeviceSnapshot
    let isSelectedTrainer: Bool
    let toggleConnection: () -> Void
    let selectTrainer: () -> Void
    let assignClick: (ClickControllerSide) -> Void
    let forgetDevice: () -> Void
    var isConnectionRequested: Bool? = nil
    var isForgotten = false
    var isForgetting = false

    private var values: String {
        var parts: [String] = []
        if let heartRate = device.heartRateBpm { parts.append("\(heartRate) bpm") }
        if let cadence = device.cadenceRpm { parts.append(String(format: "%.0f rpm", cadence)) }
        if let power = device.powerWatts { parts.append("\(power) W") }
        if let balance = device.pedalBalancePercent { parts.append(String(format: "Balance %.1f%%", balance)) }
        if let speed = device.speedKmh { parts.append(String(format: "%.1f km/h", speed)) }
        if let temperature = device.temperatureCelsius { parts.append(String(format: "%.1f °C", temperature)) }
        if let battery = device.batteryPercent { parts.append("Akku \(battery)%") }
        if let totalEnergy = device.totalEnergyKcal { parts.append("\(totalEnergy) kcal") }
        if let firmware = device.firmware { parts.append("FW \(firmware)") }
        if let hardware = device.hardware { parts.append("HW \(hardware)") }
        return parts.isEmpty ? "Noch keine Messwerte" : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.headline)
                    Text(device.services.isEmpty ? "Dienste nach Verbindung" : device.services.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button((isConnectionRequested ?? device.isConnected) ? "Trennen" : "Verbinden", action: toggleConnection)
                    .buttonStyle(RideGlassButtonStyle())
                    .tint((isConnectionRequested ?? device.isConnected) ? .red : .orange)
                    .disabled(isForgetting)
            }
            Text(values)
                .font(.caption.monospacedDigit())
            if device.canControlFTMS, let model = device.model, !model.isEmpty {
                Text("Gemeldetes Gerätemodell: \(model)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if device.isClick {
                HStack(spacing: 8) {
                    Text("Click \(device.clickSide ?? "ohne Seite") · \(device.clickPhase ?? "Gefunden")")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("Links") { assignClick(.left) }
                        .buttonStyle(RideGlassButtonStyle())
                        .tint(device.clickSide == ClickControllerSide.left.label ? .orange : .gray)
                        .disabled(isForgotten || isForgetting)
                    Button("Rechts") { assignClick(.right) }
                        .buttonStyle(RideGlassButtonStyle())
                        .tint(device.clickSide == ClickControllerSide.right.label ? .orange : .gray)
                        .disabled(isForgotten || isForgetting)
                }
                if let lastButton = device.clickLastButton {
                    Text("Letzte Eingabe: \(lastButton)")
                        .font(.caption.monospaced())
                }
                if let diagnostics = device.clickDiagnostics {
                    DisclosureGroup("Empfangsdiagnose") {
                        Text(diagnostics)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                }
                if let issue = device.clickIssue {
                    Text(issue)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if device.canControlFTMS {
                Button(isSelectedTrainer ? "Aktiver Trainer" : "Als Trainer steuern", action: selectTrainer)
                    .buttonStyle(RideGlassButtonStyle())
                    .tint(.orange)
                    .disabled(isSelectedTrainer || isForgotten || isForgetting)
            }
            Button("Gerät vergessen", role: .destructive, action: forgetDevice)
                .buttonStyle(RideGlassButtonStyle())
                .tint(.red)
                .disabled(isForgotten || isForgetting)
            if isForgetting {
                Text("Trainer wird vor dem Vergessen angehalten")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if isForgotten {
                Text("Automatisches Verbinden deaktiviert")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text(device.connectionState)
                Spacer()
                Text("\(device.rssi) dBm")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

private func formatDuration(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    let minutes = (seconds % 3_600) / 60
    let remainingSeconds = seconds % 60
    return String(format: "%02d:%02d:%02d", hours, minutes, remainingSeconds)
}

struct SettingsView: View {
    @ObservedObject private var proAccess = ProAccessStore.shared
    @ObservedObject var ride: RideTracker
    @ObservedObject var bikeProfiles: BikeProfileManager
    @ObservedObject var sensors: SensorHub
    @Binding var mapMarkers: [SavedMapMarker]
    @Binding var activeRoute: RideRoutePlan?
    let hasActiveRoute: Bool
    let planRoute: () -> Void
    let importRoute: () -> Void
    let clearRoute: () -> Void
    let openCameraSync: () -> Void
    let openCameraFeed: () -> Void
    let renameWaypoint: (UUID, String) throws -> Void
    let deleteWaypoint: (UUID) throws -> Void
    let replaceIntermediatePoints: ([RoutePoint]) async throws -> Void
    @AppStorage("rideMapLayer") private var rideMapLayerRaw = RideMapLayer.appleStandard.rawValue
    @AppStorage("rideMapZoomMeters") private var rideMapZoomMeters = 1_500.0
    @AppStorage("rideMapAutoZoom") private var rideMapAutoZoom = true
    @AppStorage("rideMapIntelligentZoom") private var intelligentZoom = false
    @AppStorage("rideMapHeadingUp") private var rideMapHeadingUp = true
    @AppStorage("rideMap3DEnabled") private var rideMap3DEnabled = true
    @AppStorage("rideMapTiltDegrees") private var rideMapTiltDegrees = 30.0
    @AppStorage("rideMapTrafficEnabled") private var rideMapTrafficEnabled = false
    @AppStorage("rideMapStickToRoute") private var rideMapStickToRoute = false
    @AppStorage("rideRoutingProvider") private var rideRoutingProviderRaw = RoutingProviderKind.osmValhalla.rawValue
    @AppStorage("rideRoutingProfile") private var rideRoutingProfileRaw = BicycleRoutingProfile.preferCycleways.rawValue
    @AppStorage("valhallaEndpoint") private var valhallaEndpoint = ValhallaEndpointPolicy.publicTestEndpoint
    @AppStorage("navigationAutomaticReroutingEnabled") private var automaticReroutingEnabled = true
    @AppStorage("navigationDeviationHapticsEnabled") private var deviationHapticsEnabled = true
    @AppStorage("navigationSpokenGuidanceEnabled") private var spokenGuidanceEnabled = false
    @AppStorage("navigationSpeechVolume") private var navigationSpeechVolume = 0.8
    @AppStorage("navigationSpeechDucksOtherAudio") private var navigationSpeechDucksOtherAudio = false
    @AppStorage("outdoorRecordingMode") private var outdoorRecordingMode = OutdoorRecordingMode.automatic.rawValue
    @AppStorage("rideAutoPauseEnabled") private var rideAutoPauseEnabled = true
    @AppStorage("rideAutoPauseSpeedKmh") private var rideAutoPauseSpeedKmh = 2.5
    @AppStorage("rideAutoPauseDelaySeconds") private var rideAutoPauseDelaySeconds = 10.0
    @AppStorage("rideMusicControlsEnabled") private var rideMusicControlsEnabled = false
    @AppStorage("rideCockpitFieldCount") private var rideCockpitFieldCount = 6
    @AppStorage("rideCockpitTextSizeV2") private var rideCockpitTextSizeRaw = "large"
    @AppStorage("rideKeepDisplayAwake") private var rideKeepDisplayAwake = true

    private let zoomPresets: [(String, Double)] = [
        ("Nah", 500),
        ("Fahrt", 1_500),
        ("Voraus", 3_000),
        ("Übersicht", 8_000)
    ]

    var body: some View {
        List {
            Section {
                NavigationLink {
                    BetaAccessPanel()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Pro Account").font(.headline)
                            Text(proAccess.accountStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: proAccess.hasPro ? "checkmark.circle.fill" : "star.circle")
                            .font(.title3)
                            .foregroundStyle(proAccess.hasPro ? Color.green : Color.green.opacity(0.45))
                            .frame(width: 28)
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("Fahrt") {
                settingsLink(
                    title: "Fahrrad & Aufzeichnung",
                    subtitle: "Profile, Radumfang und Auto-Pause",
                    systemImage: "bicycle"
                ) { bikeAndRecordingSettings }
                settingsLink(
                    title: "Cockpit",
                    subtitle: "Datenfelder, Schriftgröße und Display",
                    systemImage: "rectangle.grid.2x2"
                ) { cockpitSettings }
                settingsLink(
                    title: "Karte & Navigation",
                    subtitle: "Kartenstil, Zoom, 3D und Führung",
                    systemImage: "map.fill"
                ) { mapAndNavigationSettings }
            }

            Section("Fahrten & Inhalte") {
                Button(action: openCameraFeed) {
                    HStack(spacing: 12) {
                        Image(systemName: "video.fill").foregroundStyle(.orange).frame(width: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Actioncam & Rückblick").font(.headline)
                            Text("Livebild, Bluetooth, WLAN und Aufnahme").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(RideHapticPlainButtonStyle())
                settingsLink(
                    title: "Historie & Statistik",
                    subtitle: "Fahrten, Auswertung und Rekorde",
                    systemImage: "chart.bar.xaxis"
                ) { historySettings }
                settingsLink(
                    title: "Apple Health sichern",
                    subtitle: "Outdoor-Radfahrten automatisch übertragen",
                    systemImage: "heart.text.square"
                ) { HealthExportSettingsView() }
                settingsLink(
                    title: "Strecken & Dateien",
                    subtitle: "Ziele, Wegpunkte, Import, Export und Kamera",
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath"
                ) { routesAndFilesSettings }
                settingsLink(
                    title: "Musik",
                    subtitle: "Apple Music und Dateien/iCloud",
                    systemImage: "music.note.list"
                ) { musicSettings }
            }

            Section("Kartenspeicher") {
                NavigationLink {
                    OSMCacheSettingsView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "map.fill")
                            .foregroundStyle(.orange).frame(width: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Lokale OSM-Datenbank").font(.headline)
                            Text("Kartendaten behalten · maximal 500 MB")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("App") {
                settingsLink(
                    title: "Über BikeXercise",
                    subtitle: "Version und ausführliches Changelog",
                    systemImage: "info.circle"
                ) { aboutSettings }
            }
        }
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            rideCockpitFieldCount = CockpitConfiguration.normalizedFieldCount(
                rideCockpitFieldCount
            )
            rideCockpitTextSizeRaw = CockpitConfiguration.textSize(
                rawValue: rideCockpitTextSizeRaw,
                fieldCount: rideCockpitFieldCount
            ).rawValue
        }
         .onChange(of: rideCockpitFieldCount) { _, _ in
            // Preserve the explicitly chosen font size when changing field count.
        }
    }

    private func settingsLink<Destination: View>(
        title: String,
        subtitle: String,
        systemImage: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .frame(width: 28)
            }
            .padding(.vertical, 4)
        }
    }

    private var bikeAndRecordingSettings: some View {
        Form {
            Section("Fahrer") {
                NavigationLink {
                    RiderProfileView()
                } label: {
                    Label("Fahrerprofil", systemImage: "person.crop.circle")
                }
                NavigationLink {
                    VitalSignsView(sensors: sensors)
                } label: {
                    Label("Puls und Blutsauerstoff", systemImage: "heart.text.square")
                }
            }
            Section("Fahrräder") {
                NavigationLink {
                    BikeProfilesView(manager: bikeProfiles, sensors: sensors)
                } label: {
                    HStack(spacing: 12) {
                        if let active = bikeProfiles.activeProfile {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(active.name).font(.headline)
                                Text(active.kind.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Image(systemName: "bicycle")
                                .font(.title2)
                                .foregroundStyle(.orange)
                            Text("Fahrradprofile anlegen")
                        }
                    }
                }
                if let active = bikeProfiles.activeProfile {
                    LabeledContent(
                        "Abroll-Durchmesser",
                        value: String(format: "%.0f mm", active.wheelDiameterMillimeters)
                    )
                    LabeledContent(
                        "Sensor-Radumfang",
                        value: String(format: "%.0f mm", active.wheelCircumferenceMillimeters)
                    )
                }
                Text("Das aktive Profil bestimmt den Radumfang für gekoppelte Geschwindigkeits- und Kadenzsensoren.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Aufzeichnung") {
                Picker("Aufzeichnungsmodus", selection: $outdoorRecordingMode) {
                    Text("Automatisch").tag(OutdoorRecordingMode.automatic.rawValue)
                    Text("Manuell").tag(OutdoorRecordingMode.manual.rawValue)
                }
                .onChange(of: outdoorRecordingMode) { _, _ in ride.recordingModeDidChange() }
                Toggle("Auto-Pause", isOn: $rideAutoPauseEnabled)
                    .onChange(of: rideAutoPauseEnabled) { _, _ in ride.autoPausePreferencesDidChange() }
                if rideAutoPauseEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent(
                            "Pause unter",
                            value: String(format: "%.1f km/h", rideAutoPauseSpeedKmh)
                        )
                        RideGlassSlider(value: $rideAutoPauseSpeedKmh, in: 1...8, step: 0.5)
                            .onChange(of: rideAutoPauseSpeedKmh) { _, _ in ride.autoPausePreferencesDidChange() }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Verzögerung", value: "\(Int(rideAutoPauseDelaySeconds)) s")
                        RideGlassSlider(value: $rideAutoPauseDelaySeconds, in: 3...30, step: 1)
                            .onChange(of: rideAutoPauseDelaySeconds) { _, _ in ride.autoPausePreferencesDidChange() }
                    }
                    Text("Stoppt die Fahrzeit erst nach anhaltendem Stillstand. Bewegung setzt die automatische Tagesfahrt selbstständig fort.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DisclosureGroup("GPS-Diagnose (lokal)") {
                        LabeledContent("Aufzeichnung", value: ride.isRecording ? "Läuft" : (ride.isPaused ? "Pausiert" : "Inaktiv"))
                        LabeledContent("Funktion für diese Fahrt", value: ride.isAutoPauseEnabledForRide ? "Ein" : "Aus")
                        LabeledContent("Grund", value: ride.autoPauseDiagnosticReason)
                        LabeledContent("Nachgewiesene Stillstandsdauer", value: String(format: "%.1f s", ride.autoPauseDiagnostic.stationarySeconds))
                        if let age = ride.autoPauseDiagnostic.fixAge {
                            LabeledContent("Alter GPS-Messung", value: String(format: "%.1f s", age))
                        }
                        if let accuracy = ride.autoPauseDiagnostic.horizontalAccuracy {
                            LabeledContent("Positionsgenauigkeit", value: String(format: "%.1f m", accuracy))
                        }
                        if let accuracy = ride.autoPauseDiagnostic.speedAccuracy {
                            LabeledContent("Geschwindigkeitsgenauigkeit", value: String(format: "%.2f m/s", accuracy))
                        }
                        Text("Keine Koordinaten oder Diagnosewerte werden exportiert. Bei fehlendem GPS bleibt die Bewegung unbekannt.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(outdoorRecordingMode == OutdoorRecordingMode.manual.rawValue
                     ? "Nur Fahrt starten beginnt eine neue Aufzeichnung. Navigation und Live-Position bleiben verfügbar. Laufende Fahrten bleiben beim Moduswechsel erhalten."
                     : "Die Tagesfahrt wird automatisch fortgeführt und lokal gesichert. Nach einem manuellen Stopp startet sie frühestens am nächsten Tag erneut.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Fahrrad & Aufzeichnung")
    }

    private var cockpitSettings: some View {
        Form {
            Section("Datenfelder") {
                Picker("Anzahl", selection: $rideCockpitFieldCount) {
                    ForEach(CockpitConfiguration.allowedFieldCounts, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Schriftgröße", selection: $rideCockpitTextSizeRaw) {
                    ForEach(CockpitTextSize.allCases) { size in
                        Text(size.title).tag(size.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                Text("Deine gewählte Schriftgröße bleibt bei jeder Kameraposition und Feldanzahl erhalten. Jedes Feld bleibt im Outdoor-Hauptbild antippbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Display") {
                Toggle(
                    "Während einer aktiven Fahrt wachhalten",
                    isOn: $rideKeepDisplayAwake
                )
                Text("Nur bei einer laufenden oder pausierten Fahrt und solange BikeXercise im Vordergrund ist. Nach Stopp oder im Hintergrund gilt wieder die iPhone-Auto-Sperre.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Cockpit")
    }

    private var mapLayerResolution: RideMapProviderResolution {
        RideMapProviderPolicy.resolve(requestedRawValue: rideMapLayerRaw)
    }

    private var mapLayerSelection: Binding<String> {
        Binding(get: { mapLayerResolution.effective.rawValue },
                set: { rideMapLayerRaw = $0 })
    }

    private var mapAndNavigationSettings: some View {
        Form {
            Section("Kartendarstellung") {
                Picker("Standardkarte", selection: mapLayerSelection) {
                    ForEach(RideMapLayer.availableLayers) { layer in
                        Label(layer.title, systemImage: layer.systemImage).tag(layer.rawValue)
                    }
                }
                if let notice = mapLayerResolution.substitutionNotice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                }
                Text("Diese Karte erscheint standardmäßig im Fahrtcockpit. Beim Übernehmen einer neuen Route fragt die App nochmals nach der sichtbaren Karte.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Zoomverhalten", selection: Binding<Int>(get: { !rideMapAutoZoom ? 0 : (intelligentZoom ? 2 : 1) }, set: { mode in intelligentZoom = mode == 2; rideMapAutoZoom = mode != 0 })) {
                    Text("Manuell").tag(0)
                    Text("Automatisch").tag(1)
                    Text("Intelligent").tag(2)
                }
                Text("Automatisch passt den Zoom ans Fahrradtempo an. Intelligent nutzt zusätzlich die iPhone-Bewegungserkennung für Autofahrten. Plus und Minus wechseln dauerhaft zum manuellen Zoom. Automatik kann hier erneut aktiviert werden.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Fahrtrichtung oben und Vorausblick", isOn: $rideMapHeadingUp)
                Toggle("Geneigte 3D-Ansicht", isOn: $rideMap3DEnabled)
                if rideMap3DEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("3D-Neigung", value: "\(Int(rideMapTiltDegrees))°")
                        RideGlassSlider(value: $rideMapTiltDegrees, in: 0...30, step: 5)
                    }
                }
                Toggle("Verkehr auf Apple-Karten", isOn: $rideMapTrafficEnabled)
                Text("Apple-Verkehr gilt nur für Apple Karte, Satellit und Hybrid.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("An geplante Straße kleben", isOn: $rideMapStickToRoute)
                Text(rideMapStickToRoute
                     ? "Nur der sichtbare Pfeil wird bis 50 m an die aktive Route gelegt; Roh-GPS und Aufzeichnung bleiben unverändert."
                     : "Roh-GPS bleibt sichtbar und wird nicht auf eine Nachbarstraße verschoben.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Routenberechnung") {
                Picker("Standard-Routing", selection: $rideRoutingProviderRaw) {
                    ForEach(RoutingProviderKind.allCases) { provider in
                        Label(provider.title, systemImage: provider.systemImage)
                            .tag(provider.rawValue)
                    }
                }
                if selectedRoutingProvider == .osmValhalla {
                    Picker("Fahrradprofil", selection: $rideRoutingProfileRaw) {
                        ForEach(BicycleRoutingProfile.allCases) { profile in
                            Text(profile.title).tag(profile.rawValue)
                        }
                    }
                    Text(selectedRoutingProfile.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Valhalla-HTTPS-Endpunkt", text: $valhallaEndpoint)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.caption.monospaced())
                    Label(
                        isValhallaEndpointValid
                            ? "Routingserver-Adresse ist formal gültig."
                            : "Ungültige Adresse – erforderlich ist HTTPS ohne Zugangsdaten oder Abfrageparameter.",
                        systemImage: isValhallaEndpointValid
                            ? "checkmark.shield.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(isValhallaEndpointValid ? Color.green : Color.orange)
                    Button("Öffentlichen Testserver wiederherstellen") {
                        valhallaEndpoint = ValhallaEndpointPolicy.publicTestEndpoint
                    }
                    Text("Der voreingestellte FOSSGIS-Valhalla-Dienst ist ein öffentlicher, begrenzter Testdienst ohne Verfügbarkeitsgarantie. Anfragen werden nur durch eine Routenaktion ausgelöst, gekennzeichnet, gedrosselt und eine Stunde lokal zwischengespeichert. Für einen öffentlichen Produktivbetrieb ist ein eigener oder beauftragter Valhalla-Dienst erforderlich.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Apple berechnet eine allgemeine Fahrradroute, bietet aber keine Regler für Radweganteil, Hauptstraßen, Untergrund oder Fahrradtyp.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Die gewählte Kartenansicht bestimmt nicht den Routingmotor. OSM- und CyclOSM-Kacheln allein berechnen keine Route.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Zoom") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(zoomPresets, id: \.0) { preset in
                            Button {
                                rideMapZoomMeters = preset.1
                            } label: {
                                VStack(spacing: 2) {
                                    Text(preset.0).font(.subheadline.weight(.bold))
                                    Text(preset.1 >= 1_000
                                         ? String(format: "%.1f km", preset.1 / 1_000)
                                         : String(format: "%.0f m", preset.1))
                                        .font(.caption.monospacedDigit())
                                }
                                .frame(minWidth: 82, minHeight: 52)
                            }
                            .buttonStyle(RideGlassButtonStyle())
                            .tint(abs(rideMapZoomMeters - preset.1) < 1 ? .orange : .secondary)
                        }
                    }
                }
                LabeledContent(
                    "Standard-Zoom",
                    value: String(format: "%.2f km", rideMapZoomMeters / 1_000)
                )
                RideGlassSlider(value: $rideMapZoomMeters, in: 250...10_000, step: 250)
            }
            Section("Routenführung") {
                Toggle("Bei Abweichung neu berechnen", isOn: $automaticReroutingEnabled)
                Text("MapKit erhält noch nicht erreichte Zwischenziele. Importierte GPX-Routen und die alte Route bei einem Fehler bleiben unverändert.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Haptische Abweichungswarnung", isOn: $deviationHapticsEnabled)
                Toggle("Sprachansagen", isOn: $spokenGuidanceEnabled)
                if spokenGuidanceEnabled {
                    LabeledContent(
                        "Ansagelautstärke",
                        value: "\(Int(navigationSpeechVolume * 100)) %"
                    )
                    RideGlassSlider(value: $navigationSpeechVolume, in: 0.1...1, step: 0.1)
                    Toggle(
                        "Andere Audiowiedergabe während Ansagen absenken",
                        isOn: $navigationSpeechDucksOtherAudio
                    )
                }
                Text("Ziel- und Zwischenzielmarker einer Apple-Route können direkt auf der Karte gehalten und verschoben werden; danach wird die gesamte Route neu berechnet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if RideMapLayer.openCycleMapKey == nil {
                Section {
                    Text("OpenCycleMap erscheint erst mit gültigem Thunderforest-Schlüssel. Apple, OSM und CyclOSM sind direkt wählbar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Karte & Navigation")
    }

    private var historySettings: some View {
        Form {
            Section("Auswertung") {
                NavigationLink {
                    RideStatisticsView(ride: ride)
                } label: {
                    Label("Statistik & Rekorde", systemImage: "chart.bar.xaxis")
                }
                NavigationLink {
                    RideHistoryView(ride: ride)
                } label: {
                    Label("Tagesfahrten", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Text("\(ride.rideHistory.count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let latest = ride.rideHistory.first {
                    LabeledContent(
                        "Letzte Tagesfahrt",
                        value: String(format: "%.1f km", latest.distanceMeters / 1_000)
                    )
                }
            }
        }
        .navigationTitle("Historie & Statistik")
    }

    private var routesAndFilesSettings: some View {
        Form {
            Section("Aktive Route") {
                if let route = activeRoute, !route.intermediatePoints.isEmpty {
                    NavigationLink {
                        IntermediateRouteManagerView(
                            routePlan: $activeRoute,
                            onReplace: replaceIntermediatePoints
                        )
                    } label: {
                        Label("Zwischenziele verwalten", systemImage: "arrow.up.arrow.down.circle")
                        Spacer()
                        Text("\(route.intermediatePoints.count)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Button(action: planRoute) {
                    Label("Zielroute planen", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                if hasActiveRoute {
                    Button(role: .destructive, action: clearRoute) {
                        Label("Navigation beenden", systemImage: "xmark.circle")
                    }
                }
            }
            Section("Wegpunkte") {
                NavigationLink {
                    WaypointManagerView(
                        markers: $mapMarkers,
                        onRename: renameWaypoint,
                        onDelete: deleteWaypoint
                    )
                } label: {
                    Label("Wegpunkte verwalten", systemImage: "mappin.and.ellipse")
                    Spacer()
                    Text("\(mapMarkers.filter { $0.kind == .waypoint }.count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Section("Import & Export") {
                Button(action: importRoute) {
                    Label("GPX, TCX, FIT oder CSV importieren", systemImage: "square.and.arrow.down")
                }
                Button {
                    ride.prepareDailyExport()
                } label: {
                    Label("Tages-GPX vorbereiten", systemImage: "doc.badge.gearshape")
                }
                if let url = ride.exportURL {
                    ShareLink(item: url) {
                        Label("Tages-GPX teilen", systemImage: "square.and.arrow.up")
                    }
                }
                Text(ride.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if ride.hasUnsavedSession {
                    Label("Sicherung ausstehend · App nicht beenden", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if ride.hasArchiveAwaitingSave {
                    Button("Speicherung erneut versuchen", action: ride.retryPendingArchive)
                }
            }
            Section("Kamera") {
                Button(action: openCameraFeed) {
                    Label("Actioncam verbinden / Livebild", systemImage: "video")
                }
                Button(action: openCameraSync) {
                    Label("DJI Action 5 Pro synchronisieren", systemImage: "qrcode.viewfinder")
                }
            }
        }
        .navigationTitle("Strecken & Dateien")
    }

    private var musicSettings: some View {
        Form {
            Section("Musiksteuerung") {
                Toggle("Im Outdoor-Cockpit anzeigen", isOn: $rideMusicControlsEnabled)
                if rideMusicControlsEnabled {
                    AppleMusicSettingsView()
                    LocalAudioSettingsView()
                    Text("Apple Music oder der gewählte Dateien-/iCloud-Ordner verwenden dieselbe schmale Seitensteuerung.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LabeledContent("Spotify", value: "Adapter geplant")
                    LabeledContent("Amazon Music", value: "Freigabe erforderlich")
                } else {
                    Text("Auf der Fahrtkarte erscheinen keine Musikdaten oder Musikknöpfe.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Musik")
    }

    private var aboutSettings: some View {
        Form {
            Section("BikeXercise") {
                HStack {
                    Spacer()
                    Image("CorporateLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 108, height: 108)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .accessibilityLabel("BikeXercise Logo")
                    Spacer()
                }
                .listRowBackground(Color.clear)
                NavigationLink {
                    ChangelogView()
                } label: {
                    Label("Ausführliches Changelog", systemImage: "list.bullet.rectangle")
                }
                LabeledContent("Version", value: appVersionDisplay)
            }
        }
        .navigationTitle("Über BikeXercise")
    }

    private var appVersionDisplay: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "–"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "–"
        return "\(version) (\(build))"
    }

    private var selectedRoutingProvider: RoutingProviderKind {
        RoutingProviderKind(rawValue: rideRoutingProviderRaw) ?? .osmValhalla
    }

    private var selectedRoutingProfile: BicycleRoutingProfile {
        BicycleRoutingProfile(rawValue: rideRoutingProfileRaw) ?? .preferCycleways
    }

    private var isValhallaEndpointValid: Bool {
        (try? ValhallaEndpointPolicy.routeURL(from: valhallaEndpoint)) != nil
    }
}

struct RideHistoryView: View {
    @ObservedObject var ride: RideTracker

    var body: some View {
        Group {
            if ride.rideHistory.isEmpty {
                ContentUnavailableView(
                    "Noch keine Tagesfahrt",
                    systemImage: "bicycle",
                    description: Text("Sobald GPS-Fahrpunkte vorhanden sind, erscheint die heutige Fahrt hier automatisch.")
                )
            } else {
                List(ride.rideHistory) { entry in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.startedAt, format: .dateTime.day().month(.wide).year())
                                .font(.headline)
                            Spacer()
                            if let url = ride.historyGPXURL(for: entry) {
                                ShareLink(item: url) {
                                    Label("GPX", systemImage: "square.and.arrow.up")
                                        .labelStyle(.titleAndIcon)
                                }
                                .tint(.orange)
                            }
                        }
                        HStack(spacing: 18) {
                            historyMetric(
                                String(format: "%.1f km", entry.distanceMeters / 1_000),
                                label: "Distanz"
                            )
                            historyMetric(
                                formatHistoryDuration(entry.ridingSeconds),
                                label: "Fahrt"
                            )
                            historyMetric(
                                String(format: "%.1f", entry.averageSpeedKmh),
                                label: "Ø km/h"
                            )
                        }
                        HStack(spacing: 14) {
                            Label(String(format: "max %.1f km/h", entry.maximumSpeedKmh), systemImage: "gauge.with.dots.needle.50percent")
                            Label(String(format: "↑ %.0f · ↓ %.0f m", entry.ascentMeters, entry.descentMeters), systemImage: "mountain.2")
                            Spacer()
                            Text("\(entry.pointCount) Punkte")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        NavigationLink {
                            RideDetailView(ride: ride, entry: entry)
                        } label: {
                            Label("Karte und Diagramme", systemImage: "chart.xyaxis.line")
                                .font(.subheadline.weight(.semibold))
                        }
                        .tint(.orange)
                    }
                    .padding(.vertical, 5)
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Historie")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            ride.refreshRideHistory(includeCurrentDay: true)
        }
    }

    private func historyMetric(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private func formatHistoryDuration(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    let minutes = (seconds % 3_600) / 60
    return hours > 0 ? String(format: "%d:%02d h", hours, minutes) : "\(minutes) min"
}
