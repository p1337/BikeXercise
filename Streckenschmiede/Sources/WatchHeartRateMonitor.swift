import Foundation
import Combine
import Dispatch
#if HEALTHKIT_ENABLED && os(iOS)
import HealthKit
#endif

/// Main-queue-confined companion receiver, matching SensorHub's execution
/// model. HealthKit invokes delegates on its own queue; every mutation below
/// crosses to main and checks the exact current HKWorkoutSession instance.
/// No Health samples/workouts are written, and no archived payload is stored.
final class WatchHeartRateMonitor: NSObject, ObservableObject {
    static let shared = WatchHeartRateMonitor()
    private static let enabledKey = "bikexercise.watchPulse.receiverEnabled.v1"
    @Published private(set) var isEnabled: Bool
    @Published private(set) var status = "Watch-Pulsempfang ist ausgeschaltet"
    @Published private(set) var latestReading: VitalReading?
    @Published private(set) var isSessionConnected = false
    @Published private(set) var stopRequested = false
    private let defaults: UserDefaults
    private var started = false
    private var policy = WatchHeartRatePolicy()
    private var handshakeAttempts = 0
    private var handshakeRetry: DispatchWorkItem?
    private var stopRetry: DispatchWorkItem?
    private var stopSessionID: UUID?
    private var stopSendAttempts = 0
    #if HEALTHKIT_ENABLED && os(iOS)
    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    #endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if HEALTHKIT_ENABLED && os(iOS)
        let enabled = defaults.bool(forKey: Self.enabledKey)
        isEnabled = enabled
        #else
        isEnabled = false
        #endif
        super.init()
        #if HEALTHKIT_ENABLED && os(iOS)
        if enabled { status = "Auf der Watch „Puls übertragen“ starten" }
        #else
        status = "Watch-Puls ist in diesem Build nicht verfügbar"
        #endif
    }

    deinit { handshakeRetry?.cancel(); stopRetry?.cancel() }

    var isAvailable: Bool {
        #if HEALTHKIT_ENABLED && os(iOS)
        return HKHealthStore.isHealthDataAvailable()
        #else
        return false
        #endif
    }

    var canRequestStop: Bool { isSessionConnected && policy.sessionID != nil && !stopRequested }

    /// Register at launch, before a Watch session can wake the companion.
    func start() {
        onMain { [weak self] in
            guard let self, !self.started, self.isAvailable else { return }
            self.started = true
            #if HEALTHKIT_ENABLED && os(iOS)
            self.healthStore.workoutSessionMirroringStartHandler = { [weak self] incoming in
                DispatchQueue.main.async { self?.acceptSession(incoming) }
            }
            #endif
        }
    }

    func setEnabled(_ enabled: Bool) {
        onMain { [weak self] in
            guard let self, self.isAvailable else { return }
            self.start()
            self.isEnabled = enabled
            self.defaults.set(enabled, forKey: Self.enabledKey)
            self.latestReading = nil
            self.handshakeRetry?.cancel(); self.handshakeRetry = nil
            if let connection = self.policy.connectionID { self.policy.disconnect(connection) }
            #if HEALTHKIT_ENABLED && os(iOS)
            if enabled, let session = self.session, session.state != .ended, session.state != .stopped {
                self.beginHandshake(with: session)
            } else {
                self.status = enabled ? "Auf der Watch „Puls übertragen“ starten" :
                    "Empfang aus · eine laufende Pulsübertragung auf der Watch beenden"
            }
            #endif
        }
    }

    func reconnect() {
        onMain { [weak self] in
            guard let self, self.isEnabled, !self.stopRequested else { return }
            #if HEALTHKIT_ENABLED && os(iOS)
            guard let session = self.session, session.state != .ended, session.state != .stopped else {
                self.status = "Auf der Watch „Puls übertragen“ starten"; return
            }
            self.beginHandshake(with: session)
            #endif
        }
    }

    func liveHeartRate(at date: Date) -> VitalReading? {
        guard Thread.isMainThread, isEnabled, !stopRequested else { return nil }
        #if HEALTHKIT_ENABLED && os(iOS)
        guard session?.state == .running else { return nil }
        #endif
        return policy.liveHeartRate(at: date, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Explicit button action. A send completion is not a confirmed stop.
    func requestStopAndDiscard() {
        onMain { [weak self] in
            guard let self, !self.stopRequested else { return }
            #if HEALTHKIT_ENABLED && os(iOS)
            guard let session = self.session, self.policy.challengeID != nil,
                  let id = self.policy.sessionID else {
                self.status = "Keine bestätigte Watch-Verbindung · bitte auf der Watch beenden"; return
            }
            self.stopRequested = true; self.latestReading = nil; self.policy.clearReading()
            self.stopSessionID = id; self.stopSendAttempts = 0
            self.status = "Beenden angefordert · Bestätigung der Watch wird erwartet"
            self.sendStop(session)
            #endif
        }
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.async(execute: body) }
    }

    #if HEALTHKIT_ENABLED && os(iOS)
    private func sendStop(_ session: HKWorkoutSession) {
        guard self.session === session, stopRequested, stopSendAttempts < 3,
              let connection = policy.connectionID, let challenge = policy.challengeID,
              let id = stopSessionID, policy.sessionID == id,
              let data = WatchPulseWire.encode(WatchPulseControl(challengeID: challenge,
                sessionID: id, kind: .stopAndDiscard)) else { return }
        stopSendAttempts += 1
        session.sendToRemoteWorkoutSession(data: data) { [weak self, weak session] sent, error in
            DispatchQueue.main.async {
                guard let self, let session, self.session === session, self.stopRequested,
                      self.policy.connectionID == connection else { return }
                if !sent || error != nil { self.status = "Watch-Ende noch nicht bestätigt · auf der Watch prüfen" }
            }
        }
        stopRetry?.cancel()
        let retry = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session, self.session === session, self.stopRequested,
                  self.policy.connectionID == connection else { return }
            if self.stopSendAttempts < 3 { self.sendStop(session) }
            else { self.status = "Watch-Ende nicht bestätigt · bitte auf der Watch beenden" }
        }
        stopRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: retry)
    }

    private func acceptSession(_ incoming: HKWorkoutSession) {
        guard incoming.type == .mirrored, incoming.workoutConfiguration.activityType == .cycling else { return }
        if session === incoming { return }
        session?.delegate = nil
        if let connection = policy.connectionID { policy.disconnect(connection) }
        handshakeRetry?.cancel(); handshakeRetry = nil
        stopRetry?.cancel(); stopRetry = nil; stopSendAttempts = 0
        session = incoming; incoming.delegate = self
        // A reconnect cannot erase an outstanding explicit stop. First learn
        // the new channel's real session identity, then retry only that owner.
        latestReading = nil
        isSessionConnected = incoming.state != .ended && incoming.state != .stopped
        guard isSessionConnected else { status = "Watch-Pulsübertragung beendet"; return }
        guard isEnabled else {
            status = "Watch wartet · Pulsempfang hier einschalten"; return
        }
        beginHandshake(with: incoming)
    }

    private func beginHandshake(with session: HKWorkoutSession) {
        guard self.session === session, isEnabled else { return }
        handshakeRetry?.cancel(); handshakeRetry = nil
        policy.beginConnection(UUID(), challenge: UUID())
        latestReading = nil; isSessionConnected = true; handshakeAttempts = 0
        status = "Watch-Pulsverbindung wird geprüft"
        sendHandshake(session)
    }

    private func sendHandshake(_ session: HKWorkoutSession) {
        guard self.session === session, isEnabled, let connection = policy.connectionID,
              let challenge = policy.challengeID, policy.sessionID == nil,
              handshakeAttempts < 3,
              let data = WatchPulseWire.encode(WatchPulseControl(challengeID: challenge, kind: .handshake)) else { return }
        handshakeAttempts += 1
        session.sendToRemoteWorkoutSession(data: data) { [weak self, weak session] _, error in
            DispatchQueue.main.async {
                guard let self, let session, self.session === session,
                      self.policy.connectionID == connection, self.policy.sessionID == nil else { return }
                if error != nil { self.status = "Watch noch nicht erreichbar · Verbindung wird erneut geprüft" }
            }
        }
        let retry = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session, self.session === session,
                  self.policy.connectionID == connection, self.policy.sessionID == nil, self.isEnabled else { return }
            if self.handshakeAttempts < 3 { self.sendHandshake(session) }
            else { self.status = "Watch antwortet nicht · auf der Watch prüfen oder Verbindung erneut prüfen" }
        }
        handshakeRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: retry)
    }

    private func receive(_ data: [Data], from session: HKWorkoutSession) {
        guard self.session === session, isEnabled, let connection = policy.connectionID else { return }
        // HealthKit can deliver a backlog after suspension. Only a bounded
        // tail is processed; every value still needs its original fresh time.
        for bytes in data.suffix(WatchPulseWire.maximumBatchCount) {
            _ = policy.receive(bytes, on: connection, at: Date(), uptime: ProcessInfo.processInfo.systemUptime)
        }
        if policy.sessionID != nil { handshakeRetry?.cancel(); handshakeRetry = nil }
        if stopRequested, let actualID = policy.sessionID {
            if actualID == stopSessionID {
                if stopSendAttempts == 0 { sendStop(session) }
            } else {
                // A genuinely new user-started Watch session must never
                // inherit a stop command intended for a previous session.
                stopRequested = false; stopSessionID = nil
                stopRetry?.cancel(); stopRetry = nil
            }
        }
        latestReading = stopRequested ? nil : policy.latestReading
        if policy.phase?.isTerminal == true {
            stopRequested = false; isSessionConnected = false
            stopSessionID = nil; stopRetry?.cancel(); stopRetry = nil
        }
        if stopRequested { return }
        switch policy.phase {
        case .some(.running): status = "Watch-Puls verbunden · nur frische Originalmessungen werden verwendet"
        case .some(.starting): status = "Watch bereitet die Pulsmessung vor"
        case .some(.paused): status = "Watch-Pulsübertragung pausiert"
        case .some(.ended): status = "Watch-Pulsübertragung beendet · kein zusätzliches Workout gespeichert"
        case .some(.failed): status = "Watch-Pulsübertragung fehlgeschlagen · auf der Watch prüfen"
        case nil: break
        }
    }

    private func ended(_ session: HKWorkoutSession, failed: Bool) {
        guard self.session === session else { return }
        if let connection = policy.connectionID {
            if failed { policy.disconnect(connection) }
            else { policy.endConnection(connection) }
        }
        handshakeRetry?.cancel(); handshakeRetry = nil
        stopRetry?.cancel(); stopRetry = nil
        latestReading = nil; isSessionConnected = false
        if failed {
            // Failure of the iPhone's mirrored object is not proof that its
            // remote primary stopped. Preserve the outstanding Stop owner.
            status = stopRequested ? "Watch-Ende nicht bestätigt · bitte auf der Watch beenden" :
                "Watch-Verbindung fehlgeschlagen · auf der Watch prüfen"
        } else {
            stopSessionID = nil; stopRequested = false
            status = "Watch-Pulsübertragung beendet"
        }
        session.delegate = nil
        self.session = nil
    }
    #endif
}

#if HEALTHKIT_ENABLED && os(iOS)
extension WatchHeartRateMonitor: HKWorkoutSessionDelegate {
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session === workoutSession else { return }
            if toState == .ended || toState == .stopped { self.ended(workoutSession, failed: false) }
            else if toState == .paused {
                self.policy.clearReading(); self.latestReading = nil
                self.status = "Watch-Pulsübertragung pausiert"
            }
        }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.ended(workoutSession, failed: true) }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        DispatchQueue.main.async { [weak self] in self?.receive(data, from: workoutSession) }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session === workoutSession else { return }
            if let connection = self.policy.connectionID { self.policy.disconnect(connection) }
            self.handshakeRetry?.cancel(); self.handshakeRetry = nil
            self.stopRetry?.cancel(); self.stopRetry = nil
            self.latestReading = nil; self.isSessionConnected = false
            self.status = self.stopRequested ? "Watch-Ende nicht bestätigt · bitte auf der Watch beenden" :
                "Watch getrennt · ein alter Puls wird nicht weiterverwendet"
        }
    }
}
#endif
