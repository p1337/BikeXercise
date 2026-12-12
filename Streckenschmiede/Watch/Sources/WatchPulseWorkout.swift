import Foundation
import Combine
import HealthKit

/// Own Watch session, started only by the visible Start button. The builder is
/// always discarded; this mode never calls finishWorkout/save. Apple may still
/// retain the sensor samples that watchOS itself records during a workout.
@MainActor final class WatchPulseWorkout: NSObject, ObservableObject {
    static let shared = WatchPulseWorkout()
    @Published private(set) var status = "Puls an BikeXercise auf dem iPhone übertragen"
    @Published private(set) var isStarting = false
    @Published private(set) var isStopping = false
    @Published private(set) var isRecovering = false
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    @Published private(set) var lastMeasurement: WatchPulseMeasurement?
    @Published private(set) var phoneConfirmed = false
    private let store = HKHealthStore()
    private let heartRateType = HKQuantityType(.heartRate)
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var operation = UUID()
    private var sessionID: UUID?
    private var startDate: Date?
    private var activity = WatchPulseActivity.indoorCycling
    private var challengeID: UUID?
    private var retiredChallenges: [UUID] = []
    private var sequence: UInt64 = 0
    private var collectionStarted = false
    private var endingAfterFailure = false

    var canStart: Bool { session == nil && !isStarting && !isStopping && !isRecovering }
    var canStop: Bool { session != nil || isStarting || isRecovering }

    func liveHeartRate(at date: Date) -> Double? {
        guard isRunning, !isPaused, !isStopping, let sessionID, let measurement = lastMeasurement else { return nil }
        let value = measurement.reading(sessionID: sessionID, receivedAt: measurement.endDate)
        return VitalReadingPolicy.liveHeartRate(value, at: date)?.value
    }

    func start(_ selected: WatchPulseActivity) async {
        guard canStart else { return }
        guard HKHealthStore.isHealthDataAvailable() else { status = "Health ist auf dieser Watch nicht verfügbar"; return }
        let token = UUID(); operation = token
        isStarting = true; endingAfterFailure = false
        status = "Health-Freigabe für Puls und Trainingssitzung prüfen"
        do {
            let workoutType = HKObjectType.workoutType()
            try await store.requestAuthorization(toShare: [workoutType], read: [heartRateType])
            guard operation == token, !Task.isCancelled else { return }
            // Authorization-sheet completion does not prove heart-rate read
            // access. Only real returned statistics can provide a pulse.
            guard store.authorizationStatus(for: workoutType) == .sharingAuthorized else {
                isStarting = false; status = "Die Watch-Trainingsfreigabe fehlt. In Health prüfen."; return
            }
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .cycling
            configuration.locationType = selected == .indoorCycling ? .indoor : .outdoor
            let nextSession = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let nextBuilder = nextSession.associatedWorkoutBuilder()
            nextBuilder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            nextSession.delegate = self; nextBuilder.delegate = self
            session = nextSession; builder = nextBuilder
            sessionID = UUID(); startDate = Date(); activity = selected
            challengeID = nil; retiredChallenges = []; sequence = 0
            lastMeasurement = nil; phoneConfirmed = false; collectionStarted = false
            guard let startDate else { return }
            status = "Pulsmessung wird gestartet"
            nextSession.startActivity(with: startDate)
            try await nextBuilder.beginCollection(at: startDate)
            guard operation == token, session === nextSession, !Task.isCancelled else { return }
            collectionStarted = true
            isStarting = false; isRunning = nextSession.state == .running
            status = "iPhone verbinden · dort Watch-Pulsempfang einschalten"
            try await nextSession.startMirroringToCompanionDevice()
            guard operation == token, session === nextSession, !Task.isCancelled else { return }
            sendCurrentState()
        } catch {
            guard operation == token else { return }
            endingAfterFailure = true
            status = "Pulsübertragung konnte nicht gestartet werden: " + error.localizedDescription
            isStarting = false
            if session != nil { stopAndDiscard(failed: true) }
        }
    }

    /// Also used for the authenticated explicit Stop request from the phone.
    /// Ending is confirmed only by HealthKit's state callback.
    func stopAndDiscard(failed: Bool = false) {
        operation = UUID()
        endingAfterFailure = endingAfterFailure || failed
        isStarting = false; isRunning = false; isPaused = false; lastMeasurement = nil
        guard let session else {
            isStopping = false; phoneConfirmed = false
            if isRecovering {
                status = "Unterbrochene Sitzung wird gesucht und anschließend verworfen"
            } else {
                status = failed ? "Pulsübertragung fehlgeschlagen" : "Abgebrochen · kein zusätzliches Workout gespeichert"
            }
            return
        }
        isStopping = true
        builder?.discardWorkout()
        collectionStarted = false
        status = failed ? "Fehler · Watch-Sitzung wird beendet und verworfen" : "Watch-Sitzung wird beendet und verworfen"
        session.end()
        if session.state == .ended { finishEndedSession(session) }
    }

    /// A crashed pulse-only session is ended, never silently restarted with a
    /// fabricated measurement identity. Called by WKApplicationDelegate.
    func discardRecoveredSession() async {
        guard session == nil, !isStarting, !isRecovering else { return }
        let token = UUID(); operation = token
        isRecovering = true; isStarting = true; status = "Unterbrochene Pulsübertragung wird geprüft"
        defer { isRecovering = false }
        do {
            let recovered = try await store.recoverActiveWorkoutSession()
            // Start remains blocked while recovery is outstanding. A Stop tap
            // during that wait still discards the eventual recovered session.
            isStarting = false
            guard let recovered else { status = "Keine laufende Watch-Sitzung"; return }
            session = recovered; builder = recovered.associatedWorkoutBuilder()
            recovered.delegate = self; builder?.delegate = self
            endingAfterFailure = true
            stopAndDiscard(failed: true)
        } catch {
            guard operation == token else { return }
            isStarting = false
            status = "Unterbrochene Watch-Sitzung nicht prüfbar · laufendes Training auf der Watch kontrollieren"
        }
    }

    private var packetPhase: WatchPulsePhase {
        if endingAfterFailure && !isStopping && session == nil { return .failed }
        if isPaused { return .paused }
        return collectionStarted && isRunning && !isStopping ? .running : .starting
    }

    private func sendCurrentState(phase: WatchPulsePhase? = nil, using sendingSession: HKWorkoutSession? = nil) {
        guard let session = sendingSession ?? session, let challengeID, let sessionID, let startDate,
              sequence < UInt64.max else { return }
        sequence += 1
        let sentPhase = phase ?? packetPhase
        let packet = WatchPulsePacket(challengeID: challengeID, sessionID: sessionID,
            sessionStartedAt: startDate, activity: activity, sequence: sequence, phase: sentPhase,
            measurement: sentPhase == .running ? lastMeasurement : nil)
        guard let data = WatchPulseWire.encode(packet) else { return }
        session.sendToRemoteWorkoutSession(data: data) { [weak self, weak session] sent, error in
            Task { @MainActor [weak self, weak session] in
                guard let self, let session, self.session === session,
                      self.challengeID == challengeID, !self.isStopping else { return }
                if !sent || error != nil {
                    self.phoneConfirmed = false
                    self.status = "iPhone-Verbindung unterbrochen · auf dem iPhone erneut prüfen"
                }
            }
        }
    }

    private func collectHeartRate(from builder: HKLiveWorkoutBuilder) {
        guard self.builder === builder, collectionStarted, isRunning, !isPaused, !isStopping,
              let sessionID, let startDate,
              let statistics = builder.statistics(for: heartRateType),
              let quantity = statistics.mostRecentQuantity(),
              let interval = statistics.mostRecentQuantityDateInterval() else { return }
        let bpm = quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let measurement = WatchPulseMeasurement(id: UUID(), bpm: bpm,
            startDate: interval.start, endDate: interval.end)
        let received = Date()
        guard interval.start >= startDate,
              VitalReadingPolicy.isValid(measurement.reading(sessionID: sessionID, receivedAt: received)),
              interval.duration <= VitalReadingPolicy.liveHeartRateMaximumDuration else { return }
        if let previous = lastMeasurement {
            // A correction/duplicate at the same measurement end cannot be
            // minted as a fresh UUID. Only a genuinely newer sample advances.
            guard interval.end > previous.endDate else { return }
        }
        lastMeasurement = measurement
        sendCurrentState()
    }

    private func receiveControl(_ data: [Data], from session: HKWorkoutSession) {
        guard self.session === session, !isStopping, let sessionID else { return }
        for bytes in data.suffix(WatchPulseWire.maximumBatchCount) {
            guard let control = WatchPulseWire.decode(WatchPulseControl.self, from: bytes),
                  control.version == WatchPulseWire.version else { continue }
            switch control.kind {
            case .handshake:
                guard control.sessionID == nil, !retiredChallenges.contains(control.challengeID) else { continue }
                if let previous = challengeID, previous != control.challengeID {
                    retiredChallenges.append(previous)
                    if retiredChallenges.count > 64 { retiredChallenges.removeFirst(retiredChallenges.count - 64) }
                }
                challengeID = control.challengeID; phoneConfirmed = true
                status = "Mit iPhone verbunden · Pulswerte werden übertragen"
                sendCurrentState()
            case .stopAndDiscard:
                guard control.challengeID == challengeID, control.sessionID == sessionID else { continue }
                stopAndDiscard()
                return
            }
        }
    }

    private func finishEndedSession(_ ending: HKWorkoutSession) {
        guard session === ending else { return }
        builder?.discardWorkout()
        sendCurrentState(phase: endingAfterFailure ? .failed : .ended, using: ending)
        builder?.delegate = nil; ending.delegate = nil
        builder = nil; session = nil; sessionID = nil; startDate = nil; challengeID = nil
        collectionStarted = false; isStarting = false; isStopping = false
        isRunning = false; isPaused = false; lastMeasurement = nil; phoneConfirmed = false
        status = endingAfterFailure ? "Pulsübertragung beendet · wegen Fehler verworfen" :
            "Beendet · kein zusätzliches Workout gespeichert"
    }
}

extension WatchPulseWorkout: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            if toState == .ended { self.finishEndedSession(workoutSession); return }
            if toState == .stopped { self.stopAndDiscard(); return }
            self.isRunning = toState == .running && !self.isStopping
            self.isPaused = toState == .paused
            if self.isPaused { self.status = "Pulsübertragung pausiert" }
            self.sendCurrentState()
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            self.stopAndDiscard(failed: true)
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor [weak self] in self?.receiveControl(data, from: workoutSession) }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            self.phoneConfirmed = false
            self.status = "iPhone getrennt · dort erneut verbinden oder hier beenden"
        }
    }
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        guard collectedTypes.contains(HKQuantityType(.heartRate)) else { return }
        Task { @MainActor [weak self] in self?.collectHeartRate(from: workoutBuilder) }
    }
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) { }
}
