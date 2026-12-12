import CoreBluetooth
import Combine
import Foundation

struct SensorDeviceSnapshot: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var connectionState: String
    var services: [String]
    var heartRateBpm: Int?
    var cadenceRpm: Double?
    var powerWatts: Int?
    var pedalBalancePercent: Double?
    var speedKmh: Double?
    var temperatureCelsius: Double?
    var batteryPercent: Int?
    var totalEnergyKcal: Int?
    var manufacturer: String?
    var model: String?
    var canControlFTMS: Bool
    var isClick: Bool
    var clickSide: String?
    var clickPhase: String?
    var clickLastButton: String?
    var clickDiagnostics: String?
    var clickIssue: String?
    var firmware: String?
    var hardware: String?

    var isConnected: Bool { connectionState == "Verbunden" }
}

struct IndoorClickInput {
    let controllerID: UUID
    let sessionID: UUID
    let events: [ClickButtonEvent]
    let pressed: Set<ClickButton>
    let uptime: TimeInterval
}

final class SensorHub: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var status = "Bluetooth wird gestartet"
    @Published private(set) var devices: [SensorDeviceSnapshot] = []
    let healthVitals: HealthVitalsMonitor
    let watchPulse: WatchHeartRateMonitor
    @Published private(set) var heartRateSourceMode: HeartRateSourceMode
    @Published private var heartRateSelection: VitalReading?
    var currentHeartRateReading: VitalReading? { resolvedHeartRate(at: Date()) }
    var heartRateBpm: Int? { currentHeartRateReading.map { Int($0.value.rounded()) } }
    @Published private(set) var cadenceRpm: Double?
    @Published private(set) var powerWatts: Int?
    @Published private(set) var speedKmh: Double?
    @Published private(set) var pedalBalancePercent: Double?
    @Published private(set) var resistanceLevel: Double?
    @Published private(set) var temperatureCelsius: Double?
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var totalEnergyKcal: Int?
    @Published private(set) var sourcePreferences: SensorSourcePreferences
    @Published private(set) var trainerDeviceID: UUID?
    @Published private(set) var trainerName: String?
    @Published private(set) var trainerControlStatus = "Kein steuerbarer FTMS-Trainer gewählt"
    @Published private(set) var trainerCapabilities = FTMSTargetCapabilities()
    @Published private(set) var trainerResistanceRange: FTMSValueRange?
    @Published private(set) var trainerInclinationRange: FTMSValueRange?
    @Published private(set) var trainerPowerRange: FTMSValueRange?
    @Published private(set) var trainerHasControl = false
    @Published private(set) var trainerCommandInFlight = false
    @Published private(set) var trainerStopGate = TrainerStopGate()
    @Published private(set) var trainerQuarantinedIDs: Set<UUID> = []
    @Published private(set) var trainerRecovery = TrainerRecoveryGate()
    private var trainerRecoveryJournal = TrainerRecoveryJournal(storage: FileTrainerRecoveryStorage())
    @Published private(set) var trainerProtocolDiagnostics: [String] = []
    private var trainerProtocolSequence = 0
    @Published private(set) var workoutTrainerOwnership = WorkoutTrainerOwnership()
    @Published private(set) var roadTrainerSession: UUID?
    @Published private(set) var roadTrainerActive = false
    @Published private(set) var roadTrainerStatus = "Trainerlast nicht gekoppelt"
    @Published private(set) var roadTrainerConfirmedPower: Int?
    @Published private(set) var roadTrainerConfirmedGrade: Double?
    @Published private(set) var roadTrainerConfirmedResistance: Double?
    // Virtual model selection associated with a matching load ACK, never a
    // report that the physical trainer has a mechanical or native gear number.
    @Published private(set) var roadTrainerConfirmedGear: Int?
    private enum RoadTrainerPhase: Equatable { case control, prime, start, running, stopping }
    private struct RoadTrainerSession {
        let session: UUID
        let trainer: UUID
        var mode: RoadTrainerMode
        var cadenceSource: UUID?
        var powerSource: UUID?
        var powerRange: FTMSValueRange?
        var resistanceRange: FTMSValueRange?
        var phase: RoadTrainerPhase
        var authorization: WorkoutTrainerAuthorization?
        var pendingToken: UUID?
        var pendingGear: Int?
        var requestedWatts: Double = 0
        var requestedGrade: Double = 0
        var requestedResistanceFraction: Double = 0
        var requestedGear: Int = 1
        var inputAt: TimeInterval
        var ramp: RoadTrainerPowerRamp?
        var resistanceRamp: RoadTrainerResistanceRamp?
        var simulationRamp = RoadTrainerSimulationRamp()
        var rejectedModes: Set<RoadTrainerMode> = []
    }
    private var roadTrainer: RoadTrainerSession?
    private var roadTrainerWatchdog: DispatchSourceTimer?
    private var trainerAuthorizationGeneration = UUID()
    private var trainerPendingToken: UUID?
    private var trainerWriteConfirmed = false
    private var trainerDeferredResponse: FTMSControlResponse?
    var currentWorkoutTrainerAuthorization: WorkoutTrainerAuthorization? {
        guard let id = trainerDeviceID, trainerTransportReady, trainerHasControl,
              trainerIsRunning, trainerStopGate.permitsOrdinaryCommands else { return nil }
        return WorkoutTrainerAuthorization(trainer: id, generation: trainerAuthorizationGeneration)
    }
    var trainerTransportReady: Bool {
        guard let id = trainerDeviceID else { return false }
        return readyFTMSControlPoint(id) != nil
    }
    var trainerOrdinaryControlsReady: Bool {
        trainerTransportReady && trainerHasControl && !trainerCommandInFlight && trainerStopGate.permitsOrdinaryCommands && workoutTrainerOwnership.session == nil
    }
    var trainerCanStart: Bool {
        trainerTransportReady && trainerHasControl && !trainerCommandInFlight && workoutTrainerOwnership.session == nil &&
            (trainerStopGate.state == .idle || trainerStopGate.state == .confirmed)
    }
    var trainerCanRequestControl: Bool {
        trainerTransportReady && !trainerHasControl && !trainerCommandInFlight &&
            (trainerStopGate.state == .idle || trainerStopGate.state == .confirmed)
    }
    var trainerCanAcknowledgeManualStop: Bool {
        trainerTransportReady && !trainerCommandInFlight &&
            trainerRecovery.owner != nil && trainerRecovery.owner == trainerDeviceID &&
            trainerStopGate.state == .manualRequired
    }
    var trainerCanReconnectAfterFault: Bool {
        guard let id = trainerRecovery.owner else { return false }
        return manager?.state == .poweredOn &&
            trainerRecovery.permitsReconnect(id, quarantined: trainerQuarantinedIDs.contains(id),
                connected: peripherals[id]?.state == .connected,
                assigned: desiredConnections.contains(id) && connectionAllowed(id), pending: trainerCommandInFlight)
    }
    @Published private(set) var trainerIsRunning = false
    @Published private(set) var trainerTargetResistance: Double?
    @Published private(set) var trainerTargetPower: Int?
    @Published private(set) var trainerTargetGrade: Double?
    // Keep release edges and the connection identity; down-only events cannot
    // safely drive a held shifter. These events never send FTMS commands.
    let indoorClickInputs = PassthroughSubject<IndoorClickInput, Never>()
    let indoorClickInvalidations = PassthroughSubject<Void, Never>()
    private var clickInputSessions: [UUID: UUID] = [:]
    @Published private(set) var clickStatus = "Keine Click-Controller verbunden"

    var wheelCircumferenceMeters = 2.105

    private var manager: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var records: [UUID: SensorDeviceSnapshot] = [:]
    private var desiredConnections: Set<UUID> = []
    private var forgetPolicy = SensorForgetStore.load()
    // Keep only the existing transport long enough to finish its ordered Stop.
    // This never permits reconnecting or ordinary commands for a forgotten device.
    private var pendingForgottenTrainerID: UUID?
    private var activeBikeProfileID: UUID?
    private var bikeBindings: [UUID: BikeSensorBinding]?
    private var appliedBikeConfiguration: BikeSensorConfiguration?
    private var applyingBikeConfiguration = false
    var onBikeConfigurationChanged: ((UUID, BikeSensorConfiguration) -> Void)?

    var canSwitchBikeProfile: Bool { !trainerIsRunning && !trainerCommandInFlight && trainerRecovery.owner == nil && trainerRecoveryJournal.incident == nil && !trainerRecoveryJournal.storageUnavailable && workoutTrainerOwnership.session == nil }

    func isConnectionRequested(_ id: UUID) -> Bool {
        desiredConnections.contains(id) && !forgetPolicy.isForgotten(id)
    }

    func isDeviceForgotten(_ id: UUID) -> Bool {
        forgetPolicy.isForgotten(id)
    }

    func isForgettingDevice(_ id: UUID) -> Bool {
        pendingForgottenTrainerID == id
    }

    private func connectionAllowed(_ id: UUID) -> Bool {
        if forgetPolicy.isForgotten(id) {
            return pendingForgottenTrainerID == id && peripherals[id]?.state == .connected
        }
        return bikeBindings != nil ? desiredConnections.contains(id) : !manuallyExcluded.contains(id)
    }

    private func reconnectIDs() -> Set<UUID> {
        if bikeBindings != nil { return forgetPolicy.eligible(desiredConnections) }
        return forgetPolicy.eligible(Set(rememberedIDs.filter { !manuallyExcluded.contains($0) }))
    }

    func currentBikeSensorConfiguration() -> BikeSensorConfiguration {
        let ids = forgetPolicy.eligible(bikeBindings.map { Set($0.keys) } ?? reconnectIDs().union(desiredConnections))
        let bindings = ids.map { id -> BikeSensorBinding in
            let saved = bikeBindings?[id]
            let record = records[id]
            let name = record?.name
            let validName = name != nil && name != "Unbekanntes Gerät" && name != "Sensor"
            return BikeSensorBinding(id: id,
                name: validName ? (name ?? "Sensor") : (saved?.name ?? peripherals[id]?.name ?? "Sensor"),
                services: record?.services.isEmpty == false ? (record?.services ?? []) : (saved?.services ?? []))
        }
        var config = BikeSensorConfiguration(devices: bindings)
        for metric in SensorMetricKind.allCases {
            config.preferredSources[metric.rawValue] = sourcePreferences.preferredDeviceID(for: metric)
        }
        config.preferredTrainerID = preferredTrainerID
        config.clickLeftID = clickRegistry.id(for: .left)
        config.clickRightID = clickRegistry.id(for: .right)
        return config.normalized()
    }

    private func persistBikeConfiguration() {
        guard !applyingBikeConfiguration, let id = activeBikeProfileID else { return }
        let config = currentBikeSensorConfiguration()
        guard config.isValid, config != appliedBikeConfiguration else { return }
        appliedBikeConfiguration = config
        onBikeConfigurationChanged?(id, config)
    }

    /// Install the complete profile before reconnecting. This is also used
    /// at initialization, before CoreBluetooth delivers restoration callbacks.
    func applyBikeProfile(_ profile: BikeProfile?) {
        if let profile { useWheelCircumference(meters: profile.wheelCircumferenceMeters) }
        let nextID = profile?.id
        if nextID == nil && activeBikeProfileID == nil { return }
        var config = (profile?.sensorConfiguration ?? (nextID == nil
            ? BikeSensorConfiguration() : currentBikeSensorConfiguration())).normalized()
        for id in config.deviceIDs where forgetPolicy.isForgotten(id) { config.remove(id) }
        guard nextID != activeBikeProfileID || config != appliedBikeConfiguration else { return }
        guard trainerRecovery.owner == nil, workoutTrainerOwnership.session == nil else { return }
        // Initial profile bindings are restored before the pending-stop latch;
        // this permits reconnecting that same trainer without granting control.
        guard manager == nil || nextID == activeBikeProfileID || canSwitchBikeProfile else { return }

        invalidateIndoorClickInputs()
        applyingBikeConfiguration = true
        defer { applyingBikeConfiguration = false }
        let previous = desiredConnections.union(reconnectIDs())
        activeBikeProfileID = nextID
        bikeBindings = Dictionary(uniqueKeysWithValues: config.devices.map { ($0.id, $0) })
        appliedBikeConfiguration = config
        desiredConnections = config.deviceIDs
        var preferences = SensorSourcePreferences()
        for metric in SensorMetricKind.allCases {
            preferences.setPreferredDeviceID(config.preferredSources[metric.rawValue], for: metric)
        }
        sourcePreferences = preferences
        preferredTrainerID = config.preferredTrainerID
        clickRegistry = ClickControllerRegistry()
        if let id = config.clickLeftID { try? clickRegistry.assign(id, to: .left) }
        if let id = config.clickRightID { try? clickRegistry.assign(id, to: .right) }
        for id in Array(records.keys) {
            records[id]?.clickSide = clickRegistry.side(for: id)?.label
        }

        if let trainer = trainerDeviceID, trainer != preferredTrainerID {
            clearTrainerSelection(deviceID: trainer)
        }
        for id in config.connectionsToRemove(from: previous) {
            cancelSensorBootstrap(id)
            clickReconnectTasks.removeValue(forKey: id)?.cancel()
            cancelClickDeadline(id)
            nextAutoAttempt.removeValue(forKey: id)
            revolutionStates.removeValue(forKey: id)
            roadCrankEvidence.removeValue(forKey: id)
            if let peripheral = peripherals[id], manager?.state == .poweredOn,
               peripheral.state == .connected || peripheral.state == .connecting {
                manager.cancelPeripheralConnection(peripheral)
            }
        }
        // Filter sources immediately, not only after asynchronous disconnect.
        for metric in SensorMetricKind.allCases { recalculate(metric) }
        if let source = resistanceSource, !desiredConnections.contains(source) {
            resistanceLevel = nil; resistanceSource = nil
        }
        if let trainer = preferredTrainerID, trainerDeviceID != trainer,
           peripherals[trainer]?.state == .connected, records[trainer]?.canControlFTMS == true {
            selectTrainer(trainer, explicit: false)
        }
        if manager?.state == .poweredOn { maintainKnownConnections() }
        publishDevices()
    }

    private func rememberBikeBinding(_ id: UUID) {
        guard bikeBindings != nil, desiredConnections.contains(id), !forgetPolicy.isForgotten(id) else { return }
        if bikeBindings?[id] == nil, (bikeBindings?.count ?? 0) >= 64 {
            desiredConnections.remove(id)
            if let peripheral = peripherals[id] { manager.cancelPeripheralConnection(peripheral) }
            status = "Maximal 64 Sensoren pro Fahrrad"
            return
        }
        let saved = bikeBindings?[id]
        let record = records[id]
        let name = record?.name
        bikeBindings?[id] = BikeSensorBinding(id: id,
            name: String(((name != nil && name != "Unbekanntes Gerät") ? name : saved?.name) ?? "Sensor").prefix(160).description,
            services: Array((record?.services ?? saved?.services ?? []).prefix(32)))
        persistBikeConfiguration()
    }

    private var manuallyExcluded = Set((UserDefaults.standard.stringArray(forKey: "sensorAutoConnectExcluded") ?? []).compactMap(UUID.init(uuidString:)))
    private var preferredTrainerID = UserDefaults.standard.string(forKey: "sensorPreferredTrainerID").flatMap(UUID.init(uuidString:))
    private var reconnectTimer: DispatchSourceTimer?
    private var heartRateExpiryTimer: DispatchSourceTimer?
    private var healthVitalsSubscription: AnyCancellable?
    private var watchPulseSubscription: AnyCancellable?
    private var proAccessSubscription: AnyCancellable?
    // BLE and trainer decisions are serialized on the main queue. Read the
    // current entitlement at the command boundary, never a cached menu flag.
    private let trainerProAccessProvider: () -> Bool = {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            ProAccessStore.shared.allows(.indoorTraining)
        }
    }
    private var foregroundActive = true
    private var nextAutoAttempt: [UUID: Date] = [:]
    private var publishPending = false

    private func persistExclusions() {
        UserDefaults.standard.set(manuallyExcluded.map(\.uuidString), forKey: "sensorAutoConnectExcluded")
    }

    // Only previously paired devices are eligible. CoreBluetooth owns the
    // asynchronous connection request while a peripheral sleeps.
    func setForegroundActive(_ active: Bool) {
        foregroundActive = active
        if !active, let session = roadTrainerSession {
            stopRoadTrainerControl(session: session, reason: "App nicht aktiv – Trainerkopplung angehalten")
        }
        if active { startAutoReconnect(); resumeSensorBootstrapRetries() }
        else {
            suspendSensorBootstrapRetries()
            reconnectTimer?.cancel(); reconnectTimer = nil
            if manager?.isScanning == true { manager.stopScan() }
        }
    }

    /// Actual app visibility is independent of BLE's background-recording
    /// lifetime. Health is queried only under the monitor's explicit opt-in.
    func setHealthForegroundActive(_ active: Bool) {
        healthVitals.setForegroundActive(active)
        heartRateExpiryTimer?.cancel()
        heartRateExpiryTimer = nil
        if active {
            healthVitals.start()
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.refreshHeartRate() }
            heartRateExpiryTimer = timer
            timer.resume()
        }
        refreshHeartRate()
    }

    func setHeartRateSourceMode(_ mode: HeartRateSourceMode) {
        guard mode != heartRateSourceMode else { return }
        heartRateSourceMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.heartRateSourceModeKey)
        refreshHeartRate()
    }

    private func startAutoReconnect() {
        guard foregroundActive, manager?.state == .poweredOn else { return }
        if reconnectTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 8, repeating: 8, leeway: .seconds(2))
            timer.setEventHandler { [weak self] in self?.maintainKnownConnections() }
            reconnectTimer = timer
            timer.resume()
        }
        maintainKnownConnections()
    }

    private func maintainKnownConnections() {
        guard foregroundActive, manager.state == .poweredOn else { return }
        let eligible = reconnectIDs()
        if bikeBindings == nil { desiredConnections.formUnion(eligible) }
        let missing = eligible.filter { peripherals[$0] == nil }
        if !missing.isEmpty {
            for p in manager.retrievePeripherals(withIdentifiers: Array(missing)) {
                peripherals[p.identifier] = p
                p.delegate = self
                ensureRecord(for: p, name: p.name, rssi: 0)
                if isClickName(p.name), !isTrainer(p.identifier) { markClick(p.identifier, suggestedSide: nil) }
                if p.state == .connected, connectionAllowed(p.identifier) {
                    prepareConnectedClickDiscovery(p)
                    beginSensorDiscovery(p)
                }
            }
        }
        for id in eligible {
            guard let p = peripherals[id] else { continue }
            attemptKnownConnection(p)
        }
        let needsDiscovery = eligible.contains { id in
            guard let p = peripherals[id] else { return true }
            return p.state != .connected
        }
        if needsDiscovery && !manager.isScanning {
            manager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        } else if !needsDiscovery && manager.isScanning && !manualScanActive {
            manager.stopScan()
        }
        reconcileTrainerSelection()
        publishDevices()
    }

    private var manualScanActive = false
    private func attemptKnownConnection(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard foregroundActive, !forgetPolicy.isForgotten(id), desiredConnections.contains(id), connectionAllowed(id),
              manager.state == .poweredOn, peripheral.state == .disconnected,
              clickReconnectTasks[id] == nil,
              Date() >= (nextAutoAttempt[id] ?? .distantPast) else { return }
        nextAutoAttempt[id] = Date().addingTimeInterval(8)
        records[id]?.connectionState = "Verbindet"
        if records[id]?.isClick == true {
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .connecting)
            clickSessions[id] = session
            updateClickSnapshot(id)
        }
        manager.connect(peripheral)
    }
    private var rememberedIDs: [UUID] = (UserDefaults.standard.stringArray(forKey: "sensorHistoryIDs") ?? []).compactMap(UUID.init(uuidString:))
    private func remember(_ id: UUID) {
        guard !forgetPolicy.isForgotten(id) else { return }
        rememberedIDs.removeAll { $0 == id }
        rememberedIDs.insert(id, at: 0)
        UserDefaults.standard.set(rememberedIDs.map(\.uuidString), forKey: "sensorHistoryIDs")
    }
    private func isTrainer(_ id: UUID) -> Bool {
        guard let record = records[id] else { return false }
        return record.services.contains("FTMS")
    }
    private func removeClickClassification(_ id: UUID) {
        if records[id]?.isClick == true { invalidateIndoorClickInputs() }
        cancelClickDeadline(id)
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        records[id]?.isClick = false
        records[id]?.clickIssue = nil
        records[id]?.clickPhase = nil
        records[id]?.clickSide = nil
        records[id]?.clickDiagnostics = nil
        clickReceptionDiagnostics.removeValue(forKey: id)
        clickReconnectInputGates.removeValue(forKey: id)
        let serviceNames = ClickServicePresentationPolicy.names(records[id]?.services ?? [], isTrainer: true)
        records[id]?.services = serviceNames
    }
    private func retrySensor(_ peripheral: CBPeripheral) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak peripheral] in
            guard let self, let peripheral, self.desiredConnections.contains(peripheral.identifier),
                  self.foregroundActive, self.connectionAllowed(peripheral.identifier),
                  self.manager.state == .poweredOn, self.peripherals[peripheral.identifier] === peripheral,
                  peripheral.state == .disconnected else { return }
            self.manager.connect(peripheral)
        }
    }

    private var sensorBootstrapRetryPolicies: [UUID: SensorBootstrapRetryPolicy] = [:]
    private var sensorBootstrapRetryTasks: [UUID: [SensorBootstrapOperation: DispatchWorkItem]] = [:]
    private var sensorBootstrapResumeIDs: Set<UUID> = []

    private func sensorBootstrapEligible(_ peripheral: CBPeripheral) -> Bool {
        let id = peripheral.identifier
        return isCurrentConnectedPeripheral(peripheral) && !forgetPolicy.isForgotten(id) &&
            (desiredConnections.contains(id) || reconnectIDs().contains(id))
    }

    private func sensorBootstrapObjectIsCurrent(_ peripheral: CBPeripheral,
                                                service: CBService?, characteristic: CBCharacteristic?) -> Bool {
        guard sensorBootstrapEligible(peripheral) else { return false }
        if let service, peripheral.services?.contains(where: { $0 === service }) != true { return false }
        if let characteristic {
            guard let owner = characteristic.service,
                  peripheral.services?.contains(where: { $0 === owner }) == true,
                  owner.characteristics?.contains(where: { $0 === characteristic }) == true else { return false }
            if let service, owner !== service { return false }
        }
        return true
    }

    private func cancelSensorBootstrap(_ id: UUID) {
        sensorBootstrapRetryTasks.removeValue(forKey: id)?.values.forEach { $0.cancel() }
        sensorBootstrapRetryPolicies.removeValue(forKey: id)
        sensorBootstrapResumeIDs.remove(id)
    }

    private func suspendSensorBootstrapRetries() {
        for id in Array(sensorBootstrapRetryTasks.keys) {
            guard sensorBootstrapRetryTasks[id]?.isEmpty == false else { continue }
            cancelSensorBootstrap(id)
            sensorBootstrapResumeIDs.insert(id)
        }
    }

    private func resumeSensorBootstrapRetries() {
        let ids = sensorBootstrapResumeIDs
        sensorBootstrapResumeIDs.removeAll()
        for id in ids {
            guard let peripheral = peripherals[id], sensorBootstrapEligible(peripheral) else { continue }
            beginSensorDiscovery(peripheral)
        }
    }

    private func beginSensorDiscovery(_ peripheral: CBPeripheral) {
        guard sensorBootstrapEligible(peripheral) else { return }
        let id = peripheral.identifier
        cancelSensorBootstrap(id)
        sensorBootstrapRetryPolicies[id] = SensorBootstrapRetryPolicy()
        peripheral.discoverServices(Self.supportedServices + Self.clickServices)
    }

    private func sensorBootstrapSucceeded(_ operation: SensorBootstrapOperation, deviceID: UUID) {
        sensorBootstrapRetryTasks[deviceID]?.removeValue(forKey: operation)?.cancel()
        sensorBootstrapRetryPolicies[deviceID]?.succeeded(operation)
    }

    private func scheduleSensorBootstrapRetry(_ peripheral: CBPeripheral, operation: SensorBootstrapOperation,
                                               service: CBService? = nil, characteristic: CBCharacteristic? = nil) {
        guard sensorBootstrapObjectIsCurrent(peripheral, service: service, characteristic: characteristic) else { return }
        let id = peripheral.identifier
        guard foregroundActive else { sensorBootstrapResumeIDs.insert(id); return }
        guard var policy = sensorBootstrapRetryPolicies[id] else { return }
        guard let ticket = policy.retry(operation) else {
            if policy.exhausted(operation) {
                status = "Sensor-Einrichtung nach drei Wiederholungen nicht vollständig – erneut verbinden"
            }
            return
        }
        sensorBootstrapRetryPolicies[id] = policy
        let task = DispatchWorkItem { [weak self, weak peripheral, weak service, weak characteristic] in
            guard let self, let peripheral else { return }
            self.performSensorBootstrapRetry(ticket, peripheral: peripheral,
                                              service: service, characteristic: characteristic)
        }
        sensorBootstrapRetryTasks[id, default: [:]][operation] = task
        status = "Sensor-Einrichtung wird erneut versucht (\(ticket.attempt)/3)"
        DispatchQueue.main.asyncAfter(deadline: .now() + ticket.delay, execute: task)
    }

    private func performSensorBootstrapRetry(_ ticket: SensorBootstrapRetryPolicy.Ticket,
                                              peripheral: CBPeripheral, service: CBService?,
                                              characteristic: CBCharacteristic?) {
        let id = peripheral.identifier
        guard foregroundActive,
              sensorBootstrapObjectIsCurrent(peripheral, service: service, characteristic: characteristic),
              var policy = sensorBootstrapRetryPolicies[id], policy.claim(ticket) else { return }
        sensorBootstrapRetryPolicies[id] = policy
        sensorBootstrapRetryTasks[id]?.removeValue(forKey: ticket.operation)?.cancel()
        switch ticket.operation {
        case .services:
            peripheral.discoverServices(Self.supportedServices + Self.clickServices)
        case let .characteristics(identity):
            guard let service, ObjectIdentifier(service) == identity else { return }
            peripheral.discoverCharacteristics(nil, for: service)
        case let .read(identity):
            guard let characteristic, ObjectIdentifier(characteristic) == identity,
                  characteristic.properties.contains(.read),
                  ["2ACC", "2AD5", "2AD6", "2AD8"].contains(characteristic.uuid.uuidString.uppercased()),
                  characteristic.service?.uuid == CBUUID(string: "1826") else { return }
            peripheral.readValue(for: characteristic)
        case let .subscribe(identity):
            guard let characteristic, ObjectIdentifier(characteristic) == identity,
                  characteristic.uuid == CBUUID(string: "2AD9"),
                  ftmsControlPoints[id] === characteristic,
                  characteristic.properties.contains(.write), characteristic.properties.contains(.indicate) else { return }
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    /// Only FTMS metadata is retryable. Event channels and optional DIS/battery
    /// reads must never trigger cached ACK reads, reconnects or control writes.
    private func handleSensorMetadataRead(_ peripheral: CBPeripheral,
                                          characteristic: CBCharacteristic, error: Error?) -> Bool {
        guard ["2ACC", "2AD5", "2AD6", "2AD8"].contains(characteristic.uuid.uuidString.uppercased()) else { return false }
        guard sensorBootstrapObjectIsCurrent(peripheral, service: nil, characteristic: characteristic),
              characteristic.service?.uuid == CBUUID(string: "1826") else { return true }
        let operation = SensorBootstrapOperation.read(ObjectIdentifier(characteristic))
        if error == nil, let data = characteristic.value {
            do {
                let id = peripheral.identifier
                switch characteristic.uuid.uuidString.uppercased() {
                case "2ACC": ftmsCapabilities[id] = try FTMSControlCodec.targetCapabilities(data)
                case "2AD5": ftmsInclinationRanges[id] = try FTMSControlCodec.valueRange(data, resolution: 0.1)
                case "2AD6": ftmsResistanceRanges[id] = try FTMSControlCodec.valueRange(data, resolution: 0.1)
                case "2AD8": ftmsPowerRanges[id] = try FTMSControlCodec.valueRange(data, resolution: 1)
                default: return true
                }
                sensorBootstrapSucceeded(operation, deviceID: id)
                if trainerDeviceID == id { publishTrainerMetadata(for: id) }
                publishDevices()
                return true
            } catch {
                // A truncated/invalid metadata value is not a successful read.
                // Keep the same bounded budget until a valid value is decoded.
            }
        }
        if characteristic.properties.contains(.read) {
            scheduleSensorBootstrapRetry(peripheral, operation: operation, characteristic: characteristic)
        }
        return true
    }

    private var revolutionStates: [UUID: [BikeRevolutionProfile: BikeRevolutionTracker]] = [:]
    private var roadCrankEvidence: [UUID: [BikeRevolutionProfile: RoadTrainerCrankEvidence]] = [:]
    private var heartRateSource: UUID?
    private var bluetoothHeartRateReadings: [UUID: VitalReading] = [:]
    private var cadenceSource: UUID?
    private var powerSource: UUID?
    private var speedSource: UUID?
    private var batterySource: UUID?
    private var balanceSource: UUID?
    private var resistanceSource: UUID?
    private var temperatureSource: UUID?
    private var energySource: UUID?
    private var metricUpdateTimes: [SensorMetricKind: [UUID: Date]] = [:]
    // Control freshness follows actual BLE receipt on a monotonic clock.
    // Reading the UI or polling the model never refreshes this timestamp.
    private var metricReceiveUptimes: [SensorMetricKind: [UUID: TimeInterval]] = [:]
    private var cadenceUpdatedAt: Date?
    private var powerUpdatedAt: Date?
    private var temperatureUpdatedAt: Date?
    private var ftmsControlPoints: [UUID: CBCharacteristic] = [:]
    private var ftmsStatusCharacteristics: [UUID: CBCharacteristic] = [:]
    private var ftmsIndicationGates: [UUID: FTMSIndicationGate] = [:]

    private func readyFTMSControlPoint(_ id: UUID) -> CBCharacteristic? {
        guard manager?.state == .poweredOn, connectionAllowed(id),
              peripherals[id]?.state == .connected, !trainerQuarantinedIDs.contains(id),
              records[id]?.canControlFTMS == true, let point = ftmsControlPoints[id],
              ftmsIndicationGates[id]?.ready(ObjectIdentifier(point),
                  writable: point.properties.contains(.write),
                  indicatable: point.properties.contains(.indicate),
                  notifying: point.isNotifying) == true else { return nil }
        return point
    }

    private func isCurrentFTMSCallback(_ peripheral: CBPeripheral, _ characteristic: CBCharacteristic) -> Bool {
        let id = peripheral.identifier
        return manager?.state == .poweredOn && connectionAllowed(id) &&
            peripherals[id] === peripheral && peripheral.state == .connected &&
            ftmsControlPoints[id] === characteristic
    }

    private func isCurrentFTMSStatusCallback(_ peripheral: CBPeripheral, _ characteristic: CBCharacteristic) -> Bool {
        guard isCurrentConnectedPeripheral(peripheral),
              ftmsStatusCharacteristics[peripheral.identifier] === characteristic,
              characteristic.uuid == CBUUID(string: "2ADA"), characteristic.isNotifying,
              characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate),
              let service = characteristic.service, service.uuid == CBUUID(string: "1826"),
              peripheral.services?.contains(where: { $0 === service }) == true,
              service.characteristics?.contains(where: { $0 === characteristic }) == true else { return false }
        return true
    }

    private func recordTrainerProtocol(_ message: String) {
        trainerProtocolSequence = min(9_999, trainerProtocolSequence + 1)
        let entry = "#\(trainerProtocolSequence) " + String(message.prefix(180))
        trainerProtocolDiagnostics = Array((trainerProtocolDiagnostics + [entry]).suffix(12))
    }

    private func receiveTrainerStatus(_ data: Data, peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        guard trainerDeviceID == peripheral.identifier,
              isCurrentFTMSStatusCallback(peripheral, characteristic) else { return }
        // Only standard status opcode/parameter metadata; no device identifiers or payload history.
        let code = data.prefix(2).map { String(format: "%02X", $0) }.joined(separator: " ")
        recordTrainerProtocol("Status [\(code)] bei \(trainerPendingCommand?.title ?? "keinem offenen Befehl")")
        do {
            try handleTrainerStatus(FTMSControlCodec.machineStatus(data), deviceID: peripheral.identifier)
        } catch {
            recordTrainerProtocol("Ungültiger FTMS-Status · \(data.count) Byte")
        }
    }
    private var ftmsCapabilities: [UUID: FTMSTargetCapabilities] = [:]
    private var ftmsResistanceRanges: [UUID: FTMSValueRange] = [:]
    private var ftmsInclinationRanges: [UUID: FTMSValueRange] = [:]
    private var ftmsPowerRanges: [UUID: FTMSValueRange] = [:]
    private var trainerPendingCommand: FTMSControlCommand?
    private var trainerCommandTimeout: DispatchWorkItem?
    private var clickRegistry = ClickControllerRegistry()
    private var clickSuggestedSides: [UUID: ClickControllerSide] = [:]
    private var clickSessions: [UUID: ClickSessionMachine] = [:]
    private var clickTrackers: [UUID: ClickButtonTracker] = [:]
    private var clickPacketRecovery = ClickPacketRecoveryPolicy()
    private var clickReceptionDiagnostics: [UUID: ClickReceptionDiagnostics] = [:]
    private var clickReconnectInputGates: [UUID: ClickReconnectInputGate] = [:]
    private var clickReconnectPolicies: [UUID: ClickReconnectPolicy] = [:]
    private var clickWriteCharacteristics: [UUID: CBCharacteristic] = [:]
    private var clickSubscribedUUIDs: [UUID: Set<String>] = [:]
    private var clickWriteQueues: [UUID: [Data]] = [:]
    private var clickDeadlines: [UUID: DispatchWorkItem] = [:]
    private var clickReconnectTasks: [UUID: DispatchWorkItem] = [:]

    private static let clickServices = [
        CBUUID(string: ClickGATT.service), CBUUID(string: ClickGATT.legacyService)
    ]
    private static let clickNotificationUUIDs = Set([
        ClickGATT.notify.uppercased(), ClickGATT.indicate.uppercased()
    ])
    private static let clickRegistryDefaultsKey = "streckenschmiede.click-controller-registry.v1"
    private static let heartRateSourceModeKey = "bikexercise.heart-rate-source-mode.v1"

    private static let supportedServices: [CBUUID] = [
        CBUUID(string: "180D"), CBUUID(string: "1816"), CBUUID(string: "1818"),
        CBUUID(string: "1826"), CBUUID(string: "180F"), CBUUID(string: "180A"),
        CBUUID(string: "181A"), CBUUID(string: "1819")
    ]

    override init() {
        sourcePreferences = SensorSourcePreferenceStore.load()
        healthVitals = HealthVitalsMonitor()
        watchPulse = WatchHeartRateMonitor.shared
        heartRateSourceMode = UserDefaults.standard.string(forKey: Self.heartRateSourceModeKey)
            .flatMap(HeartRateSourceMode.init(rawValue:)) ?? .automatic
        super.init()
        // objectWillChange fires before the monitor stores its new value.
        // Read it on the next main turn and forward non-pulse changes as well.
        healthVitalsSubscription = healthVitals.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                self?.refreshHeartRate()
                self?.objectWillChange.send()
            }
        }
        watchPulseSubscription = watchPulse.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                self?.refreshHeartRate()
                self?.objectWillChange.send()
            }
        }
        restoreClickRegistry()
        if let library = try? BikeProfileStore.load(), let profile = library.activeProfile {
            applyBikeProfile(profile)
        }
        restorePersistedTrainerRecovery()
        manager = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "de.p1337.Streckenschmiede.SensorHub"]
        )
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let access = ProAccessStore.shared
            self.proAccessSubscription = access.$state.map(\.hasPro).removeDuplicates().sink { [weak self] allowed in
                // Use the delivered state: @Published emits before storing it.
                if !allowed { self?.revokeProTrainerAccess() }
            }
        }
    }

    func preferredSourceID(for metric: SensorMetricKind) -> UUID? {
        sourcePreferences.preferredDeviceID(for: metric)
    }

    func setPreferredSource(_ deviceID: UUID?, for metric: SensorMetricKind) {
        if let deviceID, forgetPolicy.isForgotten(deviceID) { return }
        var updated = sourcePreferences
        updated.setPreferredDeviceID(deviceID, for: metric)
        sourcePreferences = updated
        if bikeBindings == nil { SensorSourcePreferenceStore.save(updated) }
        else { persistBikeConfiguration() }
        recalculate(metric)
    }

    func sourceName(for metric: SensorMetricKind) -> String? {
        if metric == .heartRate { return currentHeartRateReading?.sourceName }
        return sourceID(for: metric).flatMap { records[$0]?.name }
    }

    func devicesSupporting(_ metric: SensorMetricKind) -> [SensorDeviceSnapshot] {
        devices.filter { device in
            if let bikeBindings, bikeBindings[device.id] == nil { return false }
            switch metric {
            case .heartRate: return device.services.contains("Puls") || device.services.contains("FTMS")
            case .cadence: return device.services.contains("Tempo/Kadenz") || device.services.contains("Leistung") || device.services.contains("FTMS")
            case .power, .pedalBalance: return device.services.contains("Leistung") || device.services.contains("FTMS")
            case .speed: return device.services.contains("Tempo/Kadenz") || device.services.contains("Leistung") || device.services.contains("FTMS")
            case .temperature: return device.services.contains("Umgebung")
            case .battery: return device.services.contains("Batterie")
            case .totalEnergy: return device.services.contains("FTMS")
            }
        }
    }

    func source(for field: RideDataField) -> RideMetricSource {
        if field == .heartRate {
            guard let reading = currentHeartRateReading else { return .unavailable }
            if reading.transport == .health {
                return RideMetricSource(kind: .appleHealth, deviceName: reading.sourceName)
            }
            if reading.transport == .watch {
                return RideMetricSource(kind: .appleWatch, deviceName: reading.sourceName)
            }
            let deviceID = UUID(uuidString: reading.sourceID)
            return .connectedSensor(name: reading.sourceName,
                isFTMS: deviceID.flatMap { records[$0] }?.services.contains("FTMS") == true)
        }
        let sourceID: UUID?
        switch field {
        case .heartRate: sourceID = heartRateSource
        case .cadence: sourceID = cadenceSource
        case .power: sourceID = powerSource
        case .powerBalance: sourceID = balanceSource
        case .temperature: sourceID = temperatureSource
        case .sensorBattery: sourceID = batterySource
        case .calories: sourceID = energySource
        default:
            return RideMetricSource.builtIn(field.sourceKind)
        }

        guard let sourceID, let record = records[sourceID] else {
            return .unavailable
        }
        return .connectedSensor(
            name: record.name,
            isFTMS: record.services.contains("FTMS")
        )
    }

    func useWheelCircumference(meters: Double) {
        guard meters.isFinite, (0.5...4).contains(meters),
              abs(wheelCircumferenceMeters - meters) > 0.000001 else { return }
        wheelCircumferenceMeters = meters
        revolutionStates.removeAll()
        roadCrankEvidence.removeAll()
        for id in Array(records.keys) where records[id]?.services.contains("Tempo/Kadenz") == true ||
                records[id]?.services.contains("Leistung") == true {
            records[id]?.speedKmh = nil
            metricUpdateTimes[.speed]?.removeValue(forKey: id)
        }
        recalculate(.speed)
        publishDevices()
    }

    func recordingSnapshot(at timestamp: Date) -> RideSensorSnapshot {
        let heartRate = resolvedHeartRate(at: timestamp)
        var snapshot = RideSensorSnapshotPolicy.snapshot(
            at: timestamp,
            heartRateBpm: heartRate.map { Int($0.value.rounded()) },
            heartRateUpdatedAt: heartRate?.endDate,
            cadenceRpm: cadenceRpm,
            cadenceUpdatedAt: cadenceUpdatedAt,
            powerWatts: powerWatts,
            powerUpdatedAt: powerUpdatedAt,
            temperatureCelsius: temperatureCelsius,
            temperatureUpdatedAt: temperatureUpdatedAt
        )
        if snapshot.heartRateBpm != nil, let heartRate {
            snapshot.heartRateIsDirectBluetooth = heartRate.transport == .bluetooth
            snapshot.heartRateMeasuredStart = heartRate.startDate
            snapshot.heartRateMeasuredEnd = heartRate.endDate
        }
        if snapshot.cadenceRpm != nil { snapshot.cadenceMeasuredAt = cadenceUpdatedAt }
        if snapshot.powerWatts != nil { snapshot.powerMeasuredAt = powerUpdatedAt }
        return snapshot
    }

    func assignClick(_ id: UUID, to side: ClickControllerSide) {
        guard records[id]?.isClick == true, connectionAllowed(id) else { return }
        if let current = clickRegistry.side(for: id), current != side {
            clickRegistry.remove(current)
        }
        if let occupied = clickRegistry.id(for: side), occupied != id {
            records[occupied]?.clickSide = nil
            clickRegistry.remove(side)
        }
        do {
            try clickRegistry.assign(id, to: side)
            records[id]?.clickSide = side.label
            records[id]?.clickIssue = nil
            persistClickRegistry()
            publishDevices()
        } catch {
            records[id]?.clickIssue = "Click-Seite konnte nicht gespeichert werden"
            publishDevices()
        }
    }

    // CoreBluetooth may invalidate peripherals without a usable disconnect callback.
    // Preserve the physical-stop incident and pairing preferences, never the old control channel.
    private func invalidateBluetoothTransport() {
        for id in Array(sensorBootstrapRetryPolicies.keys) { cancelSensorBootstrap(id) }
        sensorBootstrapResumeIDs.removeAll()
        invalidateIndoorClickInputs()
        trainerAuthorizationGeneration = UUID()
        if let id = trainerDeviceID { clearTrainerSelection(deviceID: id) }
        else { clearTrainerProcedure(); trainerHasControl = false; trainerIsRunning = false }
        ftmsControlPoints.removeAll()
        ftmsStatusCharacteristics.removeAll()
        ftmsIndicationGates.removeAll()
        ftmsCapabilities.removeAll()
        ftmsResistanceRanges.removeAll()
        ftmsInclinationRanges.removeAll()
        ftmsPowerRanges.removeAll()
        // Quarantine stays until a real disconnect/recovery; radio loss is not a stop confirmation.
        reconnectTimer?.cancel()
        reconnectTimer = nil
        nextAutoAttempt.removeAll()
        manualScanActive = false
        clickDeadlines.values.forEach { $0.cancel() }
        clickDeadlines.removeAll()
        clickReconnectTasks.values.forEach { $0.cancel() }
        clickReconnectTasks.removeAll()
        clickWriteCharacteristics.removeAll()
        clickSubscribedUUIDs.removeAll()
        clickWriteQueues.removeAll()
        revolutionStates.removeAll()
        roadCrankEvidence.removeAll()
        bluetoothHeartRateReadings.removeAll()
        metricUpdateTimes.removeAll()
        metricReceiveUptimes.removeAll()
        for peripheral in peripherals.values { peripheral.delegate = nil }
        peripherals.removeAll()
        if let id = pendingForgottenTrainerID {
            pendingForgottenTrainerID = nil
            desiredConnections.remove(id)
        }
        for id in Array(records.keys) {
            records[id]?.connectionState = "Getrennt"
            records[id]?.canControlFTMS = false
            records[id]?.heartRateBpm = nil
            records[id]?.cadenceRpm = nil
            records[id]?.powerWatts = nil
            records[id]?.pedalBalancePercent = nil
            records[id]?.speedKmh = nil
            records[id]?.temperatureCelsius = nil
            records[id]?.batteryPercent = nil
            records[id]?.totalEnergyKcal = nil
            suspendClickButtonsForNotificationLoss(id)
            clickTrackers[id]?.reset()
            if records[id]?.isClick == true {
                var session = clickSessions[id] ?? ClickSessionMachine()
                _ = session.advance(to: .disconnected)
                clickSessions[id] = session
                updateClickSnapshot(id)
            }
        }
        for id in Array(records.keys) { clearLiveValues(from: id) }
        refreshHeartRate()
        publishDevices()
    }

    private func isCurrentConnectedPeripheral(_ peripheral: CBPeripheral) -> Bool {
        manager?.state == .poweredOn && peripherals[peripheral.identifier] === peripheral &&
            peripheral.state == .connected && connectionAllowed(peripheral.identifier)
    }

    private func isCurrentClickCallback(_ peripheral: CBPeripheral,
                                        _ characteristic: CBCharacteristic) -> Bool {
        guard isCurrentConnectedPeripheral(peripheral),
              records[peripheral.identifier]?.isClick == true, !isTrainer(peripheral.identifier),
              let service = characteristic.service, Self.clickServices.contains(service.uuid),
              peripheral.services?.contains(where: { $0 === service }) == true,
              service.characteristics?.contains(where: { $0 === characteristic }) == true else { return false }
        return true
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { invalidateBluetoothTransport() }
        switch central.state {
        case .poweredOn:
            status = "Bluetooth bereit"
            for peripheral in central.retrievePeripherals(withIdentifiers: rememberedIDs) {
                peripherals[peripheral.identifier] = peripheral
                peripheral.delegate = self
                ensureRecord(for: peripheral, name: peripheral.name, rssi: 0)
                if isClickName(peripheral.name), !isTrainer(peripheral.identifier) {
                    markClick(peripheral.identifier, suggestedSide: nil)
                }
                updateConnectionState(for: peripheral)
                if peripheral.state == .connected, connectionAllowed(peripheral.identifier) {
                    prepareConnectedClickDiscovery(peripheral)
                    beginSensorDiscovery(peripheral)
                }
            }
            startAutoReconnect()
            publishDevices()
        case .poweredOff: status = "Bluetooth ist ausgeschaltet"
        case .unauthorized: status = "Bluetooth-Zugriff nicht erlaubt"
        case .unsupported: status = "Bluetooth LE nicht unterstützt"
        case .resetting: status = "Bluetooth wird zurückgesetzt"
        case .unknown: status = "Bluetooth-Status unbekannt"
        @unknown default: status = "Bluetooth nicht verfügbar"
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] else {
            return
        }
        for peripheral in restored {
            if forgetPolicy.isForgotten(peripheral.identifier),
               pendingForgottenTrainerID == peripheral.identifier {
                // Preserve the exact existing transport until its terminal
                // procedure completes; restoration cannot replace that channel.
                continue
            }
            peripheral.delegate = self
            peripherals[peripheral.identifier] = peripheral
            guard !forgetPolicy.isForgotten(peripheral.identifier),
                  connectionAllowed(peripheral.identifier) else {
                central.cancelPeripheralConnection(peripheral); continue
            }
            desiredConnections.insert(peripheral.identifier)
            ensureRecord(for: peripheral, name: peripheral.name, rssi: 0)
            if isClickName(peripheral.name) { markClick(peripheral.identifier, suggestedSide: nil) }
            updateConnectionState(for: peripheral)
            if peripheral.state == .connected {
                prepareConnectedClickDiscovery(peripheral)
                beginSensorDiscovery(peripheral)
            }
        }
        status = "Sensorverbindungen wiederhergestellt"
    }

    func scan() {
        guard manager.state == .poweredOn else {
            status = "Bluetooth nicht bereit"
            return
        }
        guard !manualScanActive else { return }
        manualScanActive = true
        if manager.isScanning { manager.stopScan() }
        manager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        status = "Suche nach Fahrradsensoren"
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self else { return }
            self.manualScanActive = false
            self.manager.stopScan()
            self.maintainKnownConnections()
            if self.status == "Suche nach Fahrradsensoren" {
                self.status = self.devices.isEmpty
                    ? "Keine Bluetooth-Geräte gefunden"
                    : "\(self.devices.count) Geräte gefunden"
            }
        }
    }

    func forgetDevice(_ id: UUID, knownTrainer: Bool = false) {
        guard !forgetPolicy.isForgotten(id), pendingForgottenTrainerID != id else { return }
        cancelSensorBootstrap(id)
        let trainer = knownTrainer || isTrainer(id) || records[id]?.canControlFTMS == true ||
            trainerDeviceID == id || preferredTrainerID == id || trainerRecovery.owner == id
        let mustStop = trainerDeviceID == id &&
            (trainerIsRunning || trainerHasControl || trainerCommandInFlight ||
             workoutTrainerOwnership.trainer == id || trainerRecovery.owner == id)
        if mustStop, peripherals[id]?.state == .connected {
            pendingForgottenTrainerID = id
        }
        forgetPolicy.forget(id, trainer: trainer)
        SensorForgetStore.save(forgetPolicy)
        forgetSavedDeviceAssignments(id)
        invalidateIndoorClickInputs()
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        cancelClickDeadline(id)
        nextAutoAttempt.removeValue(forKey: id)
        if pendingForgottenTrainerID == id {
            emergencyStopTrainer()
            finishForgettingTrainerIfPossible()
            publishDevices()
            return
        }
        // A disconnected trainer's recovery latch is deliberately preserved.
        // Forgetting is never evidence that its physical stop was confirmed.
        finishForgettingDevice(id)
    }

    private func forgetSavedDeviceAssignments(_ id: UUID) {
        rememberedIDs.removeAll { $0 == id }
        UserDefaults.standard.set(rememberedIDs.map(\.uuidString), forKey: "sensorHistoryIDs")
        manuallyExcluded.insert(id)
        persistExclusions()
        bikeBindings?.removeValue(forKey: id)
        var preferences = sourcePreferences
        var legacyPreferences = SensorSourcePreferenceStore.load()
        for metric in SensorMetricKind.allCases {
            if preferences.preferredDeviceID(for: metric) == id {
                preferences.setPreferredDeviceID(nil, for: metric)
            }
            if legacyPreferences.preferredDeviceID(for: metric) == id {
                legacyPreferences.setPreferredDeviceID(nil, for: metric)
            }
        }
        sourcePreferences = preferences
        SensorSourcePreferenceStore.save(legacyPreferences)
        if preferredTrainerID == id { preferredTrainerID = nil }
        if UserDefaults.standard.string(forKey: "sensorPreferredTrainerID") == id.uuidString {
            UserDefaults.standard.removeObject(forKey: "sensorPreferredTrainerID")
        }
        if let side = clickRegistry.side(for: id) { clickRegistry.remove(side) }
        if let data = UserDefaults.standard.data(forKey: Self.clickRegistryDefaultsKey),
           var legacyRegistry = try? JSONDecoder().decode(ClickControllerRegistry.self, from: data),
           let side = legacyRegistry.side(for: id) {
            legacyRegistry.remove(side)
            if let encoded = try? JSONEncoder().encode(legacyRegistry) {
                UserDefaults.standard.set(encoded, forKey: Self.clickRegistryDefaultsKey)
            }
        }
        records[id]?.clickSide = nil
        persistBikeConfiguration()
    }

    private func finishForgettingTrainerIfPossible() {
        guard let id = pendingForgottenTrainerID else { return }
        if trainerStopGate.state == .manualRequired {
            // Remove pairing intent even when the trainer did not acknowledge.
            // Keep the unresolved physical-stop/recovery owner; no success is invented.
            recordTrainerRecovery(id)
            finishForgettingDevice(id)
            return
        }
        guard peripherals[id]?.state == .connected else {
            finishForgettingDevice(id)
            return
        }
        guard !trainerCommandInFlight, !trainerIsRunning,
              trainerStopGate.state == .confirmed,
              workoutTrainerOwnership.trainer != id, trainerRecovery.owner != id else { return }
        finishForgettingDevice(id)
    }

    private func finishForgettingDevice(_ id: UUID) {
        cancelSensorBootstrap(id)
        if pendingForgottenTrainerID == id { pendingForgottenTrainerID = nil }
        desiredConnections.remove(id)
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        cancelClickDeadline(id)
        nextAutoAttempt.removeValue(forKey: id)
        if trainerDeviceID == id { clearTrainerSelection(deviceID: id) }
        if let peripheral = peripherals[id], manager?.state == .poweredOn,
           peripheral.state == .connected || peripheral.state == .connecting {
            manager.cancelPeripheralConnection(peripheral)
        }
        bluetoothHeartRateReadings.removeValue(forKey: id)
        records[id]?.heartRateBpm = nil
        records[id]?.cadenceRpm = nil
        records[id]?.powerWatts = nil
        records[id]?.pedalBalancePercent = nil
        records[id]?.speedKmh = nil
        records[id]?.temperatureCelsius = nil
        records[id]?.totalEnergyKcal = nil
        records[id]?.connectionState = "Vergessen"
        clearLiveValues(from: id)
        for metric in SensorMetricKind.allCases { recalculate(metric) }
        refreshHeartRate()
        publishDevices()
        status = "Gerät vergessen · automatisches Verbinden deaktiviert"
    }

    func removeSensorAssignment(_ id: UUID) {
        guard trainerRecovery.owner != id, workoutTrainerOwnership.trainer != id else {
            trainerControlStatus = "Zuerst den unbestätigten Stopp dieses Trainers klären"
            return
        }
        if trainerDeviceID == id, trainerIsRunning || trainerCommandInFlight {
            trainerControlStatus = "Zuerst den Trainer anhalten und laufende Befehle abwarten"
            return
        }
        if records[id]?.isClick == true || trainerDeviceID == id {
            invalidateIndoorClickInputs()
        }
        cancelSensorBootstrap(id)
        desiredConnections.remove(id)
        if bikeBindings != nil {
            bikeBindings?.removeValue(forKey: id)
            var preferences = sourcePreferences
            for metric in SensorMetricKind.allCases where preferences.preferredDeviceID(for: metric) == id {
                preferences.setPreferredDeviceID(nil, for: metric)
            }
            sourcePreferences = preferences
            if preferredTrainerID == id { preferredTrainerID = nil }
            if let side = clickRegistry.side(for: id) { clickRegistry.remove(side) }
            records[id]?.clickSide = nil
            persistBikeConfiguration()
        } else {
            manuallyExcluded.insert(id)
            persistExclusions()
        }
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        cancelClickDeadline(id)
        if let peripheral = peripherals[id], manager.state == .poweredOn {
            manager.cancelPeripheralConnection(peripheral)
        }
        if trainerDeviceID == id { clearTrainerSelection(deviceID: id) }
        for metric in SensorMetricKind.allCases { recalculate(metric) }
        publishDevices()
    }

    func toggleConnection(_ id: UUID) {
        guard pendingForgottenTrainerID != id else {
            status = "Trainer-Stopp noch nicht bestätigt"
            return
        }
        let alreadyRequested = desiredConnections.contains(id)
        if !forgetPolicy.isForgotten(id),
           alreadyRequested || (bikeBindings == nil && peripherals[id]?.state == .connected) {
            removeSensorAssignment(id)
            return
        }
        guard let peripheral = peripherals[id], manager.state == .poweredOn else { return }
        forgetPolicy.explicitlyConnect(id)
        SensorForgetStore.save(forgetPolicy)
        manuallyExcluded.remove(id)
        persistExclusions()
        desiredConnections.insert(id)
        records[id]?.connectionState = peripheral.state == .connected ? "Verbunden" : "Verbindet"
        if records[id]?.isClick == true {
            clickReconnectPolicies[id] = ClickReconnectPolicy()
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .connecting)
            clickSessions[id] = session
            updateClickSnapshot(id)
        }
        publishDevices()
        if peripheral.state == .connected {
            prepareConnectedClickDiscovery(peripheral, newConnection: true)
            beginSensorDiscovery(peripheral)
        } else if peripheral.state == .disconnected {
            manager.connect(peripheral)
        }
    }

    /// Connection and FTMS selection are different states. Select the sole
    /// ready assigned trainer even before a preference has ever been saved.
    /// This performs no control request, start, or resistance write.
    private func reconcileTrainerSelection() {
        guard !forgetPolicy.requiresExplicitTrainerSelection else { return }
        let ready = Set(desiredConnections.filter { readyFTMSControlPoint($0) != nil })
        let knownTrainers = Set(desiredConnections.filter { isTrainer($0) || ftmsControlPoints[$0] != nil })
        let busy = trainerCommandInFlight ||
            (workoutTrainerOwnership.session != nil && trainerRecovery.owner == nil)
        guard let id = TrainerSelectionPolicy.candidate(readyDeviceIDs: ready, knownTrainerIDs: knownTrainers,
            current: trainerDeviceID, preferred: preferredTrainerID,
            recoveryOwner: trainerRecovery.owner, selectionBusy: busy) else { return }
        selectTrainer(id, explicit: false)
    }

    func selectTrainer(_ id: UUID, explicit: Bool = true) {
        if let pending = trainerRecoveryJournal.incident, pending.trainerID != id {
            trainerControlStatus = "Stopp des bisherigen Trainers ist noch offen – zuerst dieses Gerät sicher beenden"
            return
        }
        guard !forgetPolicy.isForgotten(id),
              explicit || !forgetPolicy.requiresExplicitTrainerSelection else { return }
        if let owner = workoutTrainerOwnership.trainer,
           owner != id || trainerDeviceID != nil || trainerRecovery.owner != id {
            trainerControlStatus = "Laufende Trainingssteuerung zuerst sicher beenden"
            return
        }
        guard trainerRecovery.permitsSelection(id) else {
            trainerControlStatus = "Stopp des bisherigen Trainers ist unbestätigt – zuerst dort manuell anhalten und neu verbinden"
            return
        }
        guard let peripheral = peripherals[id], readyFTMSControlPoint(id) != nil else {
            trainerControlStatus = "FTMS-Steuerung dieses Geräts ist noch nicht bereit"
            return
        }
        guard !trainerCommandInFlight else {
            trainerControlStatus = "Der laufende Trainerbefehl muss zuerst bestätigt werden"
            return
        }
        switch FTMSStatusSafetyPolicy.selection(isCurrent: trainerDeviceID == id, running: trainerIsRunning) {
        case .unchanged:
            if explicit {
                _ = forgetPolicy.explicitlySelectTrainer(id)
                SensorForgetStore.save(forgetPolicy)
            }
            return
        case .blocked:
            trainerControlStatus = "Den bisherigen Trainer zuerst mit Not-Stopp anhalten"
            return
        case .select: break
        }
        if explicit {
            guard forgetPolicy.explicitlySelectTrainer(id) else { return }
            SensorForgetStore.save(forgetPolicy)
        }
        trainerAuthorizationGeneration = UUID()
        trainerCommandTimeout?.cancel()
        trainerPendingCommand = nil
        trainerDeviceID = id
        preferredTrainerID = id
        if bikeBindings == nil { UserDefaults.standard.set(id.uuidString, forKey: "sensorPreferredTrainerID") }
        else { persistBikeConfiguration() }
        trainerName = displayName(for: peripheral)
        trainerHasControl = false
        trainerIsRunning = false
        trainerTargetResistance = nil
        trainerTargetPower = nil
        trainerTargetGrade = nil
        publishTrainerMetadata(for: id)
        trainerControlStatus = trainerStopGate.state == .manualRequired
            ? "Stopp unbestätigt – vorherigen Trainer manuell anhalten; ggf. Verbindung neu herstellen"
            : (trainerName ?? "Trainer") + " gewählt – Steuerung anfordern"
    }

    func requestTrainerControl() { sendTrainerCommand(.requestControl) }
    func startTrainer() {
        guard requireTrainerProAccess() else { return }
        guard trainerCanStart else { return }
        if trainerStopGate.state == .confirmed {
            guard trainerStopGate.beginNewSession(explicit: true, connected: trainerTransportReady, noPending: !trainerCommandInFlight) else { return }
        }
        sendTrainerCommand(.startOrResume)
    }
    func pauseTrainer() {
        if workoutTrainerOwnership.session != nil { emergencyStopTrainer() }
        else { sendTrainerCommand(.pause) }
    }

    var trainerPowerControlRange: FTMSValueRange? {
        guard let id = trainerDeviceID else { return nil }
        return TrainerTargetLimitPolicy.powerRange(ftmsPowerRanges[id],
            isD100: RoadTrainerModelEvidence.isD100(records[id]?.model))
    }

    var trainerGradeControlRange: FTMSValueRange? {
        guard let id = trainerDeviceID else { return nil }
        let isD100 = RoadTrainerModelEvidence.isD100(records[id]?.model)
        if trainerCapabilities.indoorBikeSimulation {
            return TrainerTargetLimitPolicy.simulationRange(isD100: isD100)
        }
        guard trainerCapabilities.inclination else { return nil }
        return TrainerTargetLimitPolicy.inclinationRange(ftmsInclinationRanges[id], isD100: isD100)
    }

    @discardableResult
    func requestWorkoutPower(session: UUID, authorization: WorkoutTrainerAuthorization, step: Int, requested: Int) -> Bool {
        guard requireTrainerProAccess() else { return false }
        guard authorization == currentWorkoutTrainerAuthorization,
              authorization.permits(trainer: trainerDeviceID, generation: trainerAuthorizationGeneration, ready: trainerTransportReady),
              let id = trainerDeviceID, trainerHasControl,
              trainerIsRunning, trainerCapabilities.power, !trainerCommandInFlight,
              trainerStopGate.permitsOrdinaryCommands,
              let range = trainerPowerControlRange else { return false }
        let bounded = min(max(Double(requested), range.minimum), range.maximum)
        guard let quantized = try? range.quantized(bounded),
              quantized.isFinite, quantized >= Double(Int16.min), quantized <= Double(Int16.max) else { return false }
        let watts = Int(quantized.rounded())
        let target = WorkoutTrainerOwnership.Target(step: step, watts: watts)
        guard workoutTrainerOwnership.permitsTarget(session: session, trainer: id, target: target) else { return false }
        // CoreBluetooth callbacks are serialized on the main queue.
        sendTrainerCommand(.setPower(watts), workoutSession: session)
        guard let token = trainerPendingToken, trainerPendingCommand == .setPower(watts) else { return false }
        return workoutTrainerOwnership.accepted(session: session, trainer: id, target: target, token: token)
    }

    func stopWorkoutTrainer(session: UUID) {
        guard let id = workoutTrainerOwnership.requestTerminalStop(session: session) else { return }
        guard trainerDeviceID == id else {
            workoutTrainerOwnership.transportLost(trainer: id)
            recordTrainerRecovery(id)
            trainerStopGate.requireManualStop()
            applyTrainerStopAction(.adviseManualStop)
            return
        }
        emergencyStopTrainer()
    }

    func emergencyStopTrainer() {
        guard trainerDeviceID != nil else { return }
        if var road = roadTrainer, road.phase != .stopping {
            road.phase = .stopping
            roadTrainer = road
            roadTrainerActive = false
            roadTrainerConfirmedGear = nil
            roadTrainerStatus = "Trainerkopplung angehalten · Stopp wird bestätigt"
            roadTrainerWatchdog?.cancel()
            roadTrainerWatchdog = nil
        }
        if let owner = workoutTrainerOwnership.session {
            _ = workoutTrainerOwnership.requestTerminalStop(session: owner)
        }
        let action = trainerStopGate.requestStop(connected: trainerTransportReady, hasControl: trainerHasControl,
            pending: trainerCommandInFlight, pendingIsStop: trainerPendingCommand == .stop,
            pendingMayGrantControl: trainerPendingCommand == .requestControl)
        if trainerStopGate.state == .waitingForPrevious {
            trainerControlStatus = "Stopp vorgemerkt – laufender Befehl muss zuerst bestätigt werden; bei Gefahr manuell anhalten"
        }
        applyTrainerStopAction(action)
    }

    func acknowledgeManualTrainerStop() {
        guard trainerCanAcknowledgeManualStop, let id = trainerDeviceID,
              clearPersistedTrainerRecovery(matching: id),
              trainerStopGate.acknowledgeManualStop(explicit: true, transportReady: true),
              trainerRecovery.acknowledge(id, transportReady: true) else { return }
        _ = workoutTrainerOwnership.release(trainer: id, stopConfirmed: true)
        if roadTrainer?.trainer == id { clearRoadTrainerSession(status: "Manueller Stopp bestätigt · erneut ausdrücklich koppeln") }
        trainerIsRunning = false
        trainerHasControl = false
        trainerControlStatus = "Manueller Stopp bestätigt – Steuerung erneut anfordern"
        finishForgettingTrainerIfPossible()
    }

    // Explicit recovery does not modify bindings, exclusions or preferences.
    func reconnectTrainerAfterManualStop() {
        guard trainerCanReconnectAfterFault, let id = trainerRecovery.owner,
              let peripheral = peripherals[id] else { return }
        trainerControlStatus = "Verbindung wird neu aufgebaut – Stopp danach ausdrücklich bestätigen"
        manager.cancelPeripheralConnection(peripheral)
    }

    private func applyTrainerStopAction(_ action: TrainerStopGate.Action) {
        switch action {
        case .none: break
        case .sendStop: sendTrainerCommand(.stop, priorityStop: true)
        case .adviseManualStop:
            if let id = trainerDeviceID { recordTrainerRecovery(id) }
            trainerControlStatus = "Stopp nicht bestätigt – Trainer manuell sicher anhalten"
        }
    }
    func setTrainerResistance(_ value: Double) { sendTrainerCommand(.setResistance(value)) }
    func setTrainerPower(_ watts: Int) { sendTrainerCommand(.setPower(watts)) }

    func setTrainerGrade(_ percent: Double) {
        if trainerCapabilities.indoorBikeSimulation {
            sendTrainerCommand(.setSimulationGrade(percent))
        } else {
            sendTrainerCommand(.setInclination(percent))
        }
    }

    var roadTrainerUsesSimulation: Bool {
        preferredRoadTrainerMode == .simulation
    }

    var roadTrainerUsesResistance: Bool {
        preferredRoadTrainerMode == .resistance
    }

    var roadTrainerModeLabel: String {
        switch preferredRoadTrainerMode {
        case .simulation: return "FTMS-Simulation"
        case .resistance: return "Relative Widerstandssteuerung"
        case .power: return "Dynamische Leistungssteuerung"
        case nil: return "Kein unterstützter Steuerungsmodus"
        }
    }

    private var preferredRoadTrainerMode: RoadTrainerMode? {
        roadTrainer?.mode ?? availableRoadTrainerModes().first ??
            RoadTrainerModePolicy.candidates(capabilities: trainerCapabilities,
                resistanceRange: trainerResistanceRange, powerRange: trainerPowerRange).first
    }

    private func availableRoadTrainerModes() -> [RoadTrainerMode] {
        guard let id = trainerDeviceID else { return [] }
        return RoadTrainerModePolicy.candidates(capabilities: trainerCapabilities,
            resistanceRange: trainerResistanceRange, powerRange: trainerPowerRange).filter { mode in
            switch mode {
            case .simulation, .resistance: return hasFreshRoadTrainerTelemetry(id)
            case .power:
                guard cadenceSource != nil, powerSource != nil,
                      let cadence = roadTrainerCadenceRPM, roadTrainerPowerWatts != nil,
                      let range = trainerPowerRange, let ramp = RoadTrainerPowerRamp(range: range) else { return false }
                // A trainer whose actual grid starts above zero must not be
                // primed with positive ERG power while the rider is coasting.
                return ramp.initialWatts == 0 || cadence >= 20
            }
        }
    }

    var roadTrainerCadenceRPM: Double? {
        // A running ERG session owns its sources. An unrelated sensor becoming
        // the newest cockpit source must not silently replace its feedback.
        let id = roadTrainer?.mode == .power ? roadTrainer?.cadenceSource : cadenceSource
        guard let id else { return nil }
        return roadCadenceRPM(from: id)
    }

    var roadTrainerPowerWatts: Int? {
        let id = roadTrainer?.mode == .power ? roadTrainer?.powerSource : powerSource
        guard let id else { return nil }
        return roadPowerWatts(from: id)
    }

    private func roadCadenceRPM(from id: UUID) -> Double? {
        guard records[id]?.isConnected == true, connectionAllowed(id),
              let value = records[id]?.cadenceRpm, value.isFinite, (0...255).contains(value) else { return nil }
        if freshRoadMetric(.cadence, from: id) { return value }
        let now = ProcessInfo.processInfo.systemUptime
        guard let measuredAt = metricReceiveUptimes[.cadence]?[id],
              now >= measuredAt, now - measuredAt >= RoadTrainerCrankEvidence.stationaryInterval,
              let evidence = roadCrankEvidence[id] else { return nil }
        // The normal revolution tracker emits zero only after four seconds.
        // Fresh identical crank packets can safely establish zero earlier for
        // ERG coasting, without pretending the old positive RPM was refreshed.
        return evidence.values.contains(where: { $0.stationaryCadence(at: now) == 0 }) ? 0 : nil
    }

    private func roadPowerWatts(from id: UUID) -> Int? {
        guard freshRoadMetric(.power, from: id),
              let value = records[id]?.powerWatts, (0...5_000).contains(value) else { return nil }
        return value
    }

    private func hasFreshRoadTrainerTelemetry(_ id: UUID) -> Bool {
        if roadPowerWatts(from: id) != nil { return true }
        guard freshRoadMetric(.speed, from: id),
              let value = records[id]?.speedKmh else { return false }
        // Zero is a valid, freshly received stop/coasting measurement. SIM
        // does not need a crank sensor or a fabricated nonzero cadence.
        return value.isFinite && (0...200).contains(value)
    }

    var roadTrainerAvailabilityIssue: String? { roadTrainerIssue(explicitlyConfirmedD100: false) }

    private func freshRoadMetric(_ metric: SensorMetricKind, from id: UUID) -> Bool {
        guard records[id]?.isConnected == true, connectionAllowed(id),
              let received = metricReceiveUptimes[metric]?[id] else { return false }
        let age = ProcessInfo.processInfo.systemUptime - received
        return age.isFinite && (0...2).contains(age)
    }

    private func roadTrainerIssue(explicitlyConfirmedD100: Bool) -> String? {
        guard foregroundActive else { return "Trainerkopplung nur bei aktiver App" }
        guard trainerDeviceID != nil, trainerTransportReady else { return "Zuerst den Trainer verbinden und auswählen" }
        guard trainerRecovery.owner == nil,
              trainerStopGate.state == .idle || trainerStopGate.state == .confirmed else {
            return "Zuerst den offenen Trainerstopp klären"
        }
        guard workoutTrainerOwnership.session == nil, !trainerCommandInFlight else {
            return "Die laufende Trainersteuerung zuerst beenden"
        }
        guard !trainerIsRunning || trainerHasControl else { return "Laufenden Trainer zuerst manuell anhalten" }
        if !availableRoadTrainerModes().isEmpty { return nil }
        let modes = RoadTrainerModePolicy.candidates(capabilities: trainerCapabilities,
            resistanceRange: trainerResistanceRange, powerRange: trainerPowerRange)
        if modes.contains(.simulation) || modes.contains(.resistance) {
            return "Aktuelle Geschwindigkeit oder Leistung vom Trainer fehlt"
        }
        if modes.contains(.power) {
            guard let cadence = roadTrainerCadenceRPM else {
                return "Aktuelle Kadenz vom Trainer oder Kadenzsensor fehlt"
            }
            if let range = trainerPowerRange, let ramp = RoadTrainerPowerRamp(range: range),
               ramp.initialWatts > 0, cadence < 20 {
                return "Trainer-Mindestleistung \(ramp.initialWatts) W: zum Koppeln mindestens 20 rpm treten"
            }
            return "Aktuelle gemessene Leistung fehlt"
        }
        if trainerCapabilities.resistance || trainerCapabilities.power {
            return "Kein nutzbarer gemeldeter Wertebereich: Widerstand oder Leistungsbereich prüfen"
        }
        return "Der Trainer meldet keinen unterstützten FTMS-Steuerungsmodus"
    }

    /// Explicit action only. Merely opening a ride, reconnecting Bluetooth or
    /// changing a gear must never acquire control or start the brake.
    @discardableResult
    func beginRoadTrainerControl(session: UUID, confirmedD100: Bool = false) -> Bool {
        guard requireTrainerProAccess() else { return false }
        if let issue = roadTrainerIssue(explicitlyConfirmedD100: confirmedD100) {
            roadTrainerStatus = issue
            return false
        }
        guard roadTrainer == nil, let id = trainerDeviceID,
              let mode = availableRoadTrainerModes().first else { return false }
        let range = mode == .power ? trainerPowerRange : nil
        let ramp = range.flatMap { RoadTrainerPowerRamp(range: $0) }
        let resistanceRange = mode == .resistance ? trainerResistanceRange : nil
        let resistanceRamp = resistanceRange.flatMap { RoadTrainerResistanceRamp(range: $0) }
        if mode == .power {
            guard cadenceSource != nil, powerSource != nil, ramp != nil else { return false }
        }
        if mode == .resistance, resistanceRamp == nil { return false }
        if trainerStopGate.state == .confirmed {
            guard trainerStopGate.beginNewSession(explicit: true, connected: true, noPending: true) else { return false }
        }
        guard workoutTrainerOwnership.reserve(session: session, trainer: id) else { return false }
        let initialPhase: RoadTrainerPhase = !trainerHasControl ? .control :
            (mode == .simulation && !trainerIsRunning ? .start : .prime)
        roadTrainer = RoadTrainerSession(session: session, trainer: id, mode: mode,
            cadenceSource: mode == .power ? cadenceSource : nil,
            powerSource: mode == .power ? powerSource : nil,
            powerRange: range, resistanceRange: resistanceRange,
            phase: initialPhase,
            inputAt: ProcessInfo.processInfo.systemUptime, ramp: ramp, resistanceRamp: resistanceRamp)
        roadTrainerSession = session
        roadTrainerActive = false
        roadTrainerConfirmedPower = nil
        roadTrainerConfirmedGrade = nil
        roadTrainerConfirmedResistance = nil
        roadTrainerConfirmedGear = nil
        roadTrainerStatus = roadTrainerModeLabel + " wird gekoppelt"
        startRoadTrainerWatchdog()
        if !trainerHasControl {
            sendRoadTrainerCommand(.requestControl, phase: .control)
        } else if mode == .simulation {
            if trainerIsRunning { sendRoadTrainerCommand(.setSimulationGrade(0), phase: .prime) }
            else { sendRoadTrainerCommand(.startOrResume, phase: .start) }
        } else if mode == .power, let minimum = ramp?.initialWatts {
            sendRoadTrainerCommand(.setPower(minimum), phase: .prime)
        } else if let minimum = resistanceRamp?.initialValue {
            sendRoadTrainerCommand(.setResistance(minimum), phase: .prime)
        }
        return roadTrainer != nil
    }

    /// Latest input replaces the previous request; held keys never build a BLE
    /// command queue. The model uses actual received cadence, never demo RPM.
    func updateRoadTrainerPower(session: UUID, requestedWatts: Double, gear: Int) {
        guard var road = roadTrainer, road.session == session,
              road.mode == .power, road.phase != .stopping else { return }
        guard requestedWatts.isFinite, requestedWatts >= 0, (1...64).contains(gear) else {
            stopRoadTrainerControl(session: session, reason: "Ungültiges Lastmodell – Kopplung angehalten")
            return
        }
        road.requestedWatts = min(600, requestedWatts)
        road.requestedGear = gear
        road.inputAt = ProcessInfo.processInfo.systemUptime
        roadTrainer = road
        pollRoadTrainer()
    }

    func updateRoadTrainerSimulation(session: UUID, requestedGrade: Double, gear: Int) {
        guard var road = roadTrainer, road.session == session,
              road.mode == .simulation, road.phase != .stopping else { return }
        guard requestedGrade.isFinite, (0...6).contains(requestedGrade), (1...64).contains(gear) else {
            stopRoadTrainerControl(session: session, reason: "Ungültige Simulationslast – Kopplung angehalten")
            return
        }
        road.requestedGrade = requestedGrade
        road.requestedGear = gear
        road.inputAt = ProcessInfo.processInfo.systemUptime
        roadTrainer = road
        pollRoadTrainer()
    }

    func updateRoadTrainerResistance(session: UUID, requestedFraction: Double, gear: Int) {
        guard var road = roadTrainer, road.session == session,
              road.mode == .resistance, road.phase != .stopping else { return }
        guard requestedFraction.isFinite, (0...1).contains(requestedFraction), (1...64).contains(gear) else {
            stopRoadTrainerControl(session: session, reason: "Ungültige relative Widerstandsvorgabe")
            return
        }
        road.requestedResistanceFraction = requestedFraction
        road.requestedGear = gear
        road.inputAt = ProcessInfo.processInfo.systemUptime
        roadTrainer = road
        pollRoadTrainer()
    }

    func stopRoadTrainerControl(session: UUID, reason: String = "Trainerkopplung beendet") {
        guard var road = roadTrainer, road.session == session else { return }
        guard road.phase != .stopping else { return }
        road.phase = .stopping
        roadTrainer = road
        roadTrainerActive = false
        roadTrainerConfirmedGear = nil
        roadTrainerStatus = reason + " · Stopp wird bestätigt"
        roadTrainerWatchdog?.cancel()
        roadTrainerWatchdog = nil
        stopWorkoutTrainer(session: session)
    }

    private func startRoadTrainerWatchdog() {
        roadTrainerWatchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.pollRoadTrainer() }
        roadTrainerWatchdog = timer
        timer.resume()
    }

    private func pollRoadTrainer() {
        guard let road = roadTrainer, road.phase != .stopping else { return }
        guard requireTrainerProAccess() else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard foregroundActive, trainerDeviceID == road.trainer, trainerTransportReady,
              workoutTrainerOwnership.session == road.session,
              !workoutTrainerOwnership.terminalRequested,
              now >= road.inputAt, now - road.inputAt <= 1,
              roadTrainerInputsReady(road) else {
            stopRoadTrainerControl(session: road.session, reason: "Aktuelle Fahrt- oder Trainerdaten fehlen – Kopplung angehalten")
            return
        }
        guard road.phase == .running else { return }
        guard road.authorization == currentWorkoutTrainerAuthorization else {
            stopRoadTrainerControl(session: road.session, reason: "Trainerfreigabe geändert – erneut ausdrücklich koppeln")
            return
        }
        guard !trainerCommandInFlight else { return }
        switch road.mode {
        case .simulation:
            guard let percent = road.simulationRamp.next(requestedPercent: road.requestedGrade, at: now) else { return }
            sendRoadTrainerCommand(.setSimulationGrade(percent), phase: .running,
                gear: percent == road.simulationRamp.quantizedTarget(road.requestedGrade) ? road.requestedGear : nil)
        case .power:
            guard let id = road.cadenceSource, let cadence = roadCadenceRPM(from: id), let ramp = road.ramp else { return }
            // Avoid an ERG stall spiral: below 20 actual RPM no positive target.
            if cadence < 20, ramp.initialWatts > 0 {
                stopRoadTrainerControl(session: road.session, reason: "Tretpause bei positiver Trainer-Mindestleistung")
                return
            }
            let requested = cadence < 20 ? 0 : road.requestedWatts
            guard let watts = ramp.next(requestedWatts: requested, at: now) else { return }
            sendRoadTrainerCommand(.setPower(watts), phase: .running,
                gear: watts == ramp.quantizedTarget(requested) ? road.requestedGear : nil)
        case .resistance:
            guard let ramp = road.resistanceRamp,
                  let value = ramp.next(requestedFraction: road.requestedResistanceFraction, at: now) else { return }
            sendRoadTrainerCommand(.setResistance(value), phase: .running,
                gear: value == ramp.quantizedTarget(fraction: road.requestedResistanceFraction) ? road.requestedGear : nil)
        }
    }

    private func roadTrainerInputsReady(_ road: RoadTrainerSession) -> Bool {
        switch road.mode {
        case .simulation:
            return trainerCapabilities.indoorBikeSimulation &&
                ftmsCapabilities[road.trainer]?.indoorBikeSimulation == true &&
                hasFreshRoadTrainerTelemetry(road.trainer)
        case .resistance:
            guard trainerCapabilities.resistance, ftmsCapabilities[road.trainer]?.resistance == true,
                  let range = road.resistanceRange, trainerResistanceRange == range,
                  ftmsResistanceRanges[road.trainer] == range else { return false }
            return hasFreshRoadTrainerTelemetry(road.trainer)
        case .power:
            guard trainerCapabilities.power, ftmsCapabilities[road.trainer]?.power == true,
                  let range = road.powerRange, trainerPowerRange == range,
                  ftmsPowerRanges[road.trainer] == range,
                  let cadenceID = road.cadenceSource, let powerID = road.powerSource,
                  let cadence = roadCadenceRPM(from: cadenceID), let ramp = road.ramp else { return false }
            return roadPowerWatts(from: powerID) != nil && (ramp.initialWatts == 0 || cadence >= 20)
        }
    }

    private func invalidateRoadFeedbackConnection(_ id: UUID) {
        guard let road = roadTrainer, road.mode == .power,
              id == road.cadenceSource || id == road.powerSource else { return }
        // Terminate on the connection event itself. A fast reconnect between
        // watchdog ticks must not silently reuse the old session authorization.
        stopRoadTrainerControl(session: road.session, reason: "Gebundener Fahrtsensor getrennt oder neu verbunden")
    }

    private func sendRoadTrainerCommand(_ command: FTMSControlCommand,
                                        phase: RoadTrainerPhase, gear: Int? = nil) {
        guard var road = roadTrainer, road.phase != .stopping,
              trainerDeviceID == road.trainer, workoutTrainerOwnership.session == road.session,
              !workoutTrainerOwnership.terminalRequested, !trainerCommandInFlight else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard foregroundActive, trainerTransportReady, roadTrainerInputsReady(road),
              now >= road.inputAt, now - road.inputAt <= 1 else {
            stopRoadTrainerControl(session: road.session, reason: "Trainerbereich oder aktuelle Fahrtdaten geändert")
            return
        }
        switch command {
        case .requestControl, .startOrResume: break
        case .setPower where road.mode == .power: break
        case .setResistance where road.mode == .resistance: break
        case .setSimulationGrade where road.mode == .simulation: break
        default:
            stopRoadTrainerControl(session: road.session, reason: "Trainerbefehl passt nicht zum gekoppelten Modus")
            return
        }
        sendTrainerCommand(command, workoutSession: road.session)
        guard let token = trainerPendingToken, trainerPendingCommand == command else {
            stopRoadTrainerControl(session: road.session, reason: "Trainerbefehl konnte nicht gesendet werden")
            return
        }
        road.phase = phase
        road.pendingToken = token
        road.pendingGear = gear
        roadTrainer = road
    }

    private func completeRoadTrainerCommand(_ command: FTMSControlCommand, token: UUID?,
                                            succeeded: Bool, deviceID: UUID, result: FTMSControlResult? = nil) {
        guard var road = roadTrainer, road.trainer == deviceID,
              let token, road.pendingToken == token else { return }
        road.pendingToken = nil
        roadTrainer = road
        guard road.phase != .stopping, !workoutTrainerOwnership.terminalRequested else { return }
        guard succeeded else {
            if let result, tryRoadTrainerModeFallback(command: command, result: result, deviceID: deviceID) { return }
            if command == .requestControl,
               workoutTrainerOwnership.cancelReservation(session: road.session, trainer: deviceID) {
                clearRoadTrainerSession(status: "Trainer hat die Steuerung abgelehnt – Kopplung nicht gestartet")
            } else {
                stopRoadTrainerControl(session: road.session, reason: "Trainer hat den Lastbefehl abgelehnt")
            }
            return
        }
        switch command {
        case .requestControl:
            if road.mode == .simulation {
                if trainerIsRunning { sendRoadTrainerCommand(.setSimulationGrade(0), phase: .prime) }
                else { sendRoadTrainerCommand(.startOrResume, phase: .start) }
            } else if road.mode == .power, let minimum = road.ramp?.initialWatts {
                sendRoadTrainerCommand(.setPower(minimum), phase: .prime)
            } else if let minimum = road.resistanceRamp?.initialValue {
                sendRoadTrainerCommand(.setResistance(minimum), phase: .prime)
            }
        case let .setPower(watts):
            guard road.mode == .power, var ramp = road.ramp,
                  ramp.confirm(watts: watts, at: ProcessInfo.processInfo.systemUptime) else {
                stopRoadTrainerControl(session: road.session, reason: "Ungültige bestätigte Trainerlast")
                return
            }
            road.ramp = ramp
            roadTrainerConfirmedPower = watts
            roadTrainerConfirmedGrade = nil
            roadTrainerConfirmedResistance = nil
            roadTrainerConfirmedGear = road.pendingGear
            roadTrainer = road
            if road.phase == .prime {
                if trainerIsRunning { activateRoadTrainerSession() }
                else { sendRoadTrainerCommand(.startOrResume, phase: .start) }
            } else {
                roadTrainerStatus = "Gekoppelt · \(watts) W bestätigt"
            }
        case let .setSimulationGrade(percent):
            guard road.mode == .simulation,
                  road.simulationRamp.confirm(percent: percent, at: ProcessInfo.processInfo.systemUptime) else {
                stopRoadTrainerControl(session: road.session, reason: "Ungültige bestätigte Simulationslast")
                return
            }
            roadTrainerConfirmedGrade = percent
            roadTrainerConfirmedPower = nil
            roadTrainerConfirmedResistance = nil
            roadTrainerConfirmedGear = road.pendingGear
            roadTrainer = road
            if road.phase == .prime {
                activateRoadTrainerSession()
            } else {
                roadTrainerStatus = String(format: "Gekoppelt · Simulationslast %.2f %% bestätigt", percent)
            }
        case let .setResistance(value):
            guard road.mode == .resistance, var ramp = road.resistanceRamp,
                  ramp.confirm(value: value, at: ProcessInfo.processInfo.systemUptime) else {
                stopRoadTrainerControl(session: road.session, reason: "Ungültige bestätigte Widerstandsstufe")
                return
            }
            road.resistanceRamp = ramp
            roadTrainerConfirmedResistance = value
            roadTrainerConfirmedPower = nil
            roadTrainerConfirmedGrade = nil
            roadTrainerConfirmedGear = road.pendingGear
            roadTrainer = road
            if road.phase == .prime {
                if trainerIsRunning { activateRoadTrainerSession() }
                else { sendRoadTrainerCommand(.startOrResume, phase: .start) }
            } else {
                roadTrainerStatus = String(format: "Gekoppelt · relative Widerstandsstufe %.1f bestätigt", value)
            }
        case .startOrResume:
            // Start invalidates prior-session target evidence; establish a new
            // exact baseline in the now-running control generation. Zero SIM
            // grade retains rolling/aero resistance and is never called load-free.
            switch road.mode {
            case .simulation: sendRoadTrainerCommand(.setSimulationGrade(0), phase: .prime)
            case .power:
                if let minimum = road.ramp?.initialWatts {
                    sendRoadTrainerCommand(.setPower(minimum), phase: .prime)
                }
            case .resistance:
                if let minimum = road.resistanceRamp?.initialValue {
                    sendRoadTrainerCommand(.setResistance(minimum), phase: .prime)
                }
            }
        default: break
        }
    }

    private func tryRoadTrainerModeFallback(command: FTMSControlCommand, result: FTMSControlResult,
                                             deviceID: UUID) -> Bool {
        guard var road = roadTrainer, road.trainer == deviceID, trainerDeviceID == deviceID,
              road.phase != .stopping, !workoutTrainerOwnership.terminalRequested,
              workoutTrainerOwnership.session == road.session,
              trainerStopGate.permitsOrdinaryCommands, trainerRecovery.owner == nil,
              !forgetPolicy.isForgotten(deviceID), foregroundActive, trainerTransportReady,
              trainerHasControl, !trainerCommandInFlight,
              RoadTrainerModePolicy.permitsFallback(result: result, command: command, mode: road.mode) else { return false }
        road.rejectedModes.insert(road.mode)
        guard let next = availableRoadTrainerModes().first(where: { !road.rejectedModes.contains($0) }) else { return false }
        let oldMode = road.mode
        road.mode = next
        road.cadenceSource = next == .power ? cadenceSource : nil
        road.powerSource = next == .power ? powerSource : nil
        road.powerRange = next == .power ? trainerPowerRange : nil
        road.resistanceRange = next == .resistance ? trainerResistanceRange : nil
        road.ramp = road.powerRange.flatMap { RoadTrainerPowerRamp(range: $0) }
        road.resistanceRamp = road.resistanceRange.flatMap { RoadTrainerResistanceRamp(range: $0) }
        road.simulationRamp = RoadTrainerSimulationRamp()
        road.pendingToken = nil
        road.pendingGear = nil
        road.phase = .prime
        // A new mode starts at its lowest valid command. The next live map tick
        // supplies a target for that mode; a rejected target is never reused.
        road.requestedWatts = 0
        road.requestedGrade = 0
        road.requestedResistanceFraction = 0
        roadTrainer = road
        roadTrainerActive = false
        roadTrainerConfirmedPower = nil
        roadTrainerConfirmedGrade = nil
        roadTrainerConfirmedResistance = nil
        roadTrainerConfirmedGear = nil
        publishConfirmedTrainerTargets(.init())
        recordTrainerProtocol("Modus abgelehnt: \(oldMode.rawValue) → \(next.rawValue), gleiches Gerät")
        roadTrainerStatus = "Ausweichmodus: " + roadTrainerModeLabel + " · Bestätigung steht aus"
        switch next {
        case .simulation:
            if trainerIsRunning { sendRoadTrainerCommand(.setSimulationGrade(0), phase: .prime) }
            else { sendRoadTrainerCommand(.startOrResume, phase: .start) }
        case .resistance:
            guard let minimum = road.resistanceRamp?.initialValue else { return false }
            sendRoadTrainerCommand(.setResistance(minimum), phase: .prime)
        case .power:
            guard let minimum = road.ramp?.initialWatts else { return false }
            sendRoadTrainerCommand(.setPower(minimum), phase: .prime)
        }
        return true
    }

    private func activateRoadTrainerSession() {
        guard var road = roadTrainer, road.phase != .stopping,
              !workoutTrainerOwnership.terminalRequested,
              let authorization = currentWorkoutTrainerAuthorization else { return }
        road.authorization = authorization
        road.phase = .running
        roadTrainer = road
        roadTrainerActive = true
        roadTrainerStatus = "Gekoppelt · " + roadTrainerModeLabel + " folgt der Gangwahl"
        pollRoadTrainer()
    }

    private func clearRoadTrainerSession(status: String) {
        roadTrainerWatchdog?.cancel()
        roadTrainerWatchdog = nil
        roadTrainer = nil
        roadTrainerSession = nil
        roadTrainerActive = false
        roadTrainerConfirmedPower = nil
        roadTrainerConfirmedGrade = nil
        roadTrainerConfirmedResistance = nil
        roadTrainerConfirmedGear = nil
        roadTrainerStatus = status
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard central.state == .poweredOn else { return }
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let advertisedServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let overflowServices = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
        let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        let serviceUUIDs = Array(Set(advertisedServices + overflowServices + Array(serviceData.keys)))
        let name = advertisedName ?? peripheral.name
        let trainer = serviceUUIDs.contains(CBUUID(string: "1826"))
        let click = serviceUUIDs.contains { Self.clickServices.contains($0) } || isClickName(name)
        let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true
        guard BikeSensorDiscoveryPolicy.shouldDisplay(
            services: serviceUUIDs.map(\.uuidString), name: name,
            known: rememberedIDs.contains(peripheral.identifier), click: click,
            manualScan: manualScanActive, connectable: connectable) else { return }
        ensureRecord(for: peripheral, name: name, rssi: RSSI.intValue)
        if !serviceUUIDs.isEmpty {
            addServiceNames(serviceUUIDs, to: peripheral.identifier)
        }
        let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let identity = manufacturerData.flatMap(ClickManufacturerIdentity.init(data:))
        let advertisesClick = serviceUUIDs.contains { Self.clickServices.contains($0) }
        if trainer { removeClickClassification(peripheral.identifier) }
        else if advertisesClick || isClickName(peripheral.name ?? advertisedName) {
            markClick(peripheral.identifier, suggestedSide: identity?.side)
        }
        if forgetPolicy.isForgotten(peripheral.identifier),
           pendingForgottenTrainerID == peripheral.identifier {
            publishDevices()
            return
        }
        peripherals[peripheral.identifier] = peripheral
        peripheral.delegate = self
        if reconnectIDs().contains(peripheral.identifier) {
            desiredConnections.insert(peripheral.identifier)
            attemptKnownConnection(peripheral)
        }
        publishDevices()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central.state == .poweredOn, peripherals[peripheral.identifier] === peripheral,
              peripheral.state == .connected else { return }
        if forgetPolicy.isForgotten(peripheral.identifier) || !connectionAllowed(peripheral.identifier) {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        nextAutoAttempt.removeValue(forKey: peripheral.identifier)
        clickReconnectTasks.removeValue(forKey: peripheral.identifier)?.cancel()
        invalidateRoadFeedbackConnection(peripheral.identifier)
        updateConnectionState(for: peripheral)
        revolutionStates.removeValue(forKey: peripheral.identifier)
        roadCrankEvidence.removeValue(forKey: peripheral.identifier)
        if isTrainer(peripheral.identifier) { removeClickClassification(peripheral.identifier) }
        publishDevices()
        status = "\(displayName(for: peripheral)) verbunden"
        prepareConnectedClickDiscovery(peripheral, newConnection: true)
        ftmsStatusCharacteristics.removeValue(forKey: peripheral.identifier)
        beginSensorDiscovery(peripheral)
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        guard central.state == .poweredOn, peripherals[peripheral.identifier] === peripheral else { return }
        if records[peripheral.identifier]?.isClick == true,
           desiredConnections.contains(peripheral.identifier) {
            records[peripheral.identifier]?.connectionState = "Fehler"
            failClick(peripheral.identifier, error?.localizedDescription ?? "Click-Verbindung fehlgeschlagen")
            publishDevices()
            scheduleClickReconnect(peripheral)
            return
        }
        if desiredConnections.contains(peripheral.identifier) { retrySensor(peripheral) }
        records[peripheral.identifier]?.connectionState = "Fehler"
        publishDevices()
        status = error?.localizedDescription ?? "Sensorverbindung fehlgeschlagen"
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard peripherals[peripheral.identifier] === peripheral, peripheral.state != .connected else { return }
        updateConnectionState(for: peripheral)
        let id = peripheral.identifier
        cancelSensorBootstrap(id)
        invalidateRoadFeedbackConnection(id)
        if records[id]?.isClick == true || trainerDeviceID == id {
            invalidateIndoorClickInputs()
        }
        revolutionStates.removeValue(forKey: id)
        roadCrankEvidence.removeValue(forKey: id)
        bluetoothHeartRateReadings.removeValue(forKey: id)
        records[id]?.heartRateBpm = nil
        records[id]?.cadenceRpm = nil
        records[id]?.powerWatts = nil
        records[id]?.pedalBalancePercent = nil
        records[id]?.speedKmh = nil
        records[id]?.temperatureCelsius = nil
        records[id]?.totalEnergyKcal = nil
        for metric in SensorMetricKind.allCases {
            metricUpdateTimes[metric]?.removeValue(forKey: id)
            metricReceiveUptimes[metric]?.removeValue(forKey: id)
        }
        clearLiveValues(from: id)
        refreshHeartRate()
        clearTrainerSelection(deviceID: peripheral.identifier)
        trainerQuarantinedIDs.remove(peripheral.identifier)
        records[peripheral.identifier]?.canControlFTMS = false
        ftmsControlPoints.removeValue(forKey: peripheral.identifier)
        ftmsStatusCharacteristics.removeValue(forKey: peripheral.identifier)
        ftmsIndicationGates.removeValue(forKey: peripheral.identifier)
        ftmsCapabilities.removeValue(forKey: peripheral.identifier)
        ftmsResistanceRanges.removeValue(forKey: peripheral.identifier)
        ftmsInclinationRanges.removeValue(forKey: peripheral.identifier)
        ftmsPowerRanges.removeValue(forKey: peripheral.identifier)
        cancelClickDeadline(peripheral.identifier)
        clickWriteCharacteristics.removeValue(forKey: peripheral.identifier)
        clickSubscribedUUIDs.removeValue(forKey: peripheral.identifier)
        clickWriteQueues.removeValue(forKey: peripheral.identifier)
        suspendClickButtonsForNotificationLoss(id)
        clickTrackers[peripheral.identifier]?.reset()
        if records[peripheral.identifier]?.isClick == true {
            var session = clickSessions[peripheral.identifier] ?? ClickSessionMachine()
            _ = session.advance(to: .disconnected)
            clickSessions[peripheral.identifier] = session
            updateClickSnapshot(peripheral.identifier)
        }
        if forgetPolicy.isForgotten(id) {
            finishForgettingDevice(id)
            return
        }
        publishDevices()
        if desiredConnections.contains(peripheral.identifier), central.state == .poweredOn {
            if records[peripheral.identifier]?.isClick == true {
                scheduleClickReconnect(peripheral)
            } else {
                records[peripheral.identifier]?.connectionState = "Verbindet"
                publishDevices()
                retrySensor(peripheral)
            }
        } else if let error {
            status = "Sensor getrennt: \(error.localizedDescription)"
        } else {
            status = "Sensor getrennt"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard isCurrentConnectedPeripheral(peripheral),
              !forgetPolicy.isForgotten(peripheral.identifier) else { return }
        if let error {
            status = "Dienste nicht lesbar: \(error.localizedDescription)"
            scheduleSensorBootstrapRetry(peripheral, operation: .services)
            return
        }
        sensorBootstrapSucceeded(.services, deviceID: peripheral.identifier)
        let services = peripheral.services ?? []
        addServiceNames(services.map(\.uuid), to: peripheral.identifier)
        let discoveredClickService = services.contains { Self.clickServices.contains($0.uuid) }
        let hasSensorService = BikeSensorDiscoveryPolicy.hasMeasurementService(services.map { $0.uuid.uuidString })
        // Validate GATT services before persisting a newly chosen device.
        if !hasSensorService && !discoveredClickService && !rememberedIDs.contains(peripheral.identifier) {
            desiredConnections.remove(peripheral.identifier)
            status = "\(displayName(for: peripheral)): kein unterstützter Fahrradsensor"
            manager.cancelPeripheralConnection(peripheral)
            publishDevices()
            return
        }
        if hasSensorService || discoveredClickService {
            remember(peripheral.identifier)
            rememberBikeBinding(peripheral.identifier)
        }
        if services.contains(where: { $0.uuid == CBUUID(string: "1826") }) || isTrainer(peripheral.identifier) {
            removeClickClassification(peripheral.identifier)
        } else if discoveredClickService {
            markClick(peripheral.identifier, suggestedSide: clickSuggestedSides[peripheral.identifier])
            prepareConnectedClickDiscovery(peripheral)
        }
        if records[peripheral.identifier]?.isClick == true,
           !discoveredClickService {
            failClick(peripheral.identifier, "Click-Dienst wurde nicht angeboten")
            manager.cancelPeripheralConnection(peripheral)
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let id = peripheral.identifier
        guard isCurrentConnectedPeripheral(peripheral), !forgetPolicy.isForgotten(id),
              peripheral.services?.contains(where: { $0 === service }) == true else { return }
        let discoveryOperation = SensorBootstrapOperation.characteristics(ObjectIdentifier(service))
        if let error {
            status = "Sensordaten nicht lesbar: \(error.localizedDescription)"
            scheduleSensorBootstrapRetry(peripheral, operation: discoveryOperation, service: service)
            return
        }
        sensorBootstrapSucceeded(discoveryOperation, deviceID: id)
        let isClickService = Self.clickServices.contains(service.uuid)
        if isClickService && isTrainer(id) { return }
        if isClickService {
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .subscribing)
            clickSessions[id] = session
        }
        if service.uuid == CBUUID(string: "1826") {
            guard peripherals[id] === peripheral, peripheral.state == .connected else { return }
            let statusCandidates = (service.characteristics ?? []).filter {
                $0.uuid == CBUUID(string: "2ADA") &&
                    ($0.properties.contains(.notify) || $0.properties.contains(.indicate))
            }
            ftmsStatusCharacteristics[id] = statusCandidates.count == 1 ? statusCandidates.first : nil
            let candidates = (service.characteristics ?? []).filter { $0.uuid == CBUUID(string: "2AD9") }
            let point = candidates.count == 1 ? candidates.first : nil
            let valid = point.flatMap { candidate in
                candidate.properties.contains(.write) && candidate.properties.contains(.indicate) ? candidate : nil
            }
            if ftmsControlPoints[id] !== valid {
                let replaced = ftmsControlPoints[id] != nil
                ftmsControlPoints[id] = valid
                var gate = ftmsIndicationGates[id] ?? FTMSIndicationGate()
                gate.install(valid.map { ObjectIdentifier($0) })
                ftmsIndicationGates[id] = gate
                records[id]?.canControlFTMS = false
                if replaced, trainerDeviceID == id {
                    loseTrainerControl("FTMS-Control-Point wurde ersetzt – Steuerung erneut prüfen")
                }
                publishDevices()
            }
        }
        for characteristic in service.characteristics ?? [] {
            let uuid = characteristic.uuid.uuidString.uppercased()
            if uuid == "2AD9", ftmsControlPoints[id] !== characteristic { continue }
            if records[id]?.isClick == true, uuid == ClickGATT.write.uppercased(),
               characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse) {
                clickWriteCharacteristics[id] = characteristic
            }
            if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
            // Status/Control Point are event/procedure channels, not initial
            // snapshots. A vendor-exposed read can replay an old stop or ACK.
            if uuid != "2ADA", uuid != "2AD9", characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
        if isClickService { maybeInitializeClick(peripheral) }
        // Preferred trainer selection waits for the current indication subscription callback.
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard isCurrentConnectedPeripheral(peripheral) else { return }
        let uuid = characteristic.uuid.uuidString.uppercased()
        let id = peripheral.identifier
        if Self.clickNotificationUUIDs.contains(uuid), records[id]?.isClick == true {
            // Ignore obsolete characteristic objects from an earlier discovery.
            guard let service = characteristic.service,
                  Self.clickServices.contains(service.uuid),
                  peripheral.services?.contains(where: { $0 === service }) == true,
                  service.characteristics?.contains(where: { $0 === characteristic }) == true else { return }
            if let error {
                clickSubscribedUUIDs[id]?.remove(uuid)
                suspendClickButtonsForNotificationLoss(id)
                failClick(id, "Click-Benachrichtigung fehlt: \(error.localizedDescription)")
                manager.cancelPeripheralConnection(peripheral)
                return
            }
            if characteristic.isNotifying {
                clickSubscribedUUIDs[id, default: []].insert(uuid)
            } else {
                clickSubscribedUUIDs[id]?.remove(uuid)
                let phase = clickSessions[id]?.phase ?? .discovered
                if ClickSubscriptionPolicy.lostRequiredSubscription(isNotifying: false, phase: phase) {
                    cancelClickDeadline(id)
                    suspendClickButtonsForNotificationLoss(id)
                    failClick(id, "Click-Tastenübertragung unterbrochen – Verbindung wird erneuert")
                    // The existing disconnect handler resets button trackers and
                    // reconnects only an explicitly desired controller.
                    manager.cancelPeripheralConnection(peripheral)
                    return
                }
            }
            maybeInitializeClick(peripheral)
            return
        }
        guard uuid == "2AD9", isCurrentFTMSCallback(peripheral, characteristic),
              var gate = ftmsIndicationGates[id] else { return }
        let subscribed = error == nil && characteristic.isNotifying &&
            characteristic.properties.contains(.write) && characteristic.properties.contains(.indicate)
        guard gate.receive(ObjectIdentifier(characteristic), subscribed: subscribed) else { return }
        ftmsIndicationGates[id] = gate
        records[id]?.canControlFTMS = subscribed
        let operation = SensorBootstrapOperation.subscribe(ObjectIdentifier(characteristic))
        if subscribed { sensorBootstrapSucceeded(operation, deviceID: id) }
        else if characteristic.properties.contains(.write), characteristic.properties.contains(.indicate) {
            scheduleSensorBootstrapRetry(peripheral, operation: operation, characteristic: characteristic)
        }
        if !subscribed, trainerDeviceID == id {
            loseTrainerControl(error.map { "FTMS-Bestätigungen nicht verfügbar: \($0.localizedDescription)" }
                ?? "FTMS-Bestätigungen wurden deaktiviert")
        }
        publishDevices()
        reconcileTrainerSelection()
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard isCurrentConnectedPeripheral(peripheral) else { return }
        let callbackUUID = characteristic.uuid.uuidString.uppercased()
        if Self.clickNotificationUUIDs.contains(callbackUUID) {
            guard isCurrentClickCallback(peripheral, characteristic), characteristic.isNotifying,
                  clickSubscribedUUIDs[peripheral.identifier]?.contains(callbackUUID) == true else { return }
        }
        if handleSensorMetadataRead(peripheral, characteristic: characteristic, error: error) { return }
        guard error == nil, let data = characteristic.value else { return }
        let id = peripheral.identifier
        if forgetPolicy.isForgotten(id),
           characteristic.uuid != CBUUID(string: "2AD9"),
           characteristic.uuid != CBUUID(string: "2ADA") { return }
        let receivedAt = Date()
        do {
            switch characteristic.uuid.uuidString.uppercased() {
            case "2A37":
                let measurement = try BikeSensorParser.heartRate(data)
                acceptBluetoothHeartRate(measurement.beatsPerMinute,
                    contactDetected: measurement.contactDetected, deviceID: id, receivedAt: receivedAt)
            case "2A5B":
                updateRevolutions(
                    try BikeSensorParser.cyclingSpeedAndCadence(data),
                    profile: .csc, deviceID: id,
                    receivedAt: receivedAt
                )
            case "2A63":
                let measurement = try BikeSensorParser.cyclingPower(data)
                records[id]?.powerWatts = measurement.watts
                markUpdated(.power, deviceID: id, at: receivedAt)
                recalculate(.power)
                records[id]?.pedalBalancePercent = measurement.pedalPowerBalancePercent
                if measurement.pedalPowerBalancePercent != nil {
                    markUpdated(.pedalBalance, deviceID: id, at: receivedAt)
                }
                recalculate(.pedalBalance)
                updateRevolutions(
                    RevolutionMeasurement(
                        wheelRevolutions: measurement.wheelRevolutions,
                        wheelEventTime: measurement.wheelEventTime,
                        crankRevolutions: measurement.crankRevolutions,
                        crankEventTime: measurement.crankEventTime
                    ),
                    profile: .cyclingPower, deviceID: id,
                    receivedAt: receivedAt
                )
            case "2AD2":
                let measurement = try BikeSensorParser.indoorBikeData(data)
                if let value = measurement.speedKmh { records[id]?.speedKmh = value; markUpdated(.speed, deviceID: id, at: receivedAt); recalculate(.speed) }
                if let value = measurement.cadenceRpm { records[id]?.cadenceRpm = value; markUpdated(.cadence, deviceID: id, at: receivedAt); recalculate(.cadence) }
                if let value = measurement.powerWatts { records[id]?.powerWatts = value; markUpdated(.power, deviceID: id, at: receivedAt); recalculate(.power) }
                if let value = measurement.heartRateBpm {
                    acceptBluetoothHeartRate(value, contactDetected: nil, deviceID: id, receivedAt: receivedAt)
                }
                if let value = measurement.totalEnergyKcal {
                    records[id]?.totalEnergyKcal = value
                    markUpdated(.totalEnergy, deviceID: id, at: receivedAt)
                    recalculate(.totalEnergy)
                }
                if let value = measurement.resistanceLevel {
                    resistanceLevel = value
                    resistanceSource = id
                }
            case "2A19":
                let level = try BikeSensorParser.batteryLevel(data)
                records[id]?.batteryPercent = level
                markUpdated(.battery, deviceID: id, at: receivedAt)
                recalculate(.battery)
            case "2A6E":
                let value = try BikeSensorParser.temperatureCelsius(data)
                records[id]?.temperatureCelsius = value
                markUpdated(.temperature, deviceID: id, at: receivedAt)
                recalculate(.temperature)
            case "2A29": records[id]?.manufacturer = decodedString(data)
            case "2A24": records[id]?.model = decodedString(data)
            case "2A26": records[id]?.firmware = decodedString(data)
            case "2A27": records[id]?.hardware = decodedString(data)
            case "2AD9":
                guard isCurrentFTMSCallback(peripheral, characteristic),
                      readyFTMSControlPoint(id) === characteristic else { return }
                handleTrainerResponse(try FTMSControlCodec.response(data), deviceID: id)
            case "2ADA":
                receiveTrainerStatus(data, peripheral: peripheral, characteristic: characteristic)
            case ClickGATT.notify.uppercased(), ClickGATT.indicate.uppercased():
                try handleClickPacket(data, peripheral: peripheral)
            default: break
            }
            publishDevices()
        } catch let error as ClickPacketError {
            if records[id]?.isClick == true, !isTrainer(id),
               Self.clickNotificationUUIDs.contains(characteristic.uuid.uuidString.uppercased()) {
                // A missing release may be inside the rejected packet. Cancel held
                // input without resetting edge history or fabricating another press.
                invalidateIndoorClickInputs()
                let message = "Click-Paket von \(displayName(for: peripheral)) war ungültig"
                clickPacketRecovery.reject(deviceID: id, message: message)
                records[id]?.clickIssue = ClickPacketRecoveryPolicy.deviceIssue
                clickReceptionDiagnostics[id, default: ClickReceptionDiagnostics()].observeMalformed(data, error: error)
                updateClickSnapshot(id)
                status = message
                publishDevices()
            }
        } catch SensorParseError.truncated {
            status = "Unvollständiges Sensorpaket von \(displayName(for: peripheral))"
        } catch {
            status = "Sensordaten konnten nicht gelesen werden"
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard isCurrentConnectedPeripheral(peripheral) else { return }
        let uuid = characteristic.uuid.uuidString.uppercased()
        if uuid == ClickGATT.write.uppercased(), records[peripheral.identifier]?.isClick == true {
            guard isCurrentClickCallback(peripheral, characteristic),
                  clickWriteCharacteristics[peripheral.identifier] === characteristic else { return }
            if let error {
                failClick(peripheral.identifier, "Click-Schreibfehler: \(error.localizedDescription)")
                manager.cancelPeripheralConnection(peripheral)
            }
            return
        }
        guard uuid == "2AD9",
              trainerDeviceID == peripheral.identifier,
              isCurrentFTMSCallback(peripheral, characteristic),
              readyFTMSControlPoint(peripheral.identifier) === characteristic,
              trainerPendingCommand != nil else { return }
        if let error {
            failTrainerCommand("Trainerbefehl konnte nicht gesendet werden: \(error.localizedDescription)")
        } else {
            trainerWriteConfirmed = true
            recordTrainerProtocol("Schreibbestätigung · \(trainerPendingCommand?.title ?? "Befehl")")
            if let response = trainerDeferredResponse {
                trainerDeferredResponse = nil
                handleTrainerResponse(response, deviceID: peripheral.identifier)
            }
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard isCurrentConnectedPeripheral(peripheral) else { return }
        flushClickWriteQueue(peripheral)
    }

    private func markClick(_ id: UUID, suggestedSide: ClickControllerSide?) {
        guard !isTrainer(id) else { return }
        records[id]?.isClick = true
        if let suggestedSide { clickSuggestedSides[id] = suggestedSide }
        if clickSessions[id] == nil { clickSessions[id] = ClickSessionMachine() }
        if clickTrackers[id] == nil {
            var tracker = ClickButtonTracker()
            tracker.debounce = ClickGearConfiguration.standard.debounce
            tracker.longPress = ClickGearConfiguration.standard.longPress
            clickTrackers[id] = tracker
        }
        if let assigned = clickRegistry.side(for: id) {
            records[id]?.clickSide = assigned.label
        } else if let suggestedSide, !forgetPolicy.isForgotten(id),
                  bikeBindings == nil || desiredConnections.contains(id) {
            if clickRegistry.id(for: suggestedSide) == nil {
                try? clickRegistry.assign(id, to: suggestedSide)
                records[id]?.clickSide = suggestedSide.label
                persistClickRegistry()
            } else {
                records[id]?.clickIssue = "\(suggestedSide.label) ist bereits einem Click zugeordnet"
            }
        }
        updateClickSnapshot(id)
    }

    /// A restored/retrieved connected peripheral has no new didConnect event.
    /// Bring its protocol lifecycle to discovery before subscribing, otherwise
    /// discovered -> subscribing is rejected and RideOn is never sent.
    private func prepareConnectedClickDiscovery(_ peripheral: CBPeripheral, newConnection: Bool = false) {
        let id = peripheral.identifier
        guard peripherals[id] === peripheral, peripheral.state == .connected,
              connectionAllowed(id), records[id]?.isClick == true, !isTrainer(id) else { return }
        var session = clickSessions[id] ?? ClickSessionMachine()
        if newConnection { _ = session.advance(to: .disconnected) }
        // A late GATT callback after a failed handshake must not undo the
        // pending disconnect. Only a genuine new connection/user retry can.
        if session.phase == .attention, !newConnection { return }
        let wasDiscovering = session.phase == .discovering
        guard session.beginConnectedDiscovery() else { return }
        clickSessions[id] = session
        if !wasDiscovering {
            cancelClickDeadline(id)
            clickWriteCharacteristics.removeValue(forKey: id)
            clickSubscribedUUIDs.removeValue(forKey: id)
            clickWriteQueues.removeValue(forKey: id)
            suspendClickButtonsForNotificationLoss(id)
            clickTrackers[id]?.reset()
            clickInputSessions.removeValue(forKey: id)
            clickReceptionDiagnostics[id] = ClickReceptionDiagnostics()
            records[id]?.clickLastButton = nil
            indoorClickInvalidations.send(())
            scheduleClickDeadline(peripheral, seconds: 20, message: "Click-GATT nicht vollständig gefunden")
        }
        updateClickSnapshot(id)
    }

    private func maybeInitializeClick(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard records[id]?.isClick == true,
              let write = clickWriteCharacteristics[id],
              Self.clickNotificationUUIDs.isSubset(of: clickSubscribedUUIDs[id] ?? []) else { return }
        var session = clickSessions[id] ?? ClickSessionMachine()
        guard session.phase == .subscribing else { return }
        guard session.advance(to: .initializing) else { return }
        clickSessions[id] = session
        updateClickSnapshot(id)
        guard sendClickPayload(ClickGATT.initialize, to: peripheral, characteristic: write) else {
            failClick(id, "Click-Initialisierung konnte nicht gesendet werden")
            manager.cancelPeripheralConnection(peripheral)
            return
        }
        _ = session.advance(to: .awaitingInput)
        clickSessions[id] = session
        updateClickSnapshot(id)
        scheduleClickDeadline(peripheral, seconds: 10, message: "Click antwortet nicht auf RideOn")
    }

    @discardableResult
    private func sendClickPayload(
        _ payload: Data,
        to peripheral: CBPeripheral,
        characteristic: CBCharacteristic
    ) -> Bool {
        guard payload == ClickGATT.initialize || payload == ClickGATT.readDeviceInfo else { return false }
        if characteristic.properties.contains(.write) {
            guard payload.count <= peripheral.maximumWriteValueLength(for: .withResponse) else { return false }
            peripheral.writeValue(payload, for: characteristic, type: .withResponse)
            return true
        }
        guard characteristic.properties.contains(.writeWithoutResponse),
              payload.count <= peripheral.maximumWriteValueLength(for: .withoutResponse) else { return false }
        if peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(payload, for: characteristic, type: .withoutResponse)
        } else {
            var queue = clickWriteQueues[peripheral.identifier] ?? []
            guard queue.count < 4 else { return false }
            queue.append(payload)
            clickWriteQueues[peripheral.identifier] = queue
        }
        return true
    }

    private func flushClickWriteQueue(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard let characteristic = clickWriteCharacteristics[id],
              characteristic.properties.contains(.writeWithoutResponse) else { return }
        var queue = clickWriteQueues[id] ?? []
        while peripheral.canSendWriteWithoutResponse, let payload = queue.first {
            queue.removeFirst()
            peripheral.writeValue(payload, for: characteristic, type: .withoutResponse)
        }
        clickWriteQueues[id] = queue
    }

    private func handleClickPacket(_ data: Data, peripheral: CBPeripheral) throws {
        let id = peripheral.identifier
        guard let packet = try ClickPacketIngress.decode(data,
            isClick: records[id]?.isClick == true, isTrainer: isTrainer(id)) else { return }
        // Button evidence is recorded only after the handshake gate and side
        // filter below. Other packets can explain silence but never prove keys.
        if case .buttons = packet { }
        else { clickReceptionDiagnostics[id, default: ClickReceptionDiagnostics()].observe(packet) }
        switch packet {
        case .handshake:
            var session = clickSessions[id] ?? ClickSessionMachine()
            if session.phase == .receiving {
                recoverClickPacketIssue(id, packet: packet)
                updateClickSnapshot(id)
                publishDevices()
                return
            }
            guard session.phase == .awaitingInput, session.advance(to: .receiving) else { return }
            cancelClickDeadline(id)
            clickSessions[id] = session
            clickReconnectPolicies[id, default: ClickReconnectPolicy()].succeeded()
            recoverClickPacketIssue(id, packet: packet)
            records[id]?.clickIssue = nil
            if let write = clickWriteCharacteristics[id] {
                _ = sendClickPayload(ClickGATT.readDeviceInfo, to: peripheral, characteristic: write)
            }
        case .encryptionRequired:
            failClick(id, "Click verlangt eine nicht dokumentierte Verschlüsselung")
            manager.cancelPeripheralConnection(peripheral)
        case let .buttons(pressed, _):
            guard clickSessions[id]?.phase == .receiving else {
                clickReceptionDiagnostics[id, default: ClickReceptionDiagnostics()].observe(packet)
                updateClickSnapshot(id)
                publishDevices()
                return
            }
            recoverClickPacketIssue(id, packet: packet)
            let assignedSide = clickRegistry.side(for: id) ?? clickSuggestedSides[id]
            let accepted: Set<ClickButton>
            if let assignedSide {
                accepted = Set(pressed.filter { $0.side == assignedSide })
            } else {
                accepted = pressed
            }
            let dispatchable = clickReconnectInputGates[id, default: ClickReconnectInputGate()].accept(accepted)
            clickReceptionDiagnostics[id, default: ClickReceptionDiagnostics()].observe(packet,
                acceptedButtons: accepted, suppressedAfterReconnect: dispatchable != accepted)
            var tracker = clickTrackers[id] ?? ClickButtonTracker()
            let uptime = ProcessInfo.processInfo.systemUptime
            let events = tracker.update(dispatchable, at: uptime)
            clickTrackers[id] = tracker
            let inputSession = clickInputSessions[id] ?? UUID()
            clickInputSessions[id] = inputSession
            indoorClickInputs.send(IndoorClickInput(controllerID: id, sessionID: inputSession,
                events: events, pressed: dispatchable, uptime: uptime))
            if let event = events.last {
                records[id]?.clickLastButton = "\(clickButtonName(event.button)) \(clickPhaseName(event.phase))"
                clickStatus = "Click \(records[id]?.clickSide ?? "ohne Seite"): \(records[id]?.clickLastButton ?? "Eingabe")"
            }
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .receiving)
            clickSessions[id] = session
        case let .battery(percent):
            records[id]?.batteryPercent = percent
        case .idle:
            break
        case .stopped:
            failClick(id, "Click hat die Übertragung beendet")
        case .lostControl:
            failClick(id, "Click-Steuerung wurde von einem anderen Gerät übernommen")
            manager.cancelPeripheralConnection(peripheral)
        case .unknown:
            break
        }
        updateClickSnapshot(id)
        publishDevices()
    }

    private func recoverClickPacketIssue(_ id: UUID, packet: ClickPacket) {
        let recovery = clickPacketRecovery.recover(deviceID: id, packet: packet,
            deviceIssue: records[id]?.clickIssue, globalStatus: status)
        if recovery.clearDeviceIssue { records[id]?.clickIssue = nil }
        if recovery.clearGlobalStatus { status = "Bluetooth bereit" }
    }

    private func scheduleClickDeadline(_ peripheral: CBPeripheral, seconds: TimeInterval, message: String) {
        let id = peripheral.identifier
        cancelClickDeadline(id)
        let task = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral,
                  self.desiredConnections.contains(id),
                  !self.isTrainer(id), self.records[id]?.isClick == true,
                  self.clickSessions[id]?.phase != .receiving else { return }
            self.failClick(id, message)
            self.manager.cancelPeripheralConnection(peripheral)
        }
        clickDeadlines[id] = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    private func cancelClickDeadline(_ id: UUID) {
        clickDeadlines.removeValue(forKey: id)?.cancel()
    }

    private func scheduleClickReconnect(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        var policy = clickReconnectPolicies[id] ?? ClickReconnectPolicy()
        guard let delay = policy.nextDelay() else {
            clickReconnectPolicies[id] = policy
            clickReconnectPolicies[id] = ClickReconnectPolicy()
            nextAutoAttempt[id] = Date().addingTimeInterval(30)
            failClick(id, "Click schläft – automatische Wiederverbindung bleibt aktiv")
            return
        }
        clickReconnectPolicies[id] = policy
        records[id]?.connectionState = "Wartet \(Int(delay)) s"
        publishDevices()
        let task = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self else { return }
            self.clickReconnectTasks.removeValue(forKey: id)
            guard let peripheral,
                  self.desiredConnections.contains(id),
                  self.connectionAllowed(id),
                  self.manager.state == .poweredOn,
                  self.peripherals[id] === peripheral,
                  peripheral.state == .disconnected else { return }
            var session = self.clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .connecting)
            self.clickSessions[id] = session
            self.records[id]?.connectionState = "Verbindet"
            self.updateClickSnapshot(id)
            self.publishDevices()
            self.manager.connect(peripheral)
        }
        clickReconnectTasks[id] = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    private func invalidateIndoorClickInputs() {
        clickInputSessions.removeAll()
        indoorClickInvalidations.send(())
        // Resetting the tracker would manufacture a new down edge from a
        // still-held button. Keep its edges until the real release arrives.
    }

    private func suspendClickButtonsForNotificationLoss(_ id: UUID) {
        let held = clickTrackers[id]?.pressedButtons ?? []
        clickReconnectInputGates[id, default: ClickReconnectInputGate()].suspend(held)
        clickWriteQueues.removeValue(forKey: id)
    }

    private func failClick(_ id: UUID, _ message: String) {
        invalidateIndoorClickInputs()
        var session = clickSessions[id] ?? ClickSessionMachine()
        session.fail(message)
        clickSessions[id] = session
        records[id]?.clickIssue = message
        updateClickSnapshot(id)
        publishDevices()
    }

    private func updateClickSnapshot(_ id: UUID) {
        guard records[id]?.isClick == true else { return }
        let sideWarningPrefix = "Seitenzuordnung prüfen:"
        let hasSideWarning = records[id]?.clickIssue?.hasPrefix(sideWarningPrefix) == true
        if let configured = clickRegistry.side(for: id), let physical = clickSuggestedSides[id],
           configured != physical {
            if records[id]?.clickIssue == nil || hasSideWarning {
                records[id]?.clickIssue = "\(sideWarningPrefix) Gerät meldet \(physical.label), gespeichert ist \(configured.label)"
            }
        } else if hasSideWarning {
            records[id]?.clickIssue = nil
        }
        if let phase = clickSessions[id]?.phase {
            let label = phase == .receiving
                ? (clickReceptionDiagnostics[id] ?? ClickReceptionDiagnostics()).readyLabel
                : clickPhaseName(phase)
            records[id]?.clickPhase = label
        }
        let diagnostics = clickReceptionDiagnostics[id]?.summary
        records[id]?.clickDiagnostics = diagnostics
        if let assigned = clickRegistry.side(for: id) {
            records[id]?.clickSide = assigned.label
        }
        let readyIDs = records.values.filter {
            $0.isClick && $0.isConnected && clickSessions[$0.id]?.phase == .receiving
        }.map(\.id)
        let confirmed = readyIDs.filter { clickReceptionDiagnostics[$0]?.hasAcceptedButton == true }.count
        if !readyIDs.isEmpty {
            clickStatus = "\(readyIDs.count) Click-Controller bereit · \(confirmed) mit bestätigter Taste"
        } else {
            clickStatus = "Keine Click-Controller bereit"
        }
    }

    private func restoreClickRegistry() {
        guard let data = UserDefaults.standard.data(forKey: Self.clickRegistryDefaultsKey),
              let registry = try? JSONDecoder().decode(ClickControllerRegistry.self, from: data) else { return }
        clickRegistry = registry
    }

    private func persistClickRegistry() {
        if bikeBindings != nil { persistBikeConfiguration(); return }
        guard let data = try? JSONEncoder().encode(clickRegistry) else { return }
        UserDefaults.standard.set(data, forKey: Self.clickRegistryDefaultsKey)
    }

    private func isClickName(_ name: String?) -> Bool {
        name?.localizedCaseInsensitiveContains("zwift click") == true
    }

    private func clickButtonName(_ button: ClickButton) -> String {
        switch button {
        case .left: return "Links"
        case .up: return "Hoch"
        case .right: return "Rechts"
        case .down: return "Runter"
        case .a: return "A"
        case .b: return "B"
        case .y: return "Y"
        case .z: return "Z"
        case .minus: return "Minus"
        case .plus: return "Plus"
        }
    }

    private func clickPhaseName(_ phase: ClickButtonPhase) -> String {
        switch phase {
        case .down: return "gedrückt"
        case .up: return "losgelassen"
        case .longPress: return "lange gedrückt"
        }
    }

    private func clickPhaseName(_ phase: ClickSessionPhase) -> String {
        switch phase {
        case .discovered: return "Gefunden"
        case .connecting: return "Verbindet"
        case .discovering: return "Liest Dienste"
        case .subscribing: return "Abonniert Eingaben"
        case .initializing: return "Initialisiert"
        case .awaitingInput: return "Wartet auf Click"
        case .receiving: return "Bereit – noch keine Tasteneingabe"
        case .attention: return "Prüfen"
        case .disconnected: return "Getrennt"
        }
    }

    private func restorePersistedTrainerRecovery() {
        if let incident = trainerRecoveryJournal.incident {
            trainerRecovery.record(incident.trainerID)
            trainerStopGate.requireManualStop()
            trainerHasControl = false
            trainerIsRunning = false
            trainerControlStatus = "Vorherige Trainersitzung ohne bestätigten Stopp – ursprünglichen Trainer manuell anhalten und verbinden"
        } else if trainerRecoveryJournal.storageUnavailable {
            trainerControlStatus = "Trainer-Sicherungszustand nicht lesbar – neue Steuerung bleibt gesperrt"
        }
    }

    private func recordTrainerRecovery(_ id: UUID) {
        trainerRecovery.record(id)
        do { try trainerRecoveryJournal.arm(trainerID: id, command: "Stopp unbestätigt") }
        catch { recordTrainerProtocol("Trainer-Recovery konnte nicht dauerhaft gespeichert werden") }
    }

    private func persistTrainerBeforeMotion(_ id: UUID, command: String) -> Bool {
        do { try trainerRecoveryJournal.arm(trainerID: id, command: command); return true }
        catch {
            trainerRecovery.record(id)
            trainerStopGate.requireManualStop()
            trainerControlStatus = "Trainer-Sicherungszustand konnte nicht gespeichert werden – kein neuer Start/Lastbefehl"
            return false
        }
    }

    private func clearPersistedTrainerRecovery(matching id: UUID) -> Bool {
        do { try trainerRecoveryJournal.clear(matching: id); return true }
        catch {
            trainerRecovery.record(id)
            trainerStopGate.requireManualStop()
            trainerControlStatus = "Stopp bestätigt, aber Sicherungszustand nicht gespeichert – Bestätigung erneut versuchen"
            return false
        }
    }

    private func requireTrainerProAccess() -> Bool {
        guard trainerProAccessProvider() else {
            revokeProTrainerAccess()
            return false
        }
        return true
    }

    private func revokeProTrainerAccess() {
        // A confirmed terminal session needs no additional Stop when another
        // locked UI action is tapped. Drop our local grant without sending a
        // new procedure or reopening the confirmed stop state.
        if trainerStopGate.state == .confirmed, !trainerCommandInFlight,
           !trainerIsRunning, roadTrainer == nil, workoutTrainerOwnership.session == nil {
            trainerHasControl = false
            return
        }
        // A connected sensor alone is not our running trainer session. Never
        // stop another app's workout merely because its status was observed.
        let ownsControl = trainerHasControl || trainerPendingCommand != nil ||
            roadTrainer != nil || workoutTrainerOwnership.session != nil
        if ownsControl {
            // Existing serialized Stop/ACK/recovery rules remain authoritative.
            // In particular, a late Start ACK may only lead to the queued Stop.
            emergencyStopTrainer()
        } else if trainerStopGate.permitsOrdinaryCommands {
            trainerControlStatus = "Diese Funktion ist nur für Pro. Indoor-Demo bleibt verfügbar."
        }
    }

    private func sendTrainerCommand(_ command: FTMSControlCommand, priorityStop: Bool = false, workoutSession: UUID? = nil) {
        if command != .stop && command != .pause {
            guard requireTrainerProAccess() else { return }
            if trainerRecoveryJournal.storageUnavailable {
                // Protected data may become available after unlocking. An
                // explicit retry may reload it, but a recovered incident still
                // restores only the manual-stop latch, never authorization.
                _ = trainerRecoveryJournal.reload()
                restorePersistedTrainerRecovery()
            }
            guard !trainerRecoveryJournal.storageUnavailable else {
                trainerControlStatus = "Trainer-Sicherungszustand nicht lesbar – neue Steuerung bleibt gesperrt"
                return
            }
            if let incident = trainerRecoveryJournal.incident, incident.trainerID != trainerDeviceID {
                trainerControlStatus = "Stopp des bisherigen Trainers ist noch offen"
                return
            }
        }
        if let id = trainerDeviceID, forgetPolicy.isForgotten(id),
           !(priorityStop && command == .stop) { return }
        if let owner = workoutTrainerOwnership.session, !priorityStop, workoutSession != owner { return }
        guard (priorityStop && command == .stop && trainerStopGate.state == .waitingForStop) ||
            trainerStopGate.permitsOrdinaryCommands ||
            (command == .requestControl && trainerStopGate.state == .confirmed) else { return }
        guard !trainerCommandInFlight else {
            trainerControlStatus = "Der vorige Trainerbefehl wartet noch auf Bestätigung"
            return
        }
        guard let id = trainerDeviceID,
              let peripheral = peripherals[id],
              let controlPoint = readyFTMSControlPoint(id) else {
            if priorityStop { trainerStopGate.requireManualStop(); applyTrainerStopAction(.adviseManualStop); return }
            trainerControlStatus = "Kein steuerbarer FTMS-Trainer verbunden"
            return
        }
        if command != .requestControl, !trainerHasControl {
            if priorityStop { trainerStopGate.requireManualStop(); applyTrainerStopAction(.adviseManualStop); return }
            trainerControlStatus = "Zuerst die Trainersteuerung anfordern"
            return
        }
        do {
            let isD100 = RoadTrainerModelEvidence.isD100(records[id]?.model)
            let command = try TrainerTargetLimitPolicy.normalized(command, isD100: isD100,
                powerRange: ftmsPowerRanges[id], inclinationRange: ftmsInclinationRanges[id])
            let payload = try FTMSControlCodec.encode(
                command,
                capabilities: ftmsCapabilities[id] ?? FTMSTargetCapabilities(),
                resistanceRange: ftmsResistanceRanges[id],
                inclinationRange: ftmsInclinationRanges[id],
                powerRange: ftmsPowerRanges[id]
            )
            // The ACK must confirm the actual quantized wire target.
            let wireCommand = try FTMSControlCodec.wireCommand(command, payload: payload)
            try TrainerTargetLimitPolicy.validateWire(wireCommand, isD100: isD100)
            if wireCommand != .requestControl && wireCommand != .stop && wireCommand != .pause {
                guard persistTrainerBeforeMotion(id, command: wireCommand.title) else { return }
            }
            trainerPendingCommand = wireCommand
            let token = UUID()
            trainerPendingToken = token
            trainerWriteConfirmed = false
            trainerDeferredResponse = nil
            trainerCommandInFlight = true
            trainerControlStatus = "\(command.title) …"
            recordTrainerProtocol(String(format: "Senden 0x%02X · %@", command.opcode, command.title))
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.trainerPendingToken == token else { return }
                self.failTrainerCommand("Keine Bestätigung vom Trainer – Befehl abgebrochen")
            }
            trainerCommandTimeout?.cancel()
            trainerCommandTimeout = timeout
            peripheral.writeValue(payload, for: controlPoint, type: .withResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
        } catch TrainerTargetLimitPolicy.Failure.noPermittedTarget {
            trainerControlStatus = "Der gemeldete Wertebereich enthält kein Ziel innerhalb der D100-Grenzen"
        } catch FTMSControlError.unsupported {
            trainerControlStatus = "Diese Funktion meldet der Trainer nicht als unterstützt"
        } catch FTMSControlError.rangeUnavailable {
            trainerControlStatus = "Der Trainer hat seinen zulässigen Wertebereich noch nicht geliefert"
        } catch FTMSControlError.outOfRange {
            trainerControlStatus = "Der Zielwert liegt außerhalb des sicheren Trainerbereichs"
        } catch {
            trainerControlStatus = "Trainerbefehl konnte nicht vorbereitet werden"
        }
        if priorityStop && trainerPendingCommand == nil {
            trainerStopGate.requireManualStop()
            applyTrainerStopAction(.adviseManualStop)
        }
    }

    private func handleTrainerResponse(_ response: FTMSControlResponse, deviceID: UUID) {
        guard trainerDeviceID == deviceID, let command = trainerPendingCommand else { return }
        guard response.requestOpcode == command.opcode else {
            recordTrainerProtocol(String(format: "Antwort 0x%02X passt nicht zu 0x%02X", response.requestOpcode, command.opcode))
            trainerControlStatus = "Unerwartete FTMS-Antwort – warte auf den laufenden Befehl"
            return
        }
        // Expiry can occur between the write and its indication, before the
        // timer has fired. Mark terminal intent while the procedure is still
        // pending, then drain this acknowledgement through the normal STOP
        // path. Returning here would strand the in-flight command.
        if command != .stop && command != .pause {
            _ = requireTrainerProAccess()
        }
        guard trainerWriteConfirmed else {
            trainerDeferredResponse = response
            recordTrainerProtocol(String(format: "Antwort 0x%02X vor Schreibbestätigung · Ergebnis 0x%02X", response.requestOpcode, response.result.rawValue))
            return
        }
        recordTrainerProtocol(String(format: "Antwort 0x%02X · Ergebnis 0x%02X", response.requestOpcode, response.result.rawValue))
        let terminalRequested = trainerStopGate.state == .waitingForPrevious ||
            trainerStopGate.state == .waitingForStop || trainerStopGate.state == .manualRequired ||
            workoutTrainerOwnership.terminalRequested
        let completedToken = trainerPendingToken
        let ownedTarget = trainerPendingToken.map {
            workoutTrainerOwnership.complete(trainer: deviceID, token: $0, succeeded: response.result == .success)
        } ?? false
        trainerCommandTimeout?.cancel()
        trainerCommandTimeout = nil
        trainerPendingCommand = nil
        trainerPendingToken = nil
        trainerWriteConfirmed = false
        trainerDeferredResponse = nil
        trainerCommandInFlight = false
        defer {
            let action = trainerStopGate.procedureCompleted(wasStop: command == .stop,
                succeeded: response.result == .success, connected: trainerTransportReady, hasControl: trainerHasControl)
            applyTrainerStopAction(action)
            if trainerStopGate.state == .manualRequired { applyTrainerStopAction(.adviseManualStop) }
            if command == .stop, response.result == .success, trainerStopGate.state == .confirmed,
               clearPersistedTrainerRecovery(matching: deviceID) {
                if trainerRecovery.owner == deviceID { _ = trainerRecovery.acknowledge(deviceID, transportReady: true) }
                _ = workoutTrainerOwnership.release(trainer: deviceID, stopConfirmed: true)
                if roadTrainer?.trainer == deviceID {
                    clearRoadTrainerSession(status: "Trainerkopplung beendet · Stopp bestätigt")
                }
            } else if ownedTarget, response.result != .success, let owner = workoutTrainerOwnership.session {
                stopWorkoutTrainer(session: owner)
            }
            completeRoadTrainerCommand(command, token: completedToken,
                succeeded: response.result == .success, deviceID: deviceID, result: response.result)
            finishForgettingTrainerIfPossible()
        }
        guard response.result == .success else {
            if response.result == .controlNotPermitted {
                if command == .requestControl, let road = roadTrainer, road.phase == .control,
                   road.pendingToken == completedToken,
                   workoutTrainerOwnership.cancelReservation(session: road.session, trainer: deviceID) {
                    trainerAuthorizationGeneration = UUID()
                    trainerHasControl = false
                    trainerControlStatus = response.result.message
                    clearRoadTrainerSession(status: "Trainersteuerung abgelehnt – andere Trainings-App schließen")
                } else {
                    loseTrainerControl(response.result.message)
                }
                return
            }
            trainerControlStatus = response.result.message
            return
        }
        if terminalRequested && command != .stop {
            // A successful Request Control may be needed only to finish the queued
            // stop. A late start/target ACK must not reactivate or publish load.
            if command == .requestControl { trainerHasControl = true }
            publishConfirmedTrainerTargets(.init())
            trainerIsRunning = false
            recordTrainerProtocol("Antwort nur zum Beenden übernommen · kein Wiederanlauf")
            return
        }
        // Preserve the mode/session-specific ACK provenance from the concurrent fix.
        publishConfirmedTrainerTargets(.accepting(command))
        switch command {
        case .requestControl:
            trainerHasControl = true
            trainerControlStatus = "Trainersteuerung übernommen"
        case .startOrResume:
            trainerAuthorizationGeneration = UUID()
            trainerIsRunning = true
            trainerControlStatus = "Trainer läuft"
        case .stop:
            trainerAuthorizationGeneration = UUID()
            trainerIsRunning = false
            trainerControlStatus = "Trainer gestoppt"
        case .pause:
            trainerAuthorizationGeneration = UUID()
            trainerIsRunning = false
            trainerControlStatus = "Trainer pausiert"
        case let .setResistance(value):
            trainerControlStatus = String(format: "Widerstand %.1f bestätigt", value)
        case let .setPower(watts):
            trainerControlStatus = "ERG \(watts) W bestätigt"
        case let .setInclination(percent), let .setSimulationGrade(percent):
            trainerControlStatus = String(format: "Steigung %.1f %% bestätigt", percent)
        }
    }

    private func handleTrainerStatus(_ trainerStatus: FTMSMachineStatus, deviceID: UUID) {
        guard trainerDeviceID == deviceID else { return }
        // A notification must not erase the manual-stop warning or authorize a new session.
        guard trainerStopGate.state != .manualRequired else { return }
        if FTMSStatusSafetyPolicy.invalidatesPending(trainerPendingCommand, on: trainerStatus) {
            failTrainerCommand("Trainer meldet \(trainerStatus) bei \(trainerPendingCommand?.title ?? "laufendem Befehl")")
            trainerIsRunning = false
            return
        }
        switch trainerStatus {
        case .reset:
            loseTrainerControl("Trainer wurde zurückgesetzt – Steuerung erneut anfordern")
            trainerIsRunning = false
        case .stopped, .paused:
            let ownTerminalProcedure = trainerPendingCommand == .stop || trainerPendingCommand == .pause
            let needsTerminalDrain = trainerPendingCommand != nil || trainerIsRunning ||
                workoutTrainerOwnership.session != nil || roadTrainer != nil
            trainerAuthorizationGeneration = UUID()
            publishConfirmedTrainerTargets(.init())
            trainerIsRunning = false
            let reason = trainerStatus == .paused ? "Trainer meldet Pause" : "Trainer meldet Stopp"
            if !ownTerminalProcedure, needsTerminalDrain, trainerStopGate.state != .confirmed {
                // Preserve the actual in-flight token. Drain its matching response,
                // then send a serialized stop; do not turn an ordinary status into
                // a transport failure or allow its late ACK to start the ride again.
                if let session = roadTrainerSession { stopRoadTrainerControl(session: session, reason: reason) }
                else { emergencyStopTrainer() }
                recordTrainerProtocol(reason + " · laufende Prozedur wird beendet")
            } else if trainerStopGate.state != .waitingForPrevious && trainerStopGate.state != .waitingForStop {
                trainerControlStatus = reason
            }
        case .safetyStop:
            loseTrainerControl("Sicherheitsstopp am Trainer")
            trainerIsRunning = false
        case .started:
            guard trainerStopGate.permitsOrdinaryCommands, !workoutTrainerOwnership.terminalRequested else {
                recordTrainerProtocol("Startstatus während beendeter Sitzung · keine neue Kopplung")
                return
            }
            if !trainerIsRunning { trainerAuthorizationGeneration = UUID() }
            trainerIsRunning = true
            trainerControlStatus = "Trainer wurde am Gerät gestartet"
        case .controlPermissionLost:
            loseTrainerControl("Trainersteuerung wurde von einem anderen Gerät übernommen")
        case .other:
            break
        }
    }

    private func publishTrainerMetadata(for id: UUID) {
        trainerCapabilities = ftmsCapabilities[id] ?? FTMSTargetCapabilities()
        trainerResistanceRange = ftmsResistanceRanges[id]
        trainerInclinationRange = ftmsInclinationRanges[id]
        trainerPowerRange = ftmsPowerRanges[id]
    }

    private func publishConfirmedTrainerTargets(_ targets: FTMSConfirmedTargets) {
        trainerTargetResistance = targets.resistance
        trainerTargetPower = targets.power
        trainerTargetGrade = targets.grade
    }

    private func failTrainerCommand(_ message: String) {
        recordTrainerProtocol("Abbruch · " + message)
        publishConfirmedTrainerTargets(.init())
        trainerAuthorizationGeneration = UUID()
        if roadTrainer != nil {
            clearRoadTrainerSession(status: "\(message) · Stopp unbestätigt, manuell anhalten")
        }
        if let id = trainerDeviceID {
            workoutTrainerOwnership.transportLost(trainer: id)
            recordTrainerRecovery(id)
            trainerQuarantinedIDs.insert(id)
        }
        trainerStopGate.requireManualStop()
        clearTrainerProcedure()
        trainerHasControl = false
        trainerControlStatus = "\(message) – Stopp unbestätigt. Manuell anhalten, Verbindung neu herstellen."
        finishForgettingTrainerIfPossible()
    }

    private func clearTrainerProcedure() {
        trainerCommandTimeout?.cancel()
        trainerCommandTimeout = nil
        trainerPendingCommand = nil
        trainerPendingToken = nil
        trainerWriteConfirmed = false
        trainerDeferredResponse = nil
        trainerCommandInFlight = false
    }

    private func loseTrainerControl(_ message: String) {
        publishConfirmedTrainerTargets(.init())
        trainerAuthorizationGeneration = UUID()
        if trainerCommandInFlight || trainerIsRunning || workoutTrainerOwnership.session != nil ||
            (trainerRecoveryJournal.incident?.trainerID == trainerDeviceID && trainerDeviceID != nil) ||
            trainerStopGate.state == .waitingForPrevious || trainerStopGate.state == .waitingForStop ||
            trainerStopGate.state == .manualRequired {
            failTrainerCommand(message)
        } else {
            clearTrainerProcedure()
            trainerControlStatus = message
        }
        trainerHasControl = false
    }

    private func clearTrainerSelection(deviceID: UUID) {
        guard trainerDeviceID == deviceID else { return }
        loseTrainerControl("Trainer getrennt – Steuerung und Ziele wurden verworfen")
        trainerDeviceID = nil
        // The physical state is unknown after disconnect; the manual-stop latch and warning remain.
        trainerIsRunning = false
        trainerName = nil
        trainerCapabilities = FTMSTargetCapabilities()
        trainerResistanceRange = nil
        trainerInclinationRange = nil
        trainerPowerRange = nil
        trainerTargetResistance = nil
        trainerTargetPower = nil
        trainerTargetGrade = nil
    }

    private func updateRevolutions(
        _ measurement: RevolutionMeasurement,
        profile: BikeRevolutionProfile,
        deviceID: UUID,
        receivedAt: Date
    ) {
        if let count = measurement.crankRevolutions, let ticks = measurement.crankEventTime {
            var evidence = roadCrankEvidence[deviceID]?[profile] ?? RoadTrainerCrankEvidence()
            evidence.receive(count: count, ticks: ticks, at: ProcessInfo.processInfo.systemUptime)
            roadCrankEvidence[deviceID, default: [:]][profile] = evidence
        }
        var tracker = revolutionStates[deviceID]?[profile] ?? BikeRevolutionTracker()
        let values = tracker.update(measurement, profile: profile,
                                    circumference: wheelCircumferenceMeters, at: receivedAt)
        revolutionStates[deviceID, default: [:]][profile] = tracker
        if let speed = values.speedKmh {
            records[deviceID]?.speedKmh = speed
            markUpdated(.speed, deviceID: deviceID, at: receivedAt)
            recalculate(.speed)
        }
        if let cadence = values.cadenceRpm {
            records[deviceID]?.cadenceRpm = cadence
            markUpdated(.cadence, deviceID: deviceID, at: receivedAt)
            recalculate(.cadence)
        }
    }

    private func ensureRecord(for peripheral: CBPeripheral, name: String?, rssi: Int) {
        let id = peripheral.identifier
        if records[id] == nil {
            records[id] = SensorDeviceSnapshot(
                id: id,
                name: name ?? "Unbekanntes Gerät",
                rssi: rssi,
                connectionState: connectionName(peripheral.state),
                services: [],
                heartRateBpm: nil,
                cadenceRpm: nil,
                powerWatts: nil,
                pedalBalancePercent: nil,
                speedKmh: nil,
                temperatureCelsius: nil,
                batteryPercent: nil,
                totalEnergyKcal: nil,
                manufacturer: nil,
                model: nil,
                canControlFTMS: false,
                isClick: false,
                clickSide: nil,
                clickPhase: nil,
                clickLastButton: nil,
                clickDiagnostics: nil,
                clickIssue: nil,
                firmware: nil,
                hardware: nil
            )
        } else {
            if let name, !name.isEmpty { records[id]?.name = name }
            records[id]?.rssi = rssi
        }
    }

    private func updateConnectionState(for peripheral: CBPeripheral) {
        ensureRecord(for: peripheral, name: peripheral.name, rssi: records[peripheral.identifier]?.rssi ?? 0)
        records[peripheral.identifier]?.connectionState = connectionName(peripheral.state)
        publishDevices()
    }

    private func addServiceNames(_ uuids: [CBUUID], to id: UUID) {
        var names = Set(records[id]?.services ?? [])
        for uuid in uuids {
            if let name = serviceName(uuid) { names.insert(name) }
        }
        records[id]?.services = ClickServicePresentationPolicy.names(Array(names), isTrainer: names.contains("FTMS"))
    }

    private func publishDevices() {
        guard !publishPending else { return }
        publishPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            self.publishPending = false
            self.flushDevices()
        }
    }

    private func flushDevices() {
        let snapshot = records.values.sorted {
            let a = rememberedIDs.firstIndex(of: $0.id) ?? Int.max
            let b = rememberedIDs.firstIndex(of: $1.id) ?? Int.max
            if a != b { return a < b }
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        if snapshot != devices { devices = snapshot }
    }

    private func acceptBluetoothHeartRate(_ bpm: Int, contactDetected: Bool?, deviceID: UUID, receivedAt: Date) {
        guard HeartRateSourceSelectionPolicy.acceptsMeasurement(bpm: bpm, contactDetected: contactDetected) else {
            records[deviceID]?.heartRateBpm = nil
            bluetoothHeartRateReadings.removeValue(forKey: deviceID)
            metricUpdateTimes[.heartRate]?.removeValue(forKey: deviceID)
            metricReceiveUptimes[.heartRate]?.removeValue(forKey: deviceID)
            refreshHeartRate()
            return
        }
        records[deviceID]?.heartRateBpm = bpm
        markUpdated(.heartRate, deviceID: deviceID, at: receivedAt)
        let name = records[deviceID]?.name ?? "Bluetooth-Pulssensor"
        bluetoothHeartRateReadings[deviceID] = VitalReading(metric: .heartRate, value: Double(bpm),
            startDate: receivedAt, endDate: receivedAt, receivedAt: receivedAt,
            sourceID: deviceID.uuidString, sourceName: name, deviceName: name, transport: .bluetooth)
        refreshHeartRate()
    }

    private func freshestBluetoothHeartRate(at date: Date) -> VitalReading? {
        let candidates = bluetoothHeartRateReadings.map { id, reading in
            BluetoothHeartRateCandidate(deviceID: id,
                isConnected: records[id]?.isConnected == true && connectionAllowed(id), reading: reading)
        }
        return HeartRateSourceSelectionPolicy.bluetoothReading(from: candidates,
            preferredDeviceID: sourcePreferences.preferredDeviceID(for: .heartRate), at: date)
    }

    private func resolvedHeartRate(at date: Date) -> VitalReading? {
        VitalReadingPolicy.selectHeartRate(bluetooth: freshestBluetoothHeartRate(at: date),
            health: healthVitals.liveHeartRate(at: date),
            watch: watchPulse.liveHeartRate(at: date),
            mode: heartRateSourceMode, at: date)
    }

    private func refreshHeartRate() {
        let reading = resolvedHeartRate(at: Date())
        heartRateSource = reading?.transport == .bluetooth
            ? reading.flatMap { UUID(uuidString: $0.sourceID) } : nil
        if heartRateSelection != reading { heartRateSelection = reading }
    }

    private func markUpdated(_ metric: SensorMetricKind, deviceID: UUID, at date: Date) {
        metricUpdateTimes[metric, default: [:]][deviceID] = date
        metricReceiveUptimes[metric, default: [:]][deviceID] = ProcessInfo.processInfo.systemUptime
    }

    private func sourceID(for metric: SensorMetricKind) -> UUID? {
        switch metric {
        case .heartRate: return heartRateSource
        case .cadence: return cadenceSource
        case .power: return powerSource
        case .speed: return speedSource
        case .pedalBalance: return balanceSource
        case .temperature: return temperatureSource
        case .battery: return batterySource
        case .totalEnergy: return energySource
        }
    }

    private func hasValue(_ record: SensorDeviceSnapshot, for metric: SensorMetricKind) -> Bool {
        switch metric {
        case .heartRate: return record.heartRateBpm != nil
        case .cadence: return record.cadenceRpm != nil
        case .power: return record.powerWatts != nil
        case .speed: return record.speedKmh != nil
        case .pedalBalance: return record.pedalBalancePercent != nil
        case .temperature: return record.temperatureCelsius != nil
        case .battery: return record.batteryPercent != nil
        case .totalEnergy: return record.totalEnergyKcal != nil
        }
    }

    private func recalculate(_ metric: SensorMetricKind) {
        if metric == .heartRate {
            refreshHeartRate()
            return
        }
        let times = metricUpdateTimes[metric] ?? [:]
        let candidates = records.values.map {
            SensorSourceCandidate(
                deviceID: $0.id,
                isConnected: $0.isConnected && connectionAllowed($0.id),
                hasValue: hasValue($0, for: metric),
                updatedAt: times[$0.id] ?? .distantPast
            )
        }
        let selectedID = SensorSourceSelector.select(
            from: candidates,
            preferredDeviceID: sourcePreferences.preferredDeviceID(for: metric)
        )
        let record = selectedID.flatMap { records[$0] }
        let updatedAt = selectedID.flatMap { times[$0] }

        switch metric {
        case .heartRate:
            break // Pulse selection above enforces freshness before preference.
        case .cadence:
            cadenceRpm = record?.cadenceRpm
            cadenceSource = selectedID
            cadenceUpdatedAt = updatedAt
        case .power:
            powerWatts = record?.powerWatts
            powerSource = selectedID
            powerUpdatedAt = updatedAt
        case .speed:
            speedKmh = record?.speedKmh
            speedSource = selectedID
        case .pedalBalance:
            pedalBalancePercent = record?.pedalBalancePercent
            balanceSource = selectedID
        case .temperature:
            temperatureCelsius = record?.temperatureCelsius
            temperatureSource = selectedID
            temperatureUpdatedAt = updatedAt
        case .battery:
            batteryPercent = record?.batteryPercent
            batterySource = selectedID
        case .totalEnergy:
            totalEnergyKcal = record?.totalEnergyKcal
            energySource = selectedID
        }
    }

    private func clearLiveValues(from id: UUID) {
        for metric in SensorMetricKind.allCases where sourceID(for: metric) == id {
            recalculate(metric)
        }
        if resistanceSource == id { resistanceLevel = nil; resistanceSource = nil }
    }

    private func displayName(for peripheral: CBPeripheral) -> String {
        records[peripheral.identifier]?.name ?? peripheral.name ?? "Sensor"
    }

    private func decodedString(_ data: Data) -> String? {
        String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func connectionName(_ state: CBPeripheralState) -> String {
        switch state {
        case .connected: return "Verbunden"
        case .connecting: return "Verbindet"
        case .disconnecting: return "Trennt"
        case .disconnected: return "Getrennt"
        @unknown default: return "Unbekannt"
        }
    }

    private func serviceName(_ uuid: CBUUID) -> String? {
        switch uuid.uuidString.uppercased() {
        case "180D": return "Puls"
        case "1816": return "Tempo/Kadenz"
        case "1818": return "Leistung"
        case "1826": return "FTMS"
        case "180F": return "Batterie"
        case "180A": return "Geräteinfo"
        case "181A": return "Umgebung"
        case "1819": return "Navigation"
        case ClickGATT.service.uppercased(), ClickGATT.legacyService.uppercased(): return "Click V2"
        default: return nil
        }
    }
}

