import Foundation
import Combine
#if HEALTHKIT_ENABLED && canImport(HealthKit)
import HealthKit
#endif

/// The only automatic export scheduler. It runs after finalization or while
/// the app is in the foreground. Durable claims survive cancellation/restart.
@MainActor
final class HealthExportController: ObservableObject {
    static let shared = HealthExportController()
    private static let optInKey = "healthExportExplicitOutdoorCyclingEnabled.v1"
    @Published private(set) var enabled: Bool
    @Published private(set) var busy = false
    @Published private(set) var authorizationInProgress = false
    @Published private(set) var status = "Automatisches Sichern ist ausgeschaltet."
    @Published private(set) var authorizationStatus = "Noch keine Schreibfreigabe angefordert."
    private var applicationIsActive = false
    private var ownership: (() -> RideSessionOwnershipEvidence)?
    private var runTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var retryPolicy = HealthExportRetryPolicy()
    private var rerunRequested = false
    private var generation = UUID()
    #if HEALTHKIT_ENABLED && canImport(HealthKit)
    private let healthStore = HKHealthStore()
    #endif

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.optInKey)
        if enabled { status = "Freigegebene Radfahrten werden beim nächsten Öffnen geprüft." }
        refreshAuthorizationStatus()
    }

    var supported: Bool {
        #if HEALTHKIT_ENABLED && canImport(HealthKit)
        return HKHealthStore.isHealthDataAvailable()
        #else
        return false
        #endif
    }

    func useOwnershipProvider(_ provider: @escaping () -> RideSessionOwnershipEvidence) {
        ownership = provider
    }

    func setApplicationActive(_ active: Bool) {
        applicationIsActive = active
        if active {
            refreshAuthorizationStatus()
            // Cleanup follows only existing, explicitly authorized deletion
            // intents and verified archive/session evidence; opt-in is unrelated.
            if let ownership { try? HealthExportLocalArchive.recoverPending(ownership: ownership()) }
            requestRun(resetBackoff: true)
        } else {
            // No new external call after foreground authorization is lost.
            // An already invoked finish remains durably pending for lookup.
            cancelScheduledWork()
        }
    }

    func rideFinalized(_ rideID: UUID) {
        // The UUID is a trigger only, never evidence of eligibility. Every run
        // reloads the finalized archive and immutable original measurements.
        _ = rideID
        requestRun(resetBackoff: true)
    }

    func disable() {
        enabled = false
        UserDefaults.standard.set(false, forKey: Self.optInKey)
        cancelScheduledWork()
        status = "Ausgeschaltet. Bereits in Apple Health gespeicherte Fahrten bleiben dort erhalten."
    }

    func enableAndAuthorize() async {
        await requestWriteAuthorization(enableExport: true)
    }

    func reviewWriteAuthorization() async {
        await requestWriteAuthorization(enableExport: false)
    }

    private func requestWriteAuthorization(enableExport: Bool) async {
        guard supported, !authorizationInProgress else {
            if !supported { status = "Apple Health ist in dieser signierten App oder auf diesem Gerät nicht verfügbar." }
            return
        }
        #if HEALTHKIT_ENABLED && canImport(HealthKit)
        if enableExport {
            enabled = true
            UserDefaults.standard.set(true, forKey: Self.optInKey)
        }
        authorizationInProgress = true
        defer { authorizationInProgress = false }
        do {
            // Request completion says only that the dialog completed. Actual
            // save permissions are checked per type before every final write.
            try await healthStore.requestAuthorization(toShare: HealthKitExportAdapter.writeTypes,
                read: [HealthKitExportAdapter.workoutType, HealthKitExportAdapter.routeType])
            refreshAuthorizationStatus()
            guard enabled else { return }
            status = "Freigegebene Radfahrten werden geprüft."
            requestRun(resetBackoff: true)
        } catch {
            refreshAuthorizationStatus()
            if enabled { status = "Health-Freigabe nicht abgeschlossen: " + error.localizedDescription }
        }
        #endif
    }

    func retryNow() {
        refreshAuthorizationStatus()
        requestRun(resetBackoff: true)
    }

    private func refreshAuthorizationStatus() {
        #if HEALTHKIT_ENABLED && canImport(HealthKit)
        guard supported else { authorizationStatus = "Apple Health ist auf diesem Gerät nicht verfügbar."; return }
        let workout = healthStore.authorizationStatus(for: HealthKitExportAdapter.workoutType) == .sharingAuthorized
        let distance = HealthKitExportAdapter.quantityType(.distanceCycling).map {
            healthStore.authorizationStatus(for: $0) == .sharingAuthorized
        } ?? false
        let route = healthStore.authorizationStatus(for: HealthKitExportAdapter.routeType) == .sharingAuthorized
        if workout && distance && route { authorizationStatus = "Training, Radstrecke und GPS-Route zum Schreiben freigegeben." }
        else if workout && distance { authorizationStatus = "Training und Radstrecke freigegeben; GPS-Route wartet auf Schreibfreigabe." }
        else { authorizationStatus = "Für den Export müssen Training und Radfahrstrecke zum Schreiben freigegeben sein." }
        #else
        authorizationStatus = "Das aktuelle Signierungsprofil aktiviert HealthKit nicht."
        #endif
    }

    private func cancelScheduledWork() {
        generation = UUID()
        rerunRequested = false
        retryTask?.cancel(); retryTask = nil
        runTask?.cancel()
        // The old task owns its slot until all in-flight callbacks return.
        // Do not create a second writer while it is still unwinding.
    }

    private var canRun: Bool { enabled && supported && applicationIsActive && ownership != nil }

    private func requestRun(resetBackoff: Bool) {
        guard canRun else { return }
        if resetBackoff { retryPolicy.reset() }
        retryTask?.cancel(); retryTask = nil
        guard runTask == nil else { rerunRequested = true; return }
        let token = generation
        runTask = Task { [weak self] in
            guard let self else { return }
            self.busy = true
            let retry = await self.process(token: token)
            self.busy = false
            self.runTask = nil
            guard self.canRun else { return }
            if self.rerunRequested {
                self.rerunRequested = false
                self.requestRun(resetBackoff: false)
            } else if retry, token == self.generation {
                self.scheduleRetry()
            }
        }
    }

    private func scheduleRetry() {
        guard canRun, retryTask == nil else { return }
        let delay = retryPolicy.nextDelay()
        let token = generation
        retryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            guard let self, token == self.generation, self.canRun else { return }
            self.retryTask = nil
            self.requestRun(resetBackoff: false)
        }
    }

    private func process(token: UUID) async -> Bool {
        #if HEALTHKIT_ENABLED && canImport(HealthKit)
        guard canRun, token == generation, !Task.isCancelled, let ownership else { return false }
        var completed = 0, pending = 0, excluded = 0
        var issue: String?
        do {
            // load() may return [] for a new app. Each actual candidate then
            // requires the strict, existing-file inventory in payload().
            let entries = try RideArchiveStore.load().filter { $0.finalizedAt != nil && $0.healthActivityOrigin != nil }
            for entry in entries {
                guard canRun, token == generation, !Task.isCancelled else { return false }
                if !ownership().allowsAutomaticReconciliation(for: entry.rideID) { pending += 1; continue }
                let payload: HealthExportPayload
                do { payload = try HealthExportLocalArchive.payload(rideID: entry.rideID, ownership: ownership()) }
                catch let error as HealthExportEligibilityFailure {
                    excluded += 1; issue = error.localizedDescription; continue
                } catch {
                    pending += 1; issue = error.localizedDescription; continue
                }
                let isCurrent: () -> Bool = { [weak self] in
                    guard let self else { return false }
                    return self.canRun && self.generation == token && !Task.isCancelled
                }
                let freshPayload: () throws -> Bool = {
                    guard isCurrent() else { return false }
                    return try HealthExportLocalArchive.payload(rideID: payload.rideID, ownership: ownership()) == payload
                }
                let adapter = HealthKitExportAdapter(store: healthStore, payload: payload,
                    stillEnabled: isCurrent, finalGate: { _ in try freshPayload() })
                let gates: () throws -> HealthExportGates = {
                    HealthExportGates(eligible: try freshPayload(), enabled: isCurrent(),
                        healthAvailable: HKHealthStore.isHealthDataAvailable(),
                        workoutWriteAuthorized: adapter.workoutWriteAuthorized,
                        routeWriteAuthorized: adapter.routeWriteAuthorized)
                }
                // A finite number of confirmed transitions may be followed in
                // one run. A submission is always deferred to a later lookup.
                for step in 0..<6 {
                    guard isCurrent() else { return false }
                    let result: HealthExportCoordinatorResult
                    do {
                        result = try await HealthExportCoordinator.step(rideID: payload.rideID, hasRoute: payload.hasRoute,
                            gates: gates, storage: UnifiedHealthExportStore(), remote: adapter)
                    } catch {
                        pending += 1; issue = error.localizedDescription; break
                    }
                    guard isCurrent() else { return false }
                    switch result {
                    case .advanced:
                        if step < 5 { continue }
                        pending += 1
                    case .terminal:
                        if try UnifiedRideStore.healthExportCheckpoint(rideID: payload.rideID)?.checkpoint.phase == .complete {
                            completed += 1
                        }
                    case .submittedAwaitingLookup:
                        pending += 1; issue = "Gespeichert oder noch in Bearbeitung; die tatsächliche Health-Quittung wird erneut gelesen."
                    case .waiting(let reason):
                        pending += 1; issue = Self.message(reason)
                    case .retryableNotSubmitted:
                        pending += 1; issue = adapter.lastIssue ?? "Noch nicht übertragen; ein erneuter Versuch folgt."
                    case .raceLost:
                        pending += 1; issue = "Ein bereits gespeicherter Bearbeitungsstand wird erneut geprüft."
                    }
                    break
                }
            }
            guard canRun, token == generation, !Task.isCancelled else { return false }
            if entries.isEmpty { status = "Bereit. Eine neue Outdoor-Radfahrt ausdrücklich über „Radfahrt starten“ beginnen und danach speichern." }
            else {
                status = "\(completed) vollständig in Apple Health · \(pending) ausstehend · \(excluded) nicht exportierbar."
                if let issue { status += " " + issue }
            }
            return pending > 0
        } catch {
            if canRun, token == generation { status = "Lokale Fahrten noch nicht sicher lesbar: " + error.localizedDescription }
            return true
        }
        #else
        return false
        #endif
    }

    private static func message(_ reason: String) -> String {
        switch reason {
        case "workoutAuthorization": return "Training oder Radfahrstrecke braucht Schreibfreigabe in Apple Health."
        case "routeAuthorization": return "Training vorhanden; die GPS-Route braucht Schreibfreigabe."
        case "workoutWriteUncertain", "routeWriteUncertain": return "Die letzte Übertragung ist ungeklärt. Es wird erneut gelesen; keine zweite Kopie wird angelegt."
        case "workoutLookupUncertain", "routeLookupUncertain": return "Die eigene Health-Quittung ist momentan nicht eindeutig lesbar."
        case "workoutIdentityConflict": return "Die Health-Identität ist widersprüchlich; automatische Übertragung bleibt gesperrt."
        case "cancelled", "exportNotEnabled": return "Übertragung angehalten."
        default: return "Übertragung wartet auf einen eindeutig bestätigten Health- und Archivzustand."
        }
    }
}
