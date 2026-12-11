import Foundation
import Dispatch
#if canImport(Combine)
import Combine
#endif
#if HEALTHKIT_ENABLED
import HealthKit
#endif

/// Main-queue-confined read-only monitoring, usable by the existing non-actor
/// SensorHub. Public mutations hop to the main queue; HealthKit callbacks do
/// likewise. No health samples are persisted and no background entitlement is
/// requested. Authorization-sheet completion is not proof of read access.
final class HealthVitalsMonitor {
    static let enabledDefaultsKey = "bikeXercise.healthVitalsReadEnabled.v1"

    #if canImport(Combine)
    @Published
    #endif
    private(set) var latestHeartRate: VitalReading?
    #if canImport(Combine)
    @Published
    #endif
    private(set) var latestOxygenSaturation: VitalReading?
    #if canImport(Combine)
    @Published
    #endif
    private(set) var isEnabled: Bool
    #if canImport(Combine)
    @Published
    #endif
    private(set) var isRefreshing = false
    #if canImport(Combine)
    @Published
    #endif
    private(set) var status: String

    private let defaults: UserDefaults
    private var foregroundActive = false
    private var generation = UUID()
    // A permission sheet may make the scene inactive. Only an explicit disable
    // invalidates its result; ordinary foreground transitions must not do so.
    private var authorizationGeneration = UUID()
    private var authorizationRequestID: UUID?
    private var batchID: UUID?
    private var pendingMetrics = Set<VitalMetric>()
    private var pendingReadings: [VitalMetric: VitalReading] = [:]
    private var heartRateCandidates: [VitalReading] = []
    private var pendingHeartRateCandidates: [VitalReading] = []
    private var failedMetrics = Set<VitalMetric>()
    private var refreshPending = false
    private var timeout: DispatchWorkItem?
    #if HEALTHKIT_ENABLED
    private let store = HKHealthStore()
    private var observers: [HKObserverQuery] = []
    private var queries: [VitalMetric: HKSampleQuery] = [:]
    private var pollTimer: DispatchSourceTimer?
    #endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if HEALTHKIT_ENABLED
        let enabled = defaults.bool(forKey: Self.enabledDefaultsKey)
        isEnabled = enabled
        status = enabled ? "Apple Health bereit · Messungen werden beim Öffnen gelesen" : "Apple Health nicht aktiviert"
        #else
        isEnabled = false
        status = "Apple Health ist in diesem Build nicht verfügbar"
        #endif
    }

    deinit {
        timeout?.cancel()
        #if HEALTHKIT_ENABLED
        pollTimer?.cancel()
        for query in observers { store.stop(query) }
        for query in queries.values { store.stop(query) }
        #endif
    }

    var isAvailable: Bool {
        #if HEALTHKIT_ENABLED
        return HKHealthStore.isHealthDataAvailable()
        #else
        return false
        #endif
    }

    var latestLiveHeartRate: VitalReading? { liveHeartRate(at: Date()) }

    func liveHeartRate(at date: Date) -> VitalReading? {
        guard isEnabled else { return nil }
        return VitalReadingPolicy.latestLiveHeartRate(heartRateCandidates, at: date)
    }

    func start() { setForegroundActive(true) }

    func setForegroundActive(_ active: Bool) {
        onMain { [weak self] in
            guard let self else { return }
            let changed = self.foregroundActive != active
            self.foregroundActive = active
            if active {
                if self.isEnabled {
                    self.startObserversIfNeeded()
                    if changed || self.latestHeartRate == nil { self.refreshOnMain() }
                }
            } else {
                self.stopMonitoring(clearReadings: false)
                if self.isEnabled { self.status = "Apple Health pausiert · letzte Messzeiten bleiben sichtbar" }
            }
        }
    }

    func requestAccess() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            onMain { [weak self] in
                guard let self else { continuation.resume(); return }
                self.requestAccessOnMain { continuation.resume() }
            }
        }
    }

    func refresh() {
        onMain { [weak self] in self?.refreshOnMain() }
    }

    func disable() {
        onMain { [weak self] in
            guard let self else { return }
            self.authorizationGeneration = UUID()
            self.isEnabled = false
            self.defaults.set(false, forKey: Self.enabledDefaultsKey)
            self.stopMonitoring(clearReadings: true)
            self.status = "Apple Health deaktiviert"
        }
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() }
        else { DispatchQueue.main.async(execute: body) }
    }

    private func requestAccessOnMain(completion: @escaping () -> Void) {
        guard isAvailable else {
            status = "Apple Health ist nicht verfügbar"
            completion()
            return
        }
        guard authorizationRequestID == nil else { completion(); return }
        #if HEALTHKIT_ENABLED
        let types = Set(VitalMetric.allCases.compactMap { quantityType($0) }.map { $0 as HKObjectType })
        guard types.count == VitalMetric.allCases.count else {
            status = "Herzfrequenz oder Sauerstoffsättigung ist nicht verfügbar"
            completion()
            return
        }
        let requestID = UUID(), requestedGeneration = authorizationGeneration
        authorizationRequestID = requestID
        status = "Apple-Health-Lesefreigabe öffnen …"
        store.requestAuthorization(toShare: [], read: types) { [weak self] processed, error in
            DispatchQueue.main.async {
                defer { completion() }
                guard let self, self.authorizationRequestID == requestID else { return }
                self.authorizationRequestID = nil
                guard self.authorizationGeneration == requestedGeneration else { return }
                guard error == nil, processed else {
                    self.status = "Apple-Health-Freigabe konnte nicht abgeschlossen werden"
                    return
                }
                // This flag stores the user's opt-in to querying, not an
                // assertion that either data type was actually made readable.
                self.isEnabled = true
                self.defaults.set(true, forKey: Self.enabledDefaultsKey)
                self.status = "Apple Health aktiviert · verfügbare Messungen werden geprüft"
                if self.foregroundActive {
                    self.startObserversIfNeeded()
                    self.refreshOnMain()
                }
            }
        }
        #else
        completion()
        #endif
    }

    private func startObserversIfNeeded() {
        #if HEALTHKIT_ENABLED
        guard isEnabled, foregroundActive, isAvailable else { return }
        if observers.isEmpty {
            let currentGeneration = generation
            for metric in VitalMetric.allCases {
                guard let type = quantityType(metric) else { continue }
                let observer = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
                    DispatchQueue.main.async {
                        defer { completion() }
                        guard let self, self.generation == currentGeneration,
                              self.isEnabled, self.foregroundActive else { return }
                        if error != nil {
                            self.clearReading(metric)
                            if self.batchID != nil { self.failedMetrics.insert(metric) }
                            self.status = "Apple-Health-Aktualisierung nicht verfügbar"
                        }
                        // Observers contain no samples. Refresh also replaces
                        // old data after deletion or read-permission changes.
                        self.refreshOnMain()
                    }
                }
                observers.append(observer)
                store.execute(observer)
            }
        }
        if pollTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
            timer.setEventHandler { [weak self] in self?.refreshOnMain() }
            pollTimer = timer
            timer.resume()
        }
        #endif
    }

    private func refreshOnMain() {
        guard isEnabled, foregroundActive, isAvailable else { return }
        guard batchID == nil else { refreshPending = true; return }
        #if HEALTHKIT_ENABLED
        let nextID = UUID(), currentGeneration = generation
        batchID = nextID
        pendingMetrics = Set(VitalMetric.allCases)
        pendingReadings.removeAll()
        pendingHeartRateCandidates.removeAll()
        failedMetrics.removeAll()
        isRefreshing = true
        let queryDate = Date()
        // A bounded one-day window is enough for the separate "last reading"
        // display. It never gives historical measurements live eligibility.
        let predicate = HKQuery.predicateForSamples(withStart: queryDate.addingTimeInterval(-86_400),
            end: queryDate.addingTimeInterval(VitalReadingPolicy.futureTolerance), options: .strictEndDate)
        for metric in VitalMetric.allCases {
            guard let type = quantityType(metric) else {
                finish(metric: metric, samples: nil, failed: true, batch: nextID, generation: currentGeneration)
                continue
            }
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 64,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) {
                    [weak self] _, samples, error in
                    DispatchQueue.main.async {
                        self?.finish(metric: metric, samples: samples as? [HKQuantitySample],
                            failed: error != nil || samples == nil,
                            batch: nextID, generation: currentGeneration)
                    }
                }
            queries[metric] = query
            store.execute(query)
        }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.batchID == nextID, self.generation == currentGeneration else { return }
            for metric in self.pendingMetrics {
                if let query = self.queries.removeValue(forKey: metric) { self.store.stop(query) }
                self.failedMetrics.insert(metric)
            }
            self.pendingMetrics.removeAll()
            self.completeBatch()
        }
        timeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: deadline)
        #endif
    }

    private func stopMonitoring(clearReadings: Bool) {
        generation = UUID()
        timeout?.cancel()
        timeout = nil
        #if HEALTHKIT_ENABLED
        pollTimer?.cancel()
        pollTimer = nil
        for query in observers { store.stop(query) }
        observers.removeAll()
        for query in queries.values { store.stop(query) }
        queries.removeAll()
        #endif
        batchID = nil
        pendingMetrics.removeAll()
        pendingReadings.removeAll()
        pendingHeartRateCandidates.removeAll()
        failedMetrics.removeAll()
        refreshPending = false
        isRefreshing = false
        if clearReadings {
            latestHeartRate = nil
            latestOxygenSaturation = nil
            heartRateCandidates.removeAll()
        }
    }

    private func clearReading(_ metric: VitalMetric) {
        switch metric {
        case .heartRate:
            latestHeartRate = nil
            heartRateCandidates.removeAll()
        case .oxygenSaturation: latestOxygenSaturation = nil
        }
    }

    #if HEALTHKIT_ENABLED
    private func quantityType(_ metric: VitalMetric) -> HKQuantityType? {
        HKObjectType.quantityType(forIdentifier: metric == .heartRate ? .heartRate : .oxygenSaturation)
    }

    private func reading(_ sample: HKQuantitySample, metric: VitalMetric, receivedAt: Date) -> VitalReading? {
        let value: Double
        switch metric {
        case .heartRate:
            value = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        case .oxygenSaturation:
            guard let percent = VitalReadingPolicy.oxygenPercent(fromHealthFraction:
                sample.quantity.doubleValue(for: .percent())) else { return nil }
            value = percent
        }
        let source = sample.sourceRevision.source
        let result = VitalReading(id: sample.uuid, metric: metric, value: value,
            startDate: sample.startDate, endDate: sample.endDate, receivedAt: receivedAt,
            sourceID: source.bundleIdentifier, sourceName: source.name, deviceName: sample.device?.name,
            transport: .health,
            isUserEntered: (sample.metadata?[HKMetadataKeyWasUserEntered] as? NSNumber)?.boolValue ?? false,
            isAggregate: sample.count > 1)
        return VitalReadingPolicy.isValid(result) ? result : nil
    }

    private func finish(metric: VitalMetric, samples: [HKQuantitySample]?, failed: Bool,
                        batch: UUID, generation expectedGeneration: UUID) {
        guard batchID == batch, generation == expectedGeneration,
              isEnabled, foregroundActive, pendingMetrics.remove(metric) != nil else { return }
        queries.removeValue(forKey: metric)
        if failed {
            failedMetrics.insert(metric)
            clearReading(metric)
        } else {
            let receivedAt = Date()
            let values = (samples ?? []).compactMap { reading($0, metric: metric, receivedAt: receivedAt) }
            // Same-time conflicts are selected deterministically with visible
            // provenance. A truncated 64-item time group is not authoritative.
            if let newest = values.map(\.endDate).max(), (samples?.count ?? 0) >= 64,
               samples?.last?.endDate == newest {
                failedMetrics.insert(metric)
                clearReading(metric)
            } else {
                pendingReadings[metric] = VitalReadingPolicy.latest(values, metric: metric, at: receivedAt)
                if metric == .heartRate {
                    pendingHeartRateCandidates = VitalReadingPolicy.completeTimestampGroups(values,
                        receivedCount: samples?.count ?? 0, limit: 64,
                        oldestReturnedEndDate: samples?.last?.endDate)
                }
            }
        }
        if pendingMetrics.isEmpty { completeBatch() }
    }

    private func completeBatch() {
        timeout?.cancel()
        timeout = nil
        latestHeartRate = failedMetrics.contains(.heartRate) ? nil : pendingReadings[.heartRate]
        heartRateCandidates = failedMetrics.contains(.heartRate) ? [] : pendingHeartRateCandidates
        latestOxygenSaturation = failedMetrics.contains(.oxygenSaturation) ? nil : pendingReadings[.oxygenSaturation]
        if !failedMetrics.isEmpty {
            status = "Apple Health teilweise nicht verfügbar · fehlende Messwerte werden nicht weitergeführt"
        } else if latestHeartRate == nil && latestOxygenSaturation == nil {
            status = "Keine freigegebenen Messungen der letzten 24 Stunden verfügbar"
        } else {
            status = "Apple Health aktualisiert · Quelle und tatsächliche Messzeit beachten"
        }
        batchID = nil
        isRefreshing = false
        pendingReadings.removeAll()
        pendingHeartRateCandidates.removeAll()
        failedMetrics.removeAll()
        if refreshPending {
            refreshPending = false
            refreshOnMain()
        }
    }
    #endif
}

#if canImport(Combine)
extension HealthVitalsMonitor: ObservableObject {}
#endif
