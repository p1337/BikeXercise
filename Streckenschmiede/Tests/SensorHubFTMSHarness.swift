import Foundation

// Test-module-only defaults I/O. Production policy/store and assignment removal
// run unchanged, but never read/write the runner's actual UserDefaults domain.
final class UserDefaults {
    static let standard = UserDefaults()
    private var values: [String: Any] = [:]
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    func resetFixture() { values.removeAll() }
}

// Test-only radio objects. They record I/O; no FTMS command/status decision is
// implemented here. The script inserts the actual adapter methods below.
private struct CBUUID: Equatable {
    let uuidString: String
    init(string: String) { uuidString = string.uppercased() }
}
private enum FixtureRadioState { case poweredOn, poweredOff }
private enum FixturePeripheralState { case connected, connecting, disconnected }
private enum FixtureWriteType { case withResponse }
private struct FixtureProperties: OptionSet {
    let rawValue: Int
    static let write = Self(rawValue: 1)
    static let indicate = Self(rawValue: 2)
    static let notify = Self(rawValue: 4)
    static let read = Self(rawValue: 8)
    static let writeWithoutResponse = Self(rawValue: 16)
}
private final class CBCharacteristic {
    let uuid: CBUUID
    var properties: FixtureProperties
    var isNotifying = true
    var value: Data?
    weak var service: CBService?
    init(_ uuid: String, properties: FixtureProperties) {
        self.uuid = CBUUID(string: uuid)
        self.properties = properties
    }
}
private final class CBService {
    let uuid: CBUUID
    var characteristics: [CBCharacteristic]?
    init(_ uuid: String) { self.uuid = CBUUID(string: uuid) }
}
private final class CBPeripheral {
    let identifier: UUID
    var state = FixturePeripheralState.connected
    var services: [CBService]?
    var writes: [Data] = []
    var beforeWrite: ((Data) -> Void)?
    var reads: [String] = []
    var notifyRequests: [String] = []
    var serviceDiscoveries = 0
    var characteristicDiscoveries: [ObjectIdentifier] = []
    func discoverServices(_ services: [CBUUID]?) { serviceDiscoveries += 1 }
    func discoverCharacteristics(_ characteristics: [CBUUID]?, for service: CBService) {
        characteristicDiscoveries.append(ObjectIdentifier(service))
    }
    init(_ id: UUID) { identifier = id }
    func writeValue(_ data: Data, for characteristic: CBCharacteristic, type: FixtureWriteType) {
        precondition(characteristic.uuid.uuidString == "2AD9", "fixture only permits FTMS writes")
        beforeWrite?(data)
        writes.append(data)
    }
    func setNotifyValue(_ value: Bool, for characteristic: CBCharacteristic) {
        precondition(value, "fixture only expects subscription requests")
        notifyRequests.append(characteristic.uuid.uuidString)
    }
    func readValue(for characteristic: CBCharacteristic) { reads.append(characteristic.uuid.uuidString) }
}
private final class CBCentralManager {
    var state = FixtureRadioState.poweredOn
    var allowedDisconnectIDs: Set<UUID> = []
    var cancelledConnections: [UUID] = []
    func cancelPeripheralConnection(_ peripheral: CBPeripheral) {
        precondition(allowedDisconnectIDs.contains(peripheral.identifier),
                     "Unexpected disconnect outside the fixture's selected forgotten device")
        // Cancellation is asynchronous: record the request without fabricating
        // a disconnect callback or changing the observed transport state.
        cancelledConnections.append(peripheral.identifier)
    }
}
private struct FixtureRecord: Equatable {
    var model: String? = "D100"
    var services = ["FTMS"]
    var isClick = false
    var canControlFTMS = true
    var clickSide: String?
    var connectionState = "Verbunden"
    var heartRateBpm: Int?
    var cadenceRpm: Double?
    var powerWatts: Int?
    var pedalBalancePercent: Double?
    var speedKmh: Double?
    var temperatureCelsius: Double?
    var totalEnergyKcal: Int?
}
private final class FixtureInvalidationSubject {
    var sends = 0
    func send(_ value: Void) { sends += 1 }
}

private final class FixtureTrainerRecoveryStorage: TrainerRecoveryPersisting {
    var incident: TrainerRecoveryIncident?
    var failLoad = false
    var failSave = false
    var saves = 0
    func load() throws -> TrainerRecoveryIncident? {
        if failLoad { throw TrainerRecoveryJournalError.storageUnavailable }
        return incident
    }
    func save(_ value: TrainerRecoveryIncident?) throws {
        if failSave { throw TrainerRecoveryJournalError.storageUnavailable }
        saves += 1
        incident = value
    }
}

private final class SensorHubFTMSHarness {
    // The verified entitlement provider is a boundary input, like radio I/O.
    // Gate/stop decisions below are copied verbatim from SensorHub.
    var trainerProAccessProvider: () -> Bool = { true }
    var trainerDeviceID: UUID?
    var trainerHasControl = false
    var trainerIsRunning = false
    var trainerCommandInFlight = false
    var trainerControlStatus = ""
    var status = ""
    var trainerProtocolDiagnostics: [String] = []
    var trainerProtocolSequence = 0
    var trainerCapabilities = FTMSTargetCapabilities()
    var trainerName: String?
    var trainerResistanceRange: FTMSValueRange?
    var trainerInclinationRange: FTMSValueRange?
    var trainerPowerRange: FTMSValueRange?
    var trainerTargetResistance: Double?
    var trainerTargetPower: Int?
    var trainerTargetGrade: Double?
    var trainerStopGate = TrainerStopGate()
    var trainerRecovery = TrainerRecoveryGate()
    let fixtureRecoveryStorage: FixtureTrainerRecoveryStorage
    var trainerRecoveryJournal: TrainerRecoveryJournal
    var trainerQuarantinedIDs: Set<UUID> = []
    var workoutTrainerOwnership = WorkoutTrainerOwnership()
    var trainerAuthorizationGeneration = UUID()
    var trainerPendingCommand: FTMSControlCommand?
    var trainerPendingToken: UUID?
    var trainerWriteConfirmed = false
    var trainerDeferredResponse: FTMSControlResponse?
    var trainerCommandTimeout: DispatchWorkItem?
    var manager: CBCentralManager! = CBCentralManager()
    var peripherals: [UUID: CBPeripheral] = [:]
    var records: [UUID: FixtureRecord] = [:]
    var desiredConnections: Set<UUID> = []
    var forgetPolicy = SensorForgetPolicy()
    var pendingForgottenTrainerID: UUID?
    var rememberedIDs: [UUID] = []
    var preferredTrainerID: UUID?
    var sourcePreferences = SensorSourcePreferences()
    var manuallyExcluded: Set<UUID> = []
    var bikeBindings: [UUID: Bool]?
    var ftmsControlPoints: [UUID: CBCharacteristic] = [:]
    var ftmsStatusCharacteristics: [UUID: CBCharacteristic] = [:]
    var ftmsIndicationGates: [UUID: FTMSIndicationGate] = [:]
    var ftmsCapabilities: [UUID: FTMSTargetCapabilities] = [:]
    var ftmsResistanceRanges: [UUID: FTMSValueRange] = [:]
    var ftmsInclinationRanges: [UUID: FTMSValueRange] = [:]
    var ftmsPowerRanges: [UUID: FTMSValueRange] = [:]
    private var roadTrainer: RoadTrainerSession?
    var roadTrainerWatchdog: DispatchSourceTimer?
    var roadTrainerSession: UUID?
    var roadTrainerActive = false
    var roadTrainerStatus = ""
    var roadTrainerConfirmedPower: Int?
    var roadTrainerConfirmedGrade: Double?
    var roadTrainerConfirmedResistance: Double?
    var roadTrainerConfirmedGear: Int?
    var foregroundActive = true
    var cadenceSource: UUID?
    var powerSource: UUID?
    var fixtureTelemetryAvailable = true
    var fixtureCadence: Double? = 80
    var fixturePower: Int? = 100
    var clickSessions: [UUID: ClickSessionMachine] = [:]
    var clickRegistry = ClickControllerRegistry()
    var clickInputSessions: [UUID: UUID] = [:]
    var indoorClickInvalidations = FixtureInvalidationSubject()
    var clickReconnectTasks: [UUID: DispatchWorkItem] = [:]
    var clickDeadlines: [UUID: DispatchWorkItem] = [:]
    var nextAutoAttempt: [UUID: Date] = [:]
    var sensorBootstrapRetryPolicies: [UUID: SensorBootstrapRetryPolicy] = [:]
    var sensorBootstrapRetryTasks: [UUID: [SensorBootstrapOperation: DispatchWorkItem]] = [:]
    var sensorBootstrapResumeIDs: Set<UUID> = []
    var clickSubscribedUUIDs: [UUID: Set<String>] = [:]
    var clickSuggestedSides: [UUID: ClickControllerSide] = [:]
    var clickWriteCharacteristics: [UUID: CBCharacteristic] = [:]
    // Presence-only cache input; metric selection/publication is outside this
    // FTMS test. The actual finish method removes the selected cache entry.
    var bluetoothHeartRateReadings: [UUID: Bool] = [:]
    var fixtureClearedLiveIDs: [UUID] = []
    var fixtureRecalculatedMetrics: [SensorMetricKind] = []
    var fixtureHeartRateRefreshes = 0
    var fixtureProfilePublications = 0
    static let clickRegistryDefaultsKey = "streckenschmiede.click-controller-registry.v1"
    static let clickServices = [CBUUID(string: ClickGATT.service), CBUUID(string: ClickGATT.legacyService)]
    static let clickNotificationUUIDs: Set<String> = [ClickGATT.notify.uppercased(), ClickGATT.indicate.uppercased()]
    static let supportedServices = [CBUUID(string: "1826"), CBUUID(string: "180A")]
    func reconcileTrainerSelection() { } // Selection is separately tested; never simulate an FTMS start.
    func suspendClickButtonsForNotificationLoss(_ id: UUID) { preconditionFailure("Unexpected Click loss") }
    func displayName(for peripheral: CBPeripheral) -> String { "Fixture trainer" }
    func addServiceNames(_ services: [CBUUID], to id: UUID) { } // Presentation outside bootstrap retry.
    func remember(_ id: UUID) { } // Pairing persistence is outside discovery recovery.
    func rememberBikeBinding(_ id: UUID) { }
    func removeClickClassification(_ id: UUID) { records[id]?.isClick = false }
    func markClick(_ id: UUID, suggestedSide: ClickControllerSide?) { preconditionFailure("Unexpected Click discovery") }
    func prepareConnectedClickDiscovery(_ peripheral: CBPeripheral) { preconditionFailure("Unexpected Click discovery") }

    // Explicit read-only measurement inputs. The protocol/control decisions
    // consuming these inputs are copied from production, not implemented here.
    var roadTrainerCadenceRPM: Double? { fixtureCadence }
    var roadTrainerPowerWatts: Int? { fixturePower }
    func hasFreshRoadTrainerTelemetry(_ id: UUID) -> Bool { fixtureTelemetryAvailable }
    func roadCadenceRPM(from id: UUID) -> Double? { fixtureCadence }
    func roadPowerWatts(from id: UUID) -> Int? { fixturePower }
    func failClick(_ id: UUID, _ message: String) {
        preconditionFailure("FTMS test accidentally entered the Click callback path")
    }
    func maybeInitializeClick(_ peripheral: CBPeripheral) {
        preconditionFailure("FTMS discovery must not initialize a Click")
    }
    func publishDevices() { } // UI publication is outside the protocol sequence.
    func persistBikeConfiguration() { fixtureProfilePublications += 1 }
    func clearLiveValues(from id: UUID) { fixtureClearedLiveIDs.append(id) }
    func recalculate(_ metric: SensorMetricKind) { fixtureRecalculatedMetrics.append(metric) }
    func refreshHeartRate() { fixtureHeartRateRefreshes += 1 }

    init(simulation: Bool = true, deviceID: UUID = UUID(), storage: FixtureTrainerRecoveryStorage = FixtureTrainerRecoveryStorage()) {
        fixtureRecoveryStorage = storage
        trainerRecoveryJournal = TrainerRecoveryJournal(storage: storage)
        UserDefaults.standard.resetFixture()
        let id = deviceID
        trainerDeviceID = id
        desiredConnections = [id]
        cadenceSource = id
        powerSource = id
        let device = CBPeripheral(id)
        let service = CBService("1826")
        let control = CBCharacteristic("2AD9", properties: [.write, .indicate])
        let status = CBCharacteristic("2ADA", properties: [.notify, .read])
        let features = CBCharacteristic("2ACC", properties: [.read])
        control.service = service
        status.service = service
        features.service = service
        service.characteristics = [control, status, features]
        device.services = [service]
        peripherals[id] = device
        records[id] = FixtureRecord()
        ftmsControlPoints[id] = control
        ftmsStatusCharacteristics[id] = status
        var gate = FTMSIndicationGate()
        gate.install(ObjectIdentifier(control))
        _ = gate.receive(ObjectIdentifier(control), subscribed: true)
        ftmsIndicationGates[id] = gate
        let caps = FTMSTargetCapabilities(power: true, indoorBikeSimulation: simulation)
        trainerCapabilities = caps
        ftmsCapabilities[id] = caps
        let range = FTMSValueRange(minimum: 0, maximum: 1000, increment: 1)
        trainerPowerRange = range
        ftmsPowerRanges[id] = range
    }

    deinit {
        trainerCommandTimeout?.cancel()
        roadTrainerWatchdog?.cancel()
        for tasks in sensorBootstrapRetryTasks.values { tasks.values.forEach { $0.cancel() } }
    }

    // INSERT_VERBATIM_PRODUCTION_MEMBERS
}

extension SensorHubFTMSHarness {
    static var assertions = 0
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        guard condition() else {
            FileHandle.standardError.write(Data("SensorHubFTMSHarness FAILED after \(assertions) assertions: \(message)\n".utf8))
            exit(1)
        }
    }

    static func persistentRecoveryUsesActualCommandBoundary() throws {
        for command in [FTMSControlCommand.startOrResume, .setPower(200), .setSimulationGrade(2)] {
            let storage = FixtureTrainerRecoveryStorage()
            let hub = SensorHubFTMSHarness(storage: storage)
            hub.trainerHasControl = true
            let owner = hub.trainerDeviceID!
            hub.device.beforeWrite = { _ in
                expect(storage.incident?.trainerID == owner, "incident is persisted before the actual motion write")
            }
            hub.sendTrainerCommand(command)
            expect(hub.trainerPendingCommand != nil, "legal motion enters the real adapter")
            let restarted = SensorHubFTMSHarness(deviceID: owner, storage: storage)
            restarted.restorePersistedTrainerRecovery()
            expect(restarted.trainerRecovery.owner == owner && restarted.trainerStopGate.state == .manualRequired,
                   "restart restores the same trainer's manual-stop latch")
            expect(!restarted.trainerHasControl && !restarted.trainerIsRunning,
                   "persisted incident never restores authorization or a running flag")
            restarted.sendTrainerCommand(.requestControl)
            restarted.sendTrainerCommand(.startOrResume)
            expect(restarted.device.writes.isEmpty, "restart cannot automatically request control or start")
            restarted.trainerDeviceID = UUID()
            restarted.acknowledgeManualTrainerStop()
            expect(storage.incident?.trainerID == owner, "a different device cannot clear the original incident")
            restarted.trainerDeviceID = owner
            restarted.acknowledgeManualTrainerStop()
            expect(storage.incident == nil && restarted.trainerRecovery.owner == nil,
                   "explicit manual confirmation with the original ready device clears the durable incident")
            expect(restarted.device.writes.isEmpty && restarted.trainerStopGate.state == .confirmed,
                   "manual confirmation does not send control or restart")
            let cleanRestart = SensorHubFTMSHarness(deviceID: owner, storage: storage)
            cleanRestart.restorePersistedTrainerRecovery()
            expect(cleanRestart.trainerStopGate.state == .idle && cleanRestart.trainerRecovery.owner == nil,
                   "confirmed clear survives another restart")
        }

        for indicationFirst in [false, true] {
            let hub = SensorHubFTMSHarness()
            hub.trainerHasControl = true
            hub.sendTrainerCommand(.startOrResume)
            hub.acknowledge(.startOrResume, indicationFirst: indicationFirst)
            let owner = hub.trainerDeviceID!
            hub.emergencyStopTrainer()
            expect(hub.fixtureRecoveryStorage.incident?.trainerID == owner,
                   "sending Stop does not prematurely clear persisted ownership")
            let waiting = SensorHubFTMSHarness(deviceID: owner, storage: hub.fixtureRecoveryStorage)
            waiting.restorePersistedTrainerRecovery()
            expect(waiting.trainerStopGate.state == .manualRequired,
                   "restart while Stop is unconfirmed retains recovery")
            hub.acknowledge(.stop, indicationFirst: indicationFirst)
            expect(hub.fixtureRecoveryStorage.incident == nil && hub.trainerStopGate.state == .confirmed,
                   "only matching Stop write and result clear persistence in either ACK order")
        }

        let failedSave = SensorHubFTMSHarness()
        failedSave.trainerHasControl = true
        failedSave.fixtureRecoveryStorage.failSave = true
        failedSave.sendTrainerCommand(.setPower(200))
        expect(failedSave.device.writes.isEmpty && failedSave.trainerStopGate.state == .manualRequired,
               "failed durable arm blocks a new physical load write")
        expect(failedSave.trainerRecovery.owner == failedSave.trainerDeviceID,
               "storage failure keeps ownership in memory")
        failedSave.fixtureRecoveryStorage.failSave = false
        failedSave.acknowledgeManualTrainerStop()
        expect(failedSave.trainerStopGate.state == .confirmed,
               "after storage recovers, same-device explicit acknowledgement is retryable")

        let failedClear = SensorHubFTMSHarness()
        failedClear.trainerHasControl = true
        failedClear.sendTrainerCommand(.startOrResume)
        failedClear.acknowledge(.startOrResume, indicationFirst: false)
        failedClear.fixtureRecoveryStorage.failSave = true
        failedClear.emergencyStopTrainer()
        expect(failedClear.trainerPendingCommand == .stop, "storage failure never blocks an available safe Stop")
        failedClear.acknowledge(.stop, indicationFirst: false)
        expect(failedClear.trainerStopGate.state == .manualRequired && failedClear.fixtureRecoveryStorage.incident != nil,
               "clear failure after confirmed physical Stop retains the recovery latch")
        failedClear.fixtureRecoveryStorage.failSave = false
        failedClear.acknowledgeManualTrainerStop()
        expect(failedClear.fixtureRecoveryStorage.incident == nil, "failed clear can be explicitly retried")

        let unreadable = FixtureTrainerRecoveryStorage()
        unreadable.failLoad = true
        let unknown = SensorHubFTMSHarness(storage: unreadable)
        unknown.restorePersistedTrainerRecovery()
        unknown.sendTrainerCommand(.requestControl)
        expect(unknown.device.writes.isEmpty, "unreadable saved state is not treated as an empty journal")
        unreadable.failLoad = false
        unknown.sendTrainerCommand(.requestControl)
        expect(unknown.opcodes == [0x00], "explicit retry after unlock can recover a truly empty journal")

        let lockedPending = FixtureTrainerRecoveryStorage()
        let lockedOwner = UUID()
        lockedPending.incident = TrainerRecoveryIncident(trainerID: lockedOwner, firstCommand: "Start", createdAt: Date())
        lockedPending.failLoad = true
        let recoveringPending = SensorHubFTMSHarness(deviceID: lockedOwner, storage: lockedPending)
        recoveringPending.restorePersistedTrainerRecovery()
        lockedPending.failLoad = false
        recoveringPending.sendTrainerCommand(.requestControl)
        expect(recoveringPending.device.writes.isEmpty && recoveringPending.trainerRecovery.owner == lockedOwner &&
               recoveringPending.trainerStopGate.state == .manualRequired,
               "unlock retry restores a pending owner instead of granting control")

        let paused = SensorHubFTMSHarness()
        paused.trainerHasControl = true
        paused.sendTrainerCommand(.startOrResume)
        paused.acknowledge(.startOrResume, indicationFirst: false)
        paused.sendTrainerCommand(.pause)
        paused.acknowledge(.pause, indicationFirst: false)
        expect(paused.fixtureRecoveryStorage.incident != nil, "Pause is not a terminal persisted Stop")
        paused.device.state = .disconnected
        paused.clearTrainerSelection(deviceID: paused.trainerDeviceID!)
        expect(paused.fixtureRecoveryStorage.incident != nil, "disconnect cannot erase the pending physical session")
    }

    static func proAccessEnforcedAtActualCommandBoundary() {
        let free = SensorHubFTMSHarness()
        free.trainerProAccessProvider = { false }
        expect(!free.beginRoadTrainerControl(session: UUID()), "Free cannot reserve a road session")
        free.sendTrainerCommand(.requestControl)
        free.setTrainerPower(200)
        free.setTrainerGrade(3)
        free.sendTrainerCommand(.setResistance(1))
        expect(free.device.writes.isEmpty, "Free emits no control, start or load command")
        expect(free.roadTrainer == nil && free.workoutTrainerOwnership.session == nil,
               "Free creates no hidden road or workout ownership")

        // Revocation while Request Control is pending must serialize STOP
        // after that acknowledgement, never advance to Start or load.
        for indicationFirst in [false, true] {
            let pending = SensorHubFTMSHarness()
            expect(pending.beginRoadTrainerControl(session: UUID()), "Pro begins an explicit road handshake")
            pending.trainerProAccessProvider = { false }
            pending.revokeProTrainerAccess()
            expect(pending.trainerStopGate.state == .waitingForPrevious,
                   "expiry queues stop behind the current procedure")
            expect(pending.opcodes == [0x00], "expiry never sends concurrent control traffic")
            pending.acknowledge(.requestControl, indicationFirst: indicationFirst)
            expect(pending.opcodes == [0x00, 0x08], "late control acknowledgement dispatches only stop")
            pending.acknowledge(.stop, indicationFirst: indicationFirst)
            expect(pending.roadTrainer == nil && pending.trainerStopGate.state == .confirmed,
                   "expired session ends through the confirmed existing stop path")
            let before = pending.opcodes
            expect(!pending.beginRoadTrainerControl(session: UUID()), "expired access cannot reconnect a road session")
            pending.sendTrainerCommand(.startOrResume)
            expect(pending.opcodes == before, "direct Start remains blocked after expiry")
        }

        let manual = SensorHubFTMSHarness()
        manual.trainerHasControl = true
        manual.trainerIsRunning = true
        manual.trainerProAccessProvider = { false }
        manual.setTrainerPower(200)
        expect(manual.opcodes == [0x08] && manual.trainerPendingCommand == .stop,
               "manual load after expiry requests safe stop instead of power")
        manual.acknowledge(.stop, indicationFirst: false)
        expect(manual.trainerStopGate.state == .confirmed, "stop acknowledgement works without Pro")

        let observed = SensorHubFTMSHarness()
        observed.trainerIsRunning = true
        observed.trainerProAccessProvider = { false }
        observed.revokeProTrainerAccess()
        expect(observed.device.writes.isEmpty && observed.trainerStopGate.state == .idle,
               "a sensor merely observing another app's workout does not issue stop")

        let workout = SensorHubFTMSHarness(simulation: false)
        workout.trainerHasControl = true
        workout.trainerIsRunning = true
        let authorization = workout.currentWorkoutTrainerAuthorization!
        workout.trainerProAccessProvider = { false }
        expect(!workout.requestWorkoutPower(session: UUID(), authorization: authorization, step: 0, requested: 250),
               "Free cannot acquire a workout target through the direct adapter")
        expect(workout.workoutTrainerOwnership.session == nil && !workout.opcodes.contains(0x05),
               "denied workout emits no power and records no ownership")

        // Do not call revoke explicitly: a late ACK itself must refresh access
        // before it can activate the next handshake phase or running session.
        for stage in 0...2 {
            for indicationFirst in [false, true] {
                let late = SensorHubFTMSHarness()
                expect(late.beginRoadTrainerControl(session: UUID()), "late ACK fixture starts while Pro is valid")
                if stage >= 1 { late.acknowledge(.requestControl, indicationFirst: false) }
                if stage >= 2 { late.acknowledge(.startOrResume, indicationFirst: false) }
                let pending = late.trainerPendingCommand!
                let before = late.opcodes
                late.trainerProAccessProvider = { false }
                late.acknowledge(pending, indicationFirst: indicationFirst)
                expect(late.opcodes == before + [0x08], "expired setup ACK only dispatches the serialized stop")
                expect(!late.roadTrainerActive && late.trainerPendingCommand == .stop,
                       "expired final prime ACK cannot activate a real road session")
                late.acknowledge(.stop, indicationFirst: !indicationFirst)
                expect(late.trainerStopGate.state == .confirmed && late.roadTrainer == nil,
                       "late ACK expiry drains completely with no hidden continuation")
            }
        }
    }
    var device: CBPeripheral { peripherals[trainerDeviceID!]! }
    var controlPoint: CBCharacteristic { ftmsControlPoints[trainerDeviceID!]! }
    var statusPoint: CBCharacteristic { ftmsStatusCharacteristics[trainerDeviceID!]! }
    var opcodes: [UInt8] { device.writes.map { $0.first! } }

    func acknowledge(_ expected: FTMSControlCommand, indicationFirst: Bool,
                     result: FTMSControlResult = .success) {
        Self.expect(trainerPendingCommand == expected, "expected actual pending command before ACK: \(expected)")
        let response = FTMSControlResponse(requestOpcode: expected.opcode, result: result)
        if indicationFirst {
            let before = device.writes.count
            handleTrainerResponse(response, deviceID: trainerDeviceID!)
            Self.expect(trainerDeferredResponse == response, "matching response waits for actual write completion")
            Self.expect(trainerPendingCommand == expected && device.writes.count == before,
                        "indication alone cannot advance command sequence")
            peripheral(device, didWriteValueFor: controlPoint, error: nil)
        } else {
            peripheral(device, didWriteValueFor: controlPoint, error: nil)
            Self.expect(trainerWriteConfirmed && trainerPendingCommand == expected,
                        "write completion alone cannot advance command sequence")
            handleTrainerResponse(response, deviceID: trainerDeviceID!)
        }
    }

    static func normalStartupSequences() {
        // All eight ACK/write orders across all three SIM setup commands.
        for ordering in 0..<8 {
            let hub = SensorHubFTMSHarness()
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "explicit real start is accepted")
            expect(hub.opcodes == [0x00] && !hub.roadTrainerActive, "first actual wire command requests control only")
            hub.acknowledge(.requestControl, indicationFirst: ordering & 1 != 0)
            expect(hub.opcodes == [0x00, 0x07] && !hub.roadTrainerActive, "control ACK starts exactly one Start command")
            hub.handleTrainerStatus(.started, deviceID: hub.trainerDeviceID!)
            expect(hub.trainerPendingCommand == .startOrResume && !hub.roadTrainerActive,
                   "machine Started before ACK does not consume Start or activate road load")
            hub.acknowledge(.startOrResume, indicationFirst: ordering & 2 != 0)
            expect(hub.opcodes == [0x00, 0x07, 0x11], "Start ACK writes the SIM baseline")
            expect(!hub.roadTrainerActive, "baseline still needs its own confirmed write and response")
            hub.acknowledge(.setSimulationGrade(0), indicationFirst: ordering & 4 != 0)
            expect(hub.roadTrainerActive && hub.roadTrainerConfirmedGrade == 0, "actual hub becomes active only after baseline ACK")
            expect(hub.trainerPendingCommand == nil && !hub.trainerCommandInFlight, "all setup procedures completed")
            let generation = hub.trainerAuthorizationGeneration
            hub.handleTrainerStatus(.started, deviceID: hub.trainerDeviceID!)
            expect(hub.trainerAuthorizationGeneration == generation, "duplicate Started cannot invalidate current authorization")
            hub.handleTrainerStatus(.other(0x12), deviceID: hub.trainerDeviceID!)
            expect(hub.roadTrainerActive, "unrelated machine status does not cancel the running road session")
        }
    }

    static func terminalStatusWhilePending() {
        for pendingStage in 0..<3 {
            for indicationFirst in [false, true] {
                for status in [FTMSMachineStatus.stopped, .paused] {
                    let hub = SensorHubFTMSHarness()
                    expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start fixture for terminal status")
                    if pendingStage >= 1 { hub.acknowledge(.requestControl, indicationFirst: false) }
                    if pendingStage >= 2 { hub.acknowledge(.startOrResume, indicationFirst: false) }
                    let pending = hub.trainerPendingCommand!
                    let token = hub.trainerPendingToken
                    let originalTimeout = hub.trainerCommandTimeout
                    let before = hub.opcodes
                    hub.handleTrainerStatus(status, deviceID: hub.trainerDeviceID!)
                    expect(hub.trainerPendingCommand == pending && hub.trainerPendingToken == token,
                           "normal Stop/Pause retains the live procedure until its response")
                    expect(hub.trainerStopGate.state == .waitingForPrevious,
                           "terminal intent queues behind existing procedure, including Request Control")
                    expect(!hub.roadTrainerActive && hub.workoutTrainerOwnership.terminalRequested,
                           "terminal status closes the road input session immediately")
                    expect(hub.opcodes == before, "no concurrent stop/write before the pending response")
                    hub.acknowledge(pending, indicationFirst: indicationFirst)
                    expect(hub.trainerPendingCommand == .stop, "late successful setup response can only dispatch the queued stop")
                    let stopToken = hub.trainerPendingToken
                    expect(stopToken != nil && stopToken != token,
                           "old road completion preserves the newly serialized Stop token")
                    expect(originalTimeout?.isCancelled == true && hub.trainerCommandTimeout?.isCancelled == false,
                           "old command timeout is cancelled while the new Stop timeout remains armed")
                    originalTimeout?.perform()
                    expect(hub.trainerPendingToken == stopToken && hub.trainerPendingCommand == .stop,
                           "late old timeout cannot consume the new Stop procedure")
                    expect(hub.opcodes == before + [0x08], "no delayed Start/SIM target after terminal request")
                    expect(!hub.roadTrainerActive && hub.roadTrainerConfirmedGrade == nil,
                           "late ACK cannot revive the load session")
                    hub.handleTrainerStatus(.stopped, deviceID: hub.trainerDeviceID!)
                    expect(hub.trainerPendingCommand == .stop, "stop status does not replace pending Stop response")
                    hub.acknowledge(.stop, indicationFirst: !indicationFirst)
                    expect(hub.trainerStopGate.state == .confirmed && hub.roadTrainerSession == nil,
                           "matching stop ACK completes terminal cleanup")
                    expect(hub.workoutTrainerOwnership.session == nil && !hub.trainerIsRunning,
                           "owner is released only after confirmed stop")
                    hub.sendTrainerCommand(.requestControl)
                    hub.acknowledge(.requestControl, indicationFirst: indicationFirst)
                    expect(hub.trainerHasControl && !hub.trainerIsRunning && hub.trainerStopGate.state == .confirmed,
                           "fresh explicit control request after confirmed stop is accepted without automatic start")
                }
            }
        }
    }

    static func hardFailureAndForeignCallbacks() {
        for status in [FTMSMachineStatus.reset, .safetyStop, .controlPermissionLost] {
            let hub = SensorHubFTMSHarness()
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start hard-failure fixture")
            let original = hub.opcodes
            hub.handleTrainerStatus(status, deviceID: hub.trainerDeviceID!)
            expect(hub.trainerStopGate.state == .manualRequired, "reset/safety/control loss still requires explicit recovery")
            expect(hub.trainerPendingCommand == nil && hub.roadTrainerSession == nil, "hard failure invalidates pending procedure and road session")
            hub.peripheral(hub.device, didWriteValueFor: hub.controlPoint, error: nil)
            hub.handleTrainerResponse(.init(requestOpcode: 0x00, result: .success), deviceID: hub.trainerDeviceID!)
            expect(hub.opcodes == original && !hub.roadTrainerActive, "late response after hard failure sends no new command")
        }
        let hub = SensorHubFTMSHarness()
        expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start foreign-callback fixture")
        let token = hub.trainerPendingToken
        hub.handleTrainerStatus(.stopped, deviceID: UUID())
        hub.handleTrainerResponse(.init(requestOpcode: 0x00, result: .success), deviceID: UUID())
        expect(hub.trainerPendingToken == token && hub.trainerDeferredResponse == nil, "foreign trainer cannot affect selected procedure")
        hub.handleTrainerResponse(.init(requestOpcode: 0x07, result: .success), deviceID: hub.trainerDeviceID!)
        expect(hub.trainerPendingToken == token && hub.trainerDeferredResponse == nil, "wrong opcode cannot confirm current request")
        hub.peripheral(hub.device, didWriteValueFor: CBCharacteristic("2AD9", properties: [.write, .indicate]), error: nil)
        expect(!hub.trainerWriteConfirmed, "stale control-point object cannot confirm current write")
        hub.peripheral(hub.device, didWriteValueFor: hub.controlPoint, error: NSError(domain: "fixture", code: 1))
        expect(hub.trainerStopGate.state == .manualRequired && hub.trainerPendingCommand == nil,
               "actual write-error callback takes the hard-failure path")
    }

    static func statusIngressAndDiscovery() {
        let mutations: [(String, (SensorHubFTMSHarness) -> Void)] = [
            ("notification disabled", { $0.statusPoint.isNotifying = false }),
            ("not a notification characteristic", { $0.statusPoint.properties = [.read] }),
            ("radio unavailable", { $0.manager.state = .poweredOff }),
            ("peripheral disconnected", { $0.device.state = .disconnected }),
            ("assignment excluded", { $0.manuallyExcluded.insert($0.trainerDeviceID!) }),
            ("missing parent service", { $0.statusPoint.service = nil }),
            ("old parent service", { $0.device.services = [CBService("1826")] }),
            ("old characteristic", { $0.statusPoint.service?.characteristics = [$0.controlPoint] }),
            ("replaced current characteristic", { hub in
                hub.ftmsStatusCharacteristics[hub.trainerDeviceID!] = CBCharacteristic("2ADA", properties: [.notify])
            }),
        ]
        for (name, mutate) in mutations {
            let hub = SensorHubFTMSHarness()
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start ingress case \(name)")
            let device = hub.device, point = hub.statusPoint
            let token = hub.trainerPendingToken
            let history = hub.trainerProtocolDiagnostics
            mutate(hub)
            hub.receiveTrainerStatus(Data([0x02, 0x01]), peripheral: device, characteristic: point)
            expect(hub.trainerPendingToken == token && hub.trainerStopGate.state == .idle,
                   "untrusted status cannot cancel current command: \(name)")
            expect(hub.trainerProtocolDiagnostics == history, "ignored callback creates no false status evidence: \(name)")
        }
        let hub = SensorHubFTMSHarness()
        expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start current ingress fixture")
        let foreign = CBPeripheral(hub.trainerDeviceID!)
        foreign.services = hub.device.services
        let token = hub.trainerPendingToken
        hub.receiveTrainerStatus(Data([0x02, 0x01]), peripheral: foreign, characteristic: hub.statusPoint)
        expect(hub.trainerPendingToken == token && hub.trainerStopGate.state == .idle,
               "matching UUID on a stale peripheral object cannot cancel current command")
        hub.receiveTrainerStatus(Data(), peripheral: hub.device, characteristic: hub.statusPoint)
        expect(hub.trainerPendingToken == token && hub.trainerStopGate.state == .idle,
               "malformed status is diagnosed without inventing a stop")
        expect(hub.trainerProtocolDiagnostics.last?.contains("Ungültiger FTMS-Status") == true,
               "actual parser failure remains visible")
        hub.receiveTrainerStatus(Data([0x02, 0x01]), peripheral: hub.device, characteristic: hub.statusPoint)
        expect(hub.trainerStopGate.state == .waitingForPrevious && hub.trainerPendingToken == token,
               "valid current live status reaches actual terminal-drain logic")
        hub.receiveTrainerStatus(Data([0x04]), peripheral: hub.device, characteristic: hub.statusPoint)
        expect(!hub.trainerIsRunning && !hub.roadTrainerActive,
               "late Started event cannot revive a terminal session")
        expect(!hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true),
               "another start cannot bypass pending terminal cleanup")

        let discovery = SensorHubFTMSHarness()
        discovery.controlPoint.properties.insert(.read)
        let service = discovery.device.services!.first!
        discovery.peripheral(discovery.device, didDiscoverCharacteristicsFor: service, error: nil)
        expect(discovery.device.reads.contains("2ACC"), "normal metadata remains readable")
        expect(!discovery.device.reads.contains("2ADA"), "actual discovery callback never reads cached event-stream status")
        expect(!discovery.device.reads.contains("2AD9"), "actual discovery never reads a cached control response")
        expect(discovery.device.notifyRequests.contains("2ADA"), "actual discovery still subscribes live machine status")
        expect(discovery.isCurrentFTMSStatusCallback(discovery.device, discovery.statusPoint),
               "current discovered status object is accepted")
        let oldStatus = discovery.statusPoint
        let duplicate = CBCharacteristic("2ADA", properties: [.notify])
        duplicate.service = service
        service.characteristics?.append(duplicate)
        discovery.peripheral(discovery.device, didDiscoverCharacteristicsFor: service, error: nil)
        expect(discovery.ftmsStatusCharacteristics[discovery.trainerDeviceID!] == nil,
               "ambiguous duplicate status characteristics are not accepted")
        expect(!discovery.isCurrentFTMSStatusCallback(discovery.device, oldStatus),
               "previous status identity cannot survive ambiguous rediscovery")

        for _ in 0..<20 { hub.recordTrainerProtocol(String(repeating: "x", count: 1000)) }
        expect(hub.trainerProtocolDiagnostics.count == 12, "protocol diagnosis retains only twelve metadata entries")
        expect(hub.trainerProtocolDiagnostics.allSatisfy { $0.count <= 187 }, "each diagnostic entry has a bounded size")
    }

    static func failedTerminalControlAndTimeout() {
        for result in [FTMSControlResult.controlNotPermitted, .operationFailed, .opcodeNotSupported] {
            let hub = SensorHubFTMSHarness()
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start denied-control fixture")
            hub.handleTrainerStatus(.stopped, deviceID: hub.trainerDeviceID!)
            hub.acknowledge(.requestControl, indicationFirst: true, result: result)
            expect(hub.trainerStopGate.state == .manualRequired && !hub.trainerHasControl,
                   "denied pending control cannot pretend to send a confirmed stop")
            expect(hub.opcodes == [0x00] && !hub.roadTrainerActive,
                   "denied control cannot start a ride or write a target")
        }
        let hub = SensorHubFTMSHarness()
        expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start real timeout fixture")
        hub.handleTrainerStatus(.paused, deviceID: hub.trainerDeviceID!)
        expect(hub.trainerCommandTimeout != nil, "terminal drain preserves the actual pending command timeout")
        hub.trainerCommandTimeout?.perform()
        expect(hub.trainerStopGate.state == .manualRequired && hub.trainerPendingCommand == nil,
               "real production timeout still requires explicit recovery")
        expect(hub.opcodes == [0x00] && !hub.roadTrainerActive,
               "timed-out terminal request cannot send delayed load")
    }

    static func pendingForgetFixture(stage: Int) -> SensorHubFTMSHarness {
        let hub = SensorHubFTMSHarness()
        expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: true), "start actual forgetting fixture")
        if stage >= 1 { hub.acknowledge(.requestControl, indicationFirst: false) }
        if stage >= 2 { hub.acknowledge(.startOrResume, indicationFirst: true) }
        if stage >= 3 {
            hub.acknowledge(.setSimulationGrade(0), indicationFirst: false)
            // Enter the actual command adapter with a legal nonzero target;
            // timing/ramp arithmetic is covered by its existing core tests.
            hub.sendRoadTrainerCommand(.setSimulationGrade(1), phase: .running, gear: 3)
            expect(hub.trainerPendingCommand == .setSimulationGrade(1), "running SIM target is genuinely in flight")
        }
        hub.manager.allowedDisconnectIDs = [hub.trainerDeviceID!]
        return hub
    }

    func addUnrelatedPeripheral() -> CBPeripheral {
        let id = UUID(), peripheral = CBPeripheral(UUID())
        // The identifier used by every dictionary is the actual fake peripheral's ID.
        let unrelated = peripheral.identifier
        peripherals[unrelated] = peripheral
        records[unrelated] = FixtureRecord(model: "Another trainer", services: ["FTMS"],
                                            heartRateBpm: 120, cadenceRpm: 80, powerWatts: 150)
        desiredConnections.insert(unrelated)
        clickInputSessions[unrelated] = id
        return peripheral
    }

    static func forgettingWhileProcedurePending() {
        for stage in 0..<4 {
            for indicationFirst in [false, true] {
                let hub = pendingForgetFixture(stage: stage)
                let device = hub.device, id = device.identifier, point = hub.controlPoint
                let other = hub.addUnrelatedPeripheral(), otherRecord = hub.records[other.identifier]
                let pending = hub.trainerPendingCommand!, token = hub.trainerPendingToken
                let before = device.writes
                hub.rememberedIDs = [id, other.identifier]
                hub.preferredTrainerID = id
                hub.bikeBindings = [id: true, other.identifier: true]
                hub.sourcePreferences.setPreferredDeviceID(id, for: .power)
                hub.sourcePreferences.setPreferredDeviceID(other.identifier, for: .cadence)
                SensorSourcePreferenceStore.save(hub.sourcePreferences)
                UserDefaults.standard.set(id.uuidString, forKey: "sensorPreferredTrainerID")
                let reconnect = DispatchWorkItem {}, deadline = DispatchWorkItem {}
                hub.clickReconnectTasks[id] = reconnect
                hub.clickDeadlines[id] = deadline
                hub.nextAutoAttempt[id] = Date()

                hub.forgetDevice(id)
                expect(hub.forgetPolicy.isForgotten(id) && SensorForgetStore.load().isForgotten(id),
                       "actual forget method persists exclusion before awaiting the trainer")
                expect(hub.pendingForgottenTrainerID == id && hub.trainerDeviceID == id && hub.desiredConnections.contains(id),
                       "existing selected connection survives only while its ordered Stop is pending")
                expect(hub.trainerPendingCommand == pending && hub.trainerPendingToken == token && device.writes == before,
                       "forgetting retains the original procedure and emits no concurrent command")
                expect(hub.trainerStopGate.state == .waitingForPrevious && hub.workoutTrainerOwnership.terminalRequested,
                       "forgetting terminates ownership and serializes behind the existing ACK")
                expect(hub.manager.cancelledConnections.isEmpty && hub.fixtureClearedLiveIDs.isEmpty,
                       "no disconnect or sensor cleanup before the pending command and Stop ACK")
                expect(hub.rememberedIDs == [other.identifier] && hub.preferredTrainerID == nil && hub.bikeBindings?[id] == nil,
                       "actual saved-assignment helper removes only the forgotten binding")
                expect(hub.sourcePreferences.preferredDeviceID(for: .power) == nil &&
                       SensorSourcePreferenceStore.load().preferredDeviceID(for: .power) == nil &&
                       hub.sourcePreferences.preferredDeviceID(for: .cadence) == other.identifier,
                       "current and legacy preferred sources are cleared without removing another source")
                expect(UserDefaults.standard.string(forKey: "sensorPreferredTrainerID") == nil,
                       "legacy preferred trainer cannot resurrect a forgotten selection")
                expect(reconnect.isCancelled && deadline.isCancelled && hub.nextAutoAttempt[id] == nil,
                       "queued reconnect and Click deadline are cancelled immediately")
                hub.sendTrainerCommand(.startOrResume)
                hub.sendTrainerCommand(.setSimulationGrade(2))
                expect(device.writes == before, "ordinary commands cannot bypass a forgotten device's terminal drain")
                hub.acknowledge(pending, indicationFirst: indicationFirst)
                expect(hub.trainerPendingCommand == .stop && device.writes == before + [Data([0x08, 0x01])],
                       "the original ACK can dispatch only the priority Stop")
                expect(hub.manager.cancelledConnections.isEmpty && hub.trainerDeviceID == id,
                       "dispatching Stop is not a stop confirmation or permission to disconnect")
                hub.acknowledge(.stop, indicationFirst: !indicationFirst)
                expect(hub.manager.cancelledConnections == [id] && hub.trainerDeviceID == nil &&
                       hub.pendingForgottenTrainerID == nil && !hub.desiredConnections.contains(id),
                       "confirmed Stop finishes forgetting and requests exactly one disconnect")
                expect(hub.trainerStopGate.state == .confirmed && hub.trainerRecovery.owner == nil &&
                       hub.workoutTrainerOwnership.session == nil && !hub.trainerIsRunning,
                       "confirmed Stop releases ownership without manufacturing a recovery fault")
                expect(hub.records[id]?.connectionState == "Vergessen" && hub.fixtureClearedLiveIDs == [id] &&
                       !hub.connectionAllowed(id), "finished device loses live data and connection eligibility")
                expect(hub.forgetPolicy.requiresExplicitTrainerSelection,
                       "forgetting never authorizes selecting another trainer automatically")
                expect(hub.peripherals[other.identifier] === other && hub.records[other.identifier] == otherRecord &&
                       hub.desiredConnections.contains(other.identifier) && other.writes.isEmpty,
                       "another peripheral, its values and desired connection stay untouched")
                hub.peripheral(device, didWriteValueFor: point, error: nil)
                hub.handleTrainerResponse(.init(requestOpcode: pending.opcode, result: .success), deviceID: id)
                hub.forgetDevice(id)
                expect(hub.manager.cancelledConnections == [id] && device.writes == before + [Data([0x08, 0x01])],
                       "late callbacks and repeated forget cannot restart or repeat cleanup")
            }
        }
    }

    static func forgettingFailureKeepsRecovery() {
        for stage in 0..<4 {
            for timeoutDuringStop in [false, true] {
                let hub = pendingForgetFixture(stage: stage)
                let device = hub.device, id = device.identifier, point = hub.controlPoint
                let pending = hub.trainerPendingCommand!
                hub.forgetDevice(id)
                if timeoutDuringStop { hub.acknowledge(pending, indicationFirst: true) }
                let before = device.writes
                hub.trainerCommandTimeout?.perform()
                expect(hub.trainerStopGate.state == .manualRequired && hub.trainerRecovery.owner == id,
                       "real timeout while forgetting preserves the original unresolved physical-stop owner")
                expect(hub.workoutTrainerOwnership.trainer == id && hub.workoutTrainerOwnership.terminalRequested,
                       "forgetting on timeout does not release unconfirmed ownership")
                expect(hub.manager.cancelledConnections == [id] && hub.trainerDeviceID == nil &&
                       hub.pendingForgottenTrainerID == nil && !hub.desiredConnections.contains(id),
                       "timeout ends app pairing and pending UI while requesting disconnect")
                expect(hub.forgetPolicy.isForgotten(id) && hub.forgetPolicy.requiresExplicitTrainerSelection &&
                       !hub.connectionAllowed(id), "timeout cannot reconnect or substitute a trainer")
                hub.peripheral(device, didWriteValueFor: point, error: nil)
                hub.handleTrainerResponse(.init(requestOpcode: pending.opcode, result: .success), deviceID: id)
                hub.handleTrainerStatus(.stopped, deviceID: id)
                hub.finishForgettingTrainerIfPossible()
                expect(device.writes == before && hub.manager.cancelledConnections == [id] &&
                       hub.trainerStopGate.state == .manualRequired && hub.trainerRecovery.owner == id,
                       "late status/ACK and cleanup cannot turn an uncertain stop into success")
            }
            for result in [FTMSControlResult.operationFailed, .controlNotPermitted] {
                let hub = pendingForgetFixture(stage: stage)
                let device = hub.device, id = device.identifier, pending = hub.trainerPendingCommand!
                hub.forgetDevice(id)
                hub.acknowledge(pending, indicationFirst: false)
                let before = device.writes
                hub.acknowledge(.stop, indicationFirst: true, result: result)
                expect(hub.trainerStopGate.state == .manualRequired && hub.trainerRecovery.owner == id &&
                       hub.workoutTrainerOwnership.trainer == id, "negative Stop ACK retains unresolved physical-stop ownership")
                expect(hub.manager.cancelledConnections == [id] && hub.trainerDeviceID == nil &&
                       hub.pendingForgottenTrainerID == nil && !hub.desiredConnections.contains(id),
                       "negative Stop ACK still finishes app forgetting without a successful stop claim")
                expect(device.writes == before && !hub.roadTrainerActive && hub.forgetPolicy.requiresExplicitTrainerSelection,
                       "rejected Stop cannot dispatch another target or authorize a replacement trainer")
            }
        }
        for result in [FTMSControlResult.operationFailed, .controlNotPermitted] {
            let hub = pendingForgetFixture(stage: 0)
            let device = hub.device, id = device.identifier
            hub.forgetDevice(id)
            hub.acknowledge(.requestControl, indicationFirst: true, result: result)
            expect(device.writes == [Data([0x00])] && hub.trainerStopGate.state == .manualRequired &&
                   hub.trainerRecovery.owner == id, "denied Control cannot send Stop without ownership or claim it succeeded")
            expect(hub.manager.cancelledConnections == [id] && hub.trainerDeviceID == nil &&
                   hub.pendingForgottenTrainerID == nil, "Control denial ends app pairing without leaving a pending UI")
        }
    }

    static func forgettingWithoutActiveControl() throws {
        let idle = SensorHubFTMSHarness()
        let device = idle.device, id = device.identifier, other = idle.addUnrelatedPeripheral()
        let otherRecord = idle.records[other.identifier]
        idle.manager.allowedDisconnectIDs = [id]
        idle.forgetDevice(id)
        expect(device.writes.isEmpty && idle.manager.cancelledConnections == [id] && idle.trainerDeviceID == nil,
               "idle trainer with no control or pending command is forgotten without an invented Stop write")
        expect(idle.trainerStopGate.state == .idle && idle.trainerRecovery.owner == nil &&
               idle.pendingForgottenTrainerID == nil, "idle forgetting creates no fictitious stop or recovery incident")
        expect(idle.records[other.identifier] == otherRecord && idle.desiredConnections.contains(other.identifier),
               "idle forgetting keeps another peripheral's binding and measurements")

        let sensorHub = SensorHubFTMSHarness()
        let selectedTrainer = sensorHub.trainerDeviceID!
        let sensor = sensorHub.addUnrelatedPeripheral(), sensorID = sensor.identifier
        sensorHub.records[sensorID]?.services = ["Click V2"]
        sensorHub.records[sensorID]?.canControlFTMS = false
        sensorHub.records[sensorID]?.isClick = true
        sensorHub.records[sensorID]?.clickSide = ClickControllerSide.left.label
        try sensorHub.clickRegistry.assign(sensorID, to: .left)
        try sensorHub.clickRegistry.assign(selectedTrainer, to: .right)
        UserDefaults.standard.set(try JSONEncoder().encode(sensorHub.clickRegistry), forKey: clickRegistryDefaultsKey)
        sensorHub.bluetoothHeartRateReadings[sensorID] = true
        sensorHub.bluetoothHeartRateReadings[selectedTrainer] = true
        sensorHub.manager.allowedDisconnectIDs = [sensorID]
        sensorHub.forgetDevice(sensorID)
        expect(sensorHub.trainerDeviceID == selectedTrainer && sensorHub.manager.cancelledConnections == [sensorID] &&
               sensorHub.device.writes.isEmpty, "forgetting a normal sensor leaves the selected trainer untouched")
        expect(sensorHub.clickRegistry.id(for: .left) == nil && sensorHub.clickRegistry.id(for: .right) == selectedTrainer &&
               sensorHub.records[sensorID]?.clickSide == nil, "actual assignment cleanup removes only the forgotten Click side")
        let registry = try JSONDecoder().decode(ClickControllerRegistry.self,
            from: UserDefaults.standard.data(forKey: clickRegistryDefaultsKey)!)
        expect(registry == sensorHub.clickRegistry, "legacy Click assignment is cleared through the actual persistence helper")
        expect(sensorHub.bluetoothHeartRateReadings[sensorID] == nil &&
               sensorHub.bluetoothHeartRateReadings[selectedTrainer] == true &&
               sensorHub.records[sensorID]?.powerWatts == nil && sensorHub.records[sensorID]?.cadenceRpm == nil,
               "forgotten sensor values are cleared without clearing another sensor's cache")
        expect(!sensorHub.forgetPolicy.requiresExplicitTrainerSelection,
               "forgetting a non-trainer does not invent a trainer-selection incident")
    }

    static func forgettingOfflineProfileTrainer() {
        for knownTrainer in [false, true] {
            let hub = SensorHubFTMSHarness()
            let active = hub.device, activeID = active.identifier
            let offlineID = UUID()
            hub.records[activeID]?.powerWatts = 150
            hub.records[activeID]?.cadenceRpm = 80
            let activeRecord = hub.records[activeID]
            hub.rememberedIDs = [activeID, offlineID]
            hub.bikeBindings = [activeID: true, offlineID: true]
            hub.preferredTrainerID = activeID
            hub.sourcePreferences.setPreferredDeviceID(activeID, for: .power)

            expect(hub.records[offlineID] == nil && hub.peripherals[offlineID] == nil &&
                   !hub.isTrainer(offlineID), "offline profile binding has no live classification or transport")
            hub.forgetDevice(offlineID, knownTrainer: knownTrainer)
            let saved = SensorForgetStore.load()
            expect(hub.forgetPolicy.isForgotten(offlineID) && saved.isForgotten(offlineID),
                   "forgetting an offline profile binding persists its exclusion without discovery")
            expect(hub.forgetPolicy.requiresExplicitTrainerSelection == knownTrainer &&
                   saved.requiresExplicitTrainerSelection == knownTrainer,
                   "stored trainer hint blocks automatic replacement even without a live device record")
            expect(hub.rememberedIDs == [activeID] && hub.bikeBindings?[offlineID] == nil &&
                   hub.bikeBindings?[activeID] == true && !hub.connectionAllowed(offlineID),
                   "offline forgotten assignment cannot restore its automatic connection")
            expect(hub.trainerDeviceID == activeID && hub.preferredTrainerID == activeID &&
                   hub.peripherals[activeID] === active && hub.records[activeID] == activeRecord &&
                   hub.desiredConnections == [activeID] &&
                   hub.sourcePreferences.preferredDeviceID(for: .power) == activeID,
                   "forgetting another offline binding preserves the currently selected trainer and values")
            expect(active.writes.isEmpty && hub.manager.cancelledConnections.isEmpty &&
                   hub.pendingForgottenTrainerID == nil && hub.trainerPendingCommand == nil,
                   "offline forgetting neither emits a radio command nor disconnects another device")
            expect(hub.trainerStopGate.state == .idle && hub.trainerRecovery.owner == nil &&
                   !hub.trainerHasControl && !hub.trainerIsRunning,
                   "offline forgetting invents neither physical stop confirmation nor a recovery incident")
        }
    }

    func configureModes(simulation: Bool, resistance: Bool, power: Bool,
                        model: String? = "Generic FTMS trainer") {
        let id = trainerDeviceID!
        let capabilities = FTMSTargetCapabilities(resistance: resistance, power: power,
                                                  indoorBikeSimulation: simulation)
        trainerCapabilities = capabilities
        ftmsCapabilities[id] = capabilities
        records[id]?.model = model
        if resistance {
            let range = FTMSValueRange(minimum: 1, maximum: 20, increment: 0.1)
            trainerResistanceRange = range
            ftmsResistanceRanges[id] = range
        } else {
            trainerResistanceRange = nil
            ftmsResistanceRanges[id] = nil
        }
        if !power {
            trainerPowerRange = nil
            ftmsPowerRanges[id] = nil
        }
    }

    static func genericTrainerCapabilitiesAndResistanceStartup() {
        for model in [nil, "", "KICKR", "Generic FTMS trainer", "355194"] as [String?] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: true, resistance: false, power: false, model: model)
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: false),
                   "generic FTMS capability allows a ride without a fabricated D100 identity")
            hub.acknowledge(.requestControl, indicationFirst: true)
            hub.acknowledge(.startOrResume, indicationFirst: false)
            hub.acknowledge(.setSimulationGrade(0), indicationFirst: true)
            expect(hub.roadTrainerActive && hub.roadTrainerConfirmedGrade == 0 &&
                   hub.opcodes == [0x00, 0x07, 0x11],
                   "generic trainer reaches active SIM only after its own confirmed baseline")
        }

        for indicationFirst in [false, true] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: false, resistance: true, power: false)
            let session = UUID()
            expect(hub.beginRoadTrainerControl(session: session, confirmedD100: false),
                   "a resistance-only FTMS trainer can enter the actual ride adapter")
            hub.acknowledge(.requestControl, indicationFirst: indicationFirst)
            expect(hub.trainerPendingCommand == .setResistance(1) && !hub.roadTrainerActive &&
                   hub.opcodes == [0x00, 0x04], "resistance startup uses the advertised minimum, never invented zero")
            hub.acknowledge(.setResistance(1), indicationFirst: !indicationFirst)
            expect(hub.trainerPendingCommand == .startOrResume && !hub.roadTrainerActive,
                   "baseline before Start does not prematurely activate the ride")
            hub.acknowledge(.startOrResume, indicationFirst: indicationFirst)
            expect(hub.trainerPendingCommand == .setResistance(1) && !hub.roadTrainerActive,
                   "Start creates a new generation requiring a fresh resistance baseline")
            hub.acknowledge(.setResistance(1), indicationFirst: !indicationFirst)
            expect(hub.roadTrainerActive && hub.trainerTargetResistance == 1 &&
                   hub.roadTrainerSession == session && hub.trainerHasControl && hub.trainerIsRunning,
                   "only the post-Start resistance ACK activates the same trainer session")
            expect(hub.opcodes == [0x00, 0x04, 0x07, 0x04] &&
                   hub.roadTrainerConfirmedGrade == nil && hub.roadTrainerConfirmedPower == nil,
                   "resistance-only startup neither writes unsupported modes nor labels resistance as watts or grade")
            // Advance only the ramp's clock input; no radio confirmation or
            // control decision is fabricated by the fixture.
            var road = hub.roadTrainer!
            var ramp = RoadTrainerResistanceRamp(range: hub.trainerResistanceRange!)!
            expect(ramp.confirm(value: 1, at: ProcessInfo.processInfo.systemUptime - 1),
                   "resistance fixture advances its confirmed baseline timestamp")
            road.resistanceRamp = ramp
            hub.roadTrainer = road
            hub.updateRoadTrainerResistance(session: session, requestedFraction: 0.5, gear: 2)
            guard case let .setResistance(value)? = hub.trainerPendingCommand else {
                expect(false, "actual relative-resistance update sends a resistance target")
                return
            }
            expect(value > 1 && value <= 20 && hub.trainerTargetResistance == 1 &&
                   hub.roadTrainerConfirmedResistance == 1,
                   "higher requested resistance writes within reported bounds but keeps the last confirmed value")
            hub.acknowledge(.setResistance(value), indicationFirst: indicationFirst)
            expect(hub.trainerTargetResistance == value && hub.roadTrainerConfirmedResistance == value,
                   "the actual matching ACK publishes the increased resistance target")
        }
    }

    static func capabilityFallbackStaysWithTheSameTrainer() {
        for indicationFirst in [false, true] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: true, resistance: true, power: true)
            let id = hub.trainerDeviceID!, session = UUID()
            let other = hub.addUnrelatedPeripheral()
            expect(hub.beginRoadTrainerControl(session: session, confirmedD100: false), "start generic compatibility fixture")
            hub.acknowledge(.requestControl, indicationFirst: indicationFirst)
            hub.acknowledge(.startOrResume, indicationFirst: !indicationFirst)
            hub.acknowledge(.setSimulationGrade(0), indicationFirst: indicationFirst, result: .opcodeNotSupported)
            expect(hub.trainerPendingCommand == .setResistance(1) && hub.opcodes == [0x00, 0x07, 0x11, 0x04],
                   "unsupported SIM drains its exact ACK before trying supported resistance baseline")
            expect(!hub.roadTrainerActive && hub.roadTrainerSession == session && hub.trainerDeviceID == id &&
                   hub.workoutTrainerOwnership.session == session && hub.workoutTrainerOwnership.trainer == id,
                   "fallback preserves exact session and device ownership while baseline remains unconfirmed")
            expect(hub.roadTrainerConfirmedGrade == nil && hub.trainerTargetGrade == nil && other.writes.isEmpty,
                   "rejected SIM publishes no target and never redirects any command to another trainer")
            hub.acknowledge(.setResistance(1), indicationFirst: !indicationFirst, result: .invalidParameter)
            expect(hub.trainerPendingCommand == .setPower(0) && hub.opcodes == [0x00, 0x07, 0x11, 0x04, 0x05],
                   "rejected resistance falls through to supported ERG at its validated zero baseline")
            expect(!hub.roadTrainerActive && hub.roadTrainerSession == session && hub.trainerDeviceID == id &&
                   hub.trainerTargetResistance == nil && other.writes.isEmpty,
                   "second fallback keeps the same owner without publishing rejected resistance")
            hub.acknowledge(.setPower(0), indicationFirst: indicationFirst)
            expect(hub.roadTrainerActive && hub.roadTrainerConfirmedPower == 0 &&
                   hub.trainerPendingCommand == nil && hub.roadTrainerConfirmedGrade == nil &&
                   hub.trainerDeviceID == id && other.writes.isEmpty,
                   "fresh measured feedback plus exact ERG ACK activates only the original trainer")
        }

        let exhausted = SensorHubFTMSHarness()
        exhausted.configureModes(simulation: true, resistance: true, power: true)
        expect(exhausted.beginRoadTrainerControl(session: UUID(), confirmedD100: false), "start finite fallback fixture")
        exhausted.acknowledge(.requestControl, indicationFirst: false)
        exhausted.acknowledge(.startOrResume, indicationFirst: false)
        exhausted.acknowledge(.setSimulationGrade(0), indicationFirst: true, result: .invalidParameter)
        exhausted.acknowledge(.setResistance(1), indicationFirst: true, result: .opcodeNotSupported)
        exhausted.acknowledge(.setPower(0), indicationFirst: true, result: .opcodeNotSupported)
        expect(exhausted.trainerPendingCommand == .stop &&
               exhausted.opcodes == [0x00, 0x07, 0x11, 0x04, 0x05, 0x08] &&
               !exhausted.roadTrainerActive && exhausted.workoutTrainerOwnership.terminalRequested,
               "exhausted modes stop instead of retrying a rejected mode or selecting another trainer")
        exhausted.acknowledge(.stop, indicationFirst: false)
        expect(exhausted.roadTrainerSession == nil && exhausted.trainerStopGate.state == .confirmed,
               "fallback exhaustion closes only after the actual Stop acknowledgement")

        let missingCadence = SensorHubFTMSHarness()
        missingCadence.configureModes(simulation: true, resistance: false, power: true)
        missingCadence.fixtureCadence = nil
        expect(missingCadence.beginRoadTrainerControl(session: UUID(), confirmedD100: false),
               "SIM can start from fresh trainer telemetry without invented crank cadence")
        missingCadence.acknowledge(.requestControl, indicationFirst: true)
        missingCadence.acknowledge(.startOrResume, indicationFirst: false)
        missingCadence.acknowledge(.setSimulationGrade(0), indicationFirst: true, result: .opcodeNotSupported)
        expect(missingCadence.trainerPendingCommand == .stop && !missingCadence.opcodes.contains(0x05),
               "ERG fallback stays unavailable without fresh actual cadence even when power mode is advertised")

        let running = SensorHubFTMSHarness()
        running.configureModes(simulation: true, resistance: true, power: true)
        let session = UUID(), trainer = running.trainerDeviceID!
        expect(running.beginRoadTrainerControl(session: session, confirmedD100: false), "start running-mode rejection fixture")
        running.acknowledge(.requestControl, indicationFirst: false)
        running.acknowledge(.startOrResume, indicationFirst: true)
        running.acknowledge(.setSimulationGrade(0), indicationFirst: false)
        let generation = running.trainerAuthorizationGeneration
        running.sendRoadTrainerCommand(.setSimulationGrade(1), phase: .running, gear: 4)
        running.acknowledge(.setSimulationGrade(1), indicationFirst: true, result: .invalidParameter)
        expect(running.trainerPendingCommand == .setResistance(1) && !running.roadTrainerActive &&
               running.roadTrainerConfirmedGrade == nil && running.trainerTargetGrade == nil,
               "a rejected running target retires old target evidence and primes the next supported mode")
        running.acknowledge(.setResistance(1), indicationFirst: false)
        expect(running.roadTrainerActive && running.trainerDeviceID == trainer &&
               running.roadTrainerSession == session && running.trainerAuthorizationGeneration == generation &&
               running.roadTrainerConfirmedResistance == 1,
               "running fallback resumes only after its new baseline ACK under the same device, session and control generation")
    }

    static func compatibilityFailuresCannotBypassTerminalControl() {
        for result in [FTMSControlResult.operationFailed, .controlNotPermitted] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: true, resistance: true, power: true)
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: false), "start non-compatibility failure fixture")
            hub.acknowledge(.requestControl, indicationFirst: true)
            hub.acknowledge(.startOrResume, indicationFirst: false)
            hub.acknowledge(.setSimulationGrade(0), indicationFirst: true, result: result)
            expect(!hub.opcodes.contains(0x04) && !hub.opcodes.contains(0x05) && !hub.roadTrainerActive,
                   "operation failure or control denial never becomes a compatibility fallback")
        }

        for terminal in 0..<4 {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: true, resistance: true, power: true)
            let id = hub.trainerDeviceID!
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: false), "start fallback terminal fixture")
            hub.acknowledge(.requestControl, indicationFirst: false)
            hub.acknowledge(.startOrResume, indicationFirst: true)
            if terminal == 0 {
                hub.trainerCommandTimeout?.perform()
            } else {
                if terminal == 1 {
                    hub.manager.allowedDisconnectIDs = [id]
                    hub.forgetDevice(id)
                } else {
                    hub.handleTrainerStatus(terminal == 2 ? .stopped : .paused, deviceID: id)
                }
                hub.acknowledge(.setSimulationGrade(0), indicationFirst: true, result: .opcodeNotSupported)
            }
            let sent = hub.peripherals[id]!.writes.map { $0.first! }
            expect(!sent.contains(0x04) && !sent.contains(0x05) && !hub.roadTrainerActive,
                   "timeout, forgotten device, Stop and Pause suppress a late compatibility fallback")
        }

        for command in [FTMSControlCommand.requestControl, .startOrResume] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: true, resistance: true, power: true)
            expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: false), "start unsupported control fixture")
            if command == .startOrResume { hub.acknowledge(.requestControl, indicationFirst: true) }
            hub.acknowledge(command, indicationFirst: false, result: .opcodeNotSupported)
            expect(!hub.opcodes.contains(0x04) && !hub.opcodes.contains(0x05) && !hub.opcodes.contains(0x11) &&
                   !hub.roadTrainerActive, "unsupported Control or Start never switches load mode")
        }

        for result in [FTMSControlResult.opcodeNotSupported, .invalidParameter] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: true, resistance: true, power: true)
            let session = UUID(), id = hub.trainerDeviceID!
            expect(hub.beginRoadTrainerControl(session: session, confirmedD100: false), "start rejected Stop fixture")
            hub.acknowledge(.requestControl, indicationFirst: false)
            hub.acknowledge(.startOrResume, indicationFirst: true)
            hub.acknowledge(.setSimulationGrade(0), indicationFirst: false)
            hub.stopRoadTrainerControl(session: session)
            hub.acknowledge(.stop, indicationFirst: true, result: result)
            expect(hub.trainerStopGate.state == .manualRequired && hub.trainerRecovery.owner == id &&
                   !hub.roadTrainerActive && !hub.opcodes.contains(0x04) && !hub.opcodes.contains(0x05),
                   "unsupported or rejected Stop retains unresolved recovery and never changes control mode")
        }
    }

    func configurePowerRange(_ range: FTMSValueRange) {
        trainerPowerRange = range
        ftmsPowerRanges[trainerDeviceID!] = range
    }

    static func positiveERGFloorUsesActualAdvertisedBaseline() {
        let ranges: [(FTMSValueRange, Int)] = [
            (.init(minimum: 25, maximum: 600, increment: 1), 25),
            (.init(minimum: -5, maximum: 995, increment: 10), 5),
            (.init(minimum: 25, maximum: 625, increment: 25), 25),
        ]
        for (range, minimum) in ranges {
            for indicationFirst in [false, true] {
                let hub = SensorHubFTMSHarness()
                hub.configureModes(simulation: false, resistance: false, power: true)
                hub.configurePowerRange(range)
                expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: false),
                       "fresh actual pedaling permits the advertised positive or offset ERG baseline")
                hub.acknowledge(.requestControl, indicationFirst: indicationFirst)
                expect(hub.trainerPendingCommand == .setPower(minimum) && !hub.roadTrainerActive,
                       "Control ACK primes the first valid nonnegative point on the actual power grid")
                hub.acknowledge(.setPower(minimum), indicationFirst: !indicationFirst)
                hub.acknowledge(.startOrResume, indicationFirst: indicationFirst)
                expect(hub.trainerPendingCommand == .setPower(minimum) && !hub.roadTrainerActive,
                       "Start requires a fresh ACK at the legal positive baseline rather than unsupported zero")
                hub.acknowledge(.setPower(minimum), indicationFirst: !indicationFirst)
                expect(hub.roadTrainerActive && hub.roadTrainerConfirmedPower == minimum &&
                       hub.trainerTargetPower == minimum && hub.opcodes == [0x00, 0x05, 0x07, 0x05],
                       "only the post-Start positive baseline ACK activates ERG")
                let powers = hub.device.writes.filter { $0.first == 0x05 }
                expect(powers.count == 2 && powers.allSatisfy {
                    Array($0) == [0x05, UInt8(minimum & 0xFF), UInt8(minimum >> 8)]
                }, "every baseline wire packet uses the exact legal grid value with no zero substitute")
            }
        }

        for cadence in [nil, 0, 19.9] as [Double?] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: false, resistance: false, power: true)
            hub.configurePowerRange(.init(minimum: 25, maximum: 600, increment: 1))
            hub.fixtureCadence = cadence
            expect(!hub.beginRoadTrainerControl(session: UUID(), confirmedD100: false) && hub.device.writes.isEmpty &&
                   hub.workoutTrainerOwnership.session == nil && !hub.roadTrainerActive,
                   "missing or too-low real cadence cannot start a trainer whose ERG minimum is positive")
        }
    }

    static func positiveERGFloorCoastingStopsWithoutInvalidZero() {
        for stage in 0..<6 {
            for watchdogFirst in [false, true] {
                let hub = SensorHubFTMSHarness()
                hub.configureModes(simulation: false, resistance: false, power: true)
                hub.configurePowerRange(.init(minimum: 25, maximum: 600, increment: 1))
                expect(hub.beginRoadTrainerControl(session: UUID(), confirmedD100: false), "start positive-floor coasting fixture")
                if stage >= 1 { hub.acknowledge(.requestControl, indicationFirst: false) }
                if stage >= 2 { hub.acknowledge(.setPower(25), indicationFirst: true) }
                if stage >= 3 { hub.acknowledge(.startOrResume, indicationFirst: false) }
                if stage >= 4 { hub.acknowledge(.setPower(25), indicationFirst: true) }
                if stage >= 5 { hub.sendRoadTrainerCommand(.setPower(26), phase: .running, gear: 2) }
                let pending = hub.trainerPendingCommand, before = hub.device.writes
                hub.fixtureCadence = 0
                if watchdogFirst || pending == nil {
                    hub.pollRoadTrainer()
                    if pending != nil {
                        expect(hub.device.writes == before && hub.trainerPendingCommand == pending &&
                               hub.workoutTrainerOwnership.terminalRequested,
                               "coasting requests terminal stop while preserving the original in-flight command")
                    }
                }
                if let pending { hub.acknowledge(pending, indicationFirst: true) }
                if !watchdogFirst { hub.pollRoadTrainer() }
                expect(hub.trainerPendingCommand == .stop && hub.device.writes == before + [Data([0x08, 0x01])] &&
                       !hub.roadTrainerActive && hub.workoutTrainerOwnership.terminalRequested,
                       "coasting during control, baseline, Start or running target serializes only Stop, never invalid zero")
                hub.acknowledge(.stop, indicationFirst: false)
                expect(hub.trainerStopGate.state == .confirmed && hub.roadTrainerSession == nil &&
                       hub.workoutTrainerOwnership.session == nil,
                       "positive-floor coasting completes only after the actual matching Stop ACK")
            }
        }
    }

    static func capabilityFallbackHonorsPositiveERGFloor() {
        for cadence in [80.0, 0.0] {
            let hub = SensorHubFTMSHarness()
            hub.configureModes(simulation: true, resistance: false, power: true)
            hub.configurePowerRange(.init(minimum: 25, maximum: 600, increment: 1))
            hub.fixtureCadence = cadence
            let session = UUID(), id = hub.trainerDeviceID!
            expect(hub.beginRoadTrainerControl(session: session, confirmedD100: false),
                   "SIM with fresh telemetry remains available independently of a positive ERG floor")
            hub.acknowledge(.requestControl, indicationFirst: true)
            hub.acknowledge(.startOrResume, indicationFirst: false)
            hub.acknowledge(.setSimulationGrade(0), indicationFirst: true, result: .opcodeNotSupported)
            if cadence >= 20 {
                expect(hub.trainerPendingCommand == .setPower(25) &&
                       hub.opcodes == [0x00, 0x07, 0x11, 0x05] && !hub.roadTrainerActive,
                       "supported positive-floor ERG fallback primes its actual minimum, never zero")
                hub.acknowledge(.setPower(25), indicationFirst: false)
                expect(hub.roadTrainerActive && hub.roadTrainerConfirmedPower == 25 &&
                       hub.roadTrainerSession == session && hub.trainerDeviceID == id,
                       "positive-floor fallback becomes active only after its own ACK on the same trainer")
            } else {
                expect(hub.trainerPendingCommand == .stop && !hub.opcodes.contains(0x05) && !hub.roadTrainerActive,
                       "coasting cannot fall back to a positive ERG floor even if power is advertised")
            }
        }
    }
}

extension SensorHubFTMSHarness {
    static func bootstrapRecoveryAndBoundaries() {
        let failure = NSError(domain: "Fixture.GATT", code: 1)
        let hub = SensorHubFTMSHarness()
        let id = hub.trainerDeviceID!
        hub.beginSensorDiscovery(hub.device)
        expect(hub.device.serviceDiscoveries == 1, "bootstrap begins with one actual service discovery")
        for attempt in 1...3 {
            hub.peripheral(hub.device, didDiscoverServices: failure)
            let task = hub.sensorBootstrapRetryTasks[id]?[.services]
            expect(task != nil, "service failure schedules bounded retry \(attempt)")
            hub.peripheral(hub.device, didDiscoverServices: failure)
            expect(hub.sensorBootstrapRetryTasks[id]?.count == 1, "duplicate error cannot stack discovery timers")
            task?.perform()
            expect(hub.device.serviceDiscoveries == attempt + 1, "retry performs exactly one service read")
        }
        hub.peripheral(hub.device, didDiscoverServices: failure)
        expect(hub.sensorBootstrapRetryTasks[id]?[.services] == nil, "service retry stops after three attempts")
        expect(hub.status.contains("drei"), "retry exhaustion has a visible diagnosis")
        expect(hub.manager.cancelledConnections.isEmpty && hub.opcodes.isEmpty,
               "failed bootstrap does not disconnect or acquire trainer control")
        hub.peripheral(hub.device, didDiscoverServices: nil)
        expect(hub.device.characteristicDiscoveries.count == 1, "successful service callback continues real characteristic discovery")
        let service = hub.device.services!.first!
        let discovery = SensorBootstrapOperation.characteristics(ObjectIdentifier(service))
        hub.peripheral(hub.device, didDiscoverCharacteristicsFor: service, error: failure)
        hub.sensorBootstrapRetryTasks[id]?[discovery]?.perform()
        expect(hub.device.characteristicDiscoveries.count == 2, "characteristic failure retries only the current service")
        hub.peripheral(hub.device, didDiscoverCharacteristicsFor: service, error: nil)
        expect(hub.sensorBootstrapRetryTasks[id]?[discovery] == nil, "valid characteristic discovery clears its pending retry")
        expect(hub.device.reads.contains("2ACC"), "recovered discovery reaches actual feature read")

        let features = service.characteristics!.first { $0.uuid == CBUUID(string: "2ACC") }!
        let read = SensorBootstrapOperation.read(ObjectIdentifier(features))
        let previousCapabilities = hub.trainerCapabilities
        features.value = Data([0, 0])
        expect(hub.handleSensorMetadataRead(hub.device, characteristic: features, error: nil), "metadata handler consumes truncated feature packet")
        expect(hub.trainerCapabilities == previousCapabilities, "truncated metadata cannot replace valid capabilities")
        let previousReads = hub.device.reads.count
        hub.sensorBootstrapRetryTasks[id]?[read]?.perform()
        expect(hub.device.reads.count == previousReads + 1, "truncated metadata triggers one real reread")
        features.value = Data([0, 0, 0, 0, 4, 0, 0, 0])
        expect(hub.handleSensorMetadataRead(hub.device, characteristic: features, error: nil), "valid feature read is consumed")
        expect(hub.trainerCapabilities.resistance && !hub.trainerCapabilities.power,
               "recovery publishes actual decoded feature bits")
        expect(hub.sensorBootstrapRetryTasks[id]?[read] == nil, "only decoded metadata clears retry")
        for uuid in ["2AD5", "2AD6", "2AD8"] {
            let range = CBCharacteristic(uuid, properties: [.read])
            range.service = service
            service.characteristics!.append(range)
            range.value = nil
            expect(hub.handleSensorMetadataRead(hub.device, characteristic: range, error: failure), "range transport error consumed")
            let operation = SensorBootstrapOperation.read(ObjectIdentifier(range))
            hub.sensorBootstrapRetryTasks[id]?[operation]?.perform()
            expect(hub.device.reads.last == uuid, "only failed range is reread")
            range.value = Data([10, 0, 0, 0, 1, 0]) // minimum exceeds maximum
            expect(hub.handleSensorMetadataRead(hub.device, characteristic: range, error: nil), "invalid range decode consumed")
            expect(hub.sensorBootstrapRetryTasks[id]?[operation] != nil, "invalid range keeps bounded recovery")
            range.value = Data([0, 0, 100, 0, 1, 0])
            expect(hub.handleSensorMetadataRead(hub.device, characteristic: range, error: nil), "valid range decoded")
            expect(hub.sensorBootstrapRetryTasks[id]?[operation] == nil, "valid range cancels obsolete reread")
        }
        expect(hub.trainerPowerRange == FTMSValueRange(minimum: 0, maximum: 100, increment: 1), "recovered power range uses watt resolution")
        expect(hub.trainerResistanceRange == FTMSValueRange(minimum: 0, maximum: 10, increment: 0.1), "recovered resistance range uses deci-unit resolution")
        for uuid in ["2ADA", "2AD9", "2A19", "2A24"] {
            let optional = CBCharacteristic(uuid, properties: [.read])
            optional.service = service
            service.characteristics!.append(optional)
            expect(!hub.handleSensorMetadataRead(hub.device, characteristic: optional, error: failure),
                   "event channels and optional metadata are outside retry decoding")
            hub.scheduleSensorBootstrapRetry(hub.device, operation: .read(ObjectIdentifier(optional)), characteristic: optional)
            let count = hub.device.reads.count
            hub.sensorBootstrapRetryTasks[id]?[.read(ObjectIdentifier(optional))]?.perform()
            expect(hub.device.reads.count == count, "retry executor independently refuses event/optional reads")
        }
        expect(hub.opcodes.isEmpty && hub.manager.cancelledConnections.isEmpty,
               "metadata retries never write FTMS control or disconnect functional devices")

        let subscription = SensorHubFTMSHarness()
        let subscriptionID = subscription.trainerDeviceID!
        subscription.beginSensorDiscovery(subscription.device)
        let control = subscription.controlPoint
        control.isNotifying = false
        subscription.peripheral(subscription.device, didUpdateNotificationStateFor: control, error: failure)
        expect(!subscription.trainerTransportReady, "failed indication subscription cannot authorize control")
        subscription.sensorBootstrapRetryTasks[subscriptionID]?[.subscribe(ObjectIdentifier(control))]?.perform()
        expect(subscription.device.notifyRequests == ["2AD9"], "failed subscription retries only current control indications")
        control.isNotifying = true
        subscription.peripheral(subscription.device, didUpdateNotificationStateFor: control, error: nil)
        expect(subscription.trainerTransportReady && subscription.opcodes.isEmpty,
               "recovered indications restore transport without acquiring control")

        let active = SensorHubFTMSHarness()
        active.beginSensorDiscovery(active.device)
        expect(active.beginRoadTrainerControl(session: UUID()), "active ownership fixture begins an explicit handshake")
        let originalWrites = active.opcodes
        active.controlPoint.isNotifying = false
        active.peripheral(active.device, didUpdateNotificationStateFor: active.controlPoint, error: failure)
        let owner = active.trainerRecovery.owner
        active.sensorBootstrapRetryTasks[active.trainerDeviceID!]?[.subscribe(ObjectIdentifier(active.controlPoint))]?.perform()
        active.controlPoint.isNotifying = true
        active.peripheral(active.device, didUpdateNotificationStateFor: active.controlPoint, error: nil)
        expect(active.trainerStopGate.state == .manualRequired && active.trainerRecovery.owner == owner,
               "subscription recovery cannot clear an active-session fault")
        expect(!active.roadTrainerActive && active.opcodes == originalWrites,
               "subscription recovery cannot restart or continue a faulted trainer")

        for boundary in 0..<6 {
            let isolated = SensorHubFTMSHarness()
            let isolatedID = isolated.trainerDeviceID!
            let originalDevice = isolated.device
            isolated.beginSensorDiscovery(originalDevice)
            isolated.peripheral(originalDevice, didDiscoverServices: failure)
            let oldTask = isolated.sensorBootstrapRetryTasks[isolatedID]?[.services]
            let originalCount = originalDevice.serviceDiscoveries
            switch boundary {
            case 0: isolated.foregroundActive = false
            case 1: isolated.forgetPolicy.forget(isolatedID, trainer: false)
            case 2: isolated.desiredConnections.remove(isolatedID); isolated.manuallyExcluded.insert(isolatedID)
            case 3: originalDevice.state = .disconnected
            case 4: isolated.peripherals[isolatedID] = CBPeripheral(isolatedID)
            default: isolated.cancelSensorBootstrap(isolatedID)
            }
            oldTask?.perform()
            expect(originalDevice.serviceDiscoveries == originalCount && originalDevice.writes.isEmpty,
                   "boundary \(boundary) suppresses obsolete retry I/O")
        }
        let suspended = SensorHubFTMSHarness()
        let suspendedID = suspended.trainerDeviceID!
        suspended.beginSensorDiscovery(suspended.device)
        suspended.peripheral(suspended.device, didDiscoverServices: failure)
        let oldTask = suspended.sensorBootstrapRetryTasks[suspendedID]?[.services]
        suspended.foregroundActive = false
        suspended.suspendSensorBootstrapRetries()
        expect(suspended.sensorBootstrapResumeIDs.contains(suspendedID), "unfinished discovery is remembered for foreground")
        suspended.foregroundActive = true
        suspended.resumeSensorBootstrapRetries()
        let resumedCount = suspended.device.serviceDiscoveries
        oldTask?.perform()
        expect(resumedCount == 2 && suspended.device.serviceDiscoveries == resumedCount,
               "foreground creates fresh discovery generation and rejects old timer")
        expect(suspended.opcodes.isEmpty, "foreground discovery cannot acquire FTMS control")

        var policy = SensorBootstrapRetryPolicy()
        let first = policy.retry(.services)!
        policy.succeeded(.services)
        let second = policy.retry(.services)!
        expect(first != second && !policy.claim(first), "old successful-operation ticket cannot claim new retry with same attempt")
        expect(policy.claim(second) && !policy.claim(second), "current retry ticket is consumed exactly once")
        let staleMetadata = CBCharacteristic("2ACC", properties: [.read])
        staleMetadata.service = service
        staleMetadata.value = Data([0, 0, 0, 0, 0, 0, 0, 0])
        expect(hub.handleSensorMetadataRead(hub.device, characteristic: staleMetadata, error: nil), "stale metadata object ignored")
        expect(hub.trainerCapabilities.resistance, "stale metadata cannot replace decoded current capabilities")
    }
    static func modelLimitsUseActualWireAndOwnership() throws {
        let offsetPower = FTMSValueRange(minimum: 52, maximum: 1000, increment: 13)
        for indicationFirst in [false, true] {
            let manual = SensorHubFTMSHarness()
            let id = manual.trainerDeviceID!
            manual.trainerHasControl = true
            manual.ftmsPowerRanges[id] = offsetPower
            manual.trainerPowerRange = offsetPower
            let allowed = manual.trainerPowerControlRange!
            expect(allowed == FTMSValueRange(minimum: 52, maximum: 598, increment: 13),
                   "D100 UI range keeps the advertised 52+n*13 grid below 600 W")
            let displayTarget = try TrainerTargetLimitPolicy.target(900, range: allowed)
            manual.setTrainerPower(Int(displayTarget))
            expect(manual.device.writes == [Data([0x05, 0x56, 0x02])] &&
                   manual.trainerPendingCommand == .setPower(598),
                   "displayed manual target, actual wire and pending ACK target are all 598 W")
            expect(manual.trainerTargetPower == nil, "normalized target is not confirmed before both ACKs")
            manual.acknowledge(.setPower(598), indicationFirst: indicationFirst)
            expect(manual.trainerTargetPower == Int(displayTarget), "manual confirmation equals the shown wire-grid target")
            manual.setTrainerPower(900)
            expect(manual.trainerPendingCommand == .setPower(598),
                   "common transport also limits a direct manual API request outside the UI range")
            manual.acknowledge(.setPower(598), indicationFirst: !indicationFirst)

            let workout = SensorHubFTMSHarness()
            let workoutID = workout.trainerDeviceID!
            workout.trainerHasControl = true
            workout.trainerIsRunning = true
            workout.ftmsPowerRanges[workoutID] = offsetPower
            workout.trainerPowerRange = offsetPower
            let session = UUID()
            let authorization = workout.currentWorkoutTrainerAuthorization!
            expect(workout.requestWorkoutPower(session: session, authorization: authorization, step: 0, requested: 900),
                   "workout accepts its normalized legal target")
            expect(workout.workoutTrainerOwnership.pending?.target.watts == 598 &&
                   workout.workoutTrainerOwnership.pending?.token == workout.trainerPendingToken &&
                   workout.trainerPendingCommand == .setPower(598),
                   "workout ownership is bound to the exact normalized outgoing command")
            workout.acknowledge(.setPower(598), indicationFirst: indicationFirst)
            expect(workout.workoutTrainerOwnership.confirmed?.watts == 598 && workout.trainerTargetPower == 598,
                   "workout confirmation and trainer target agree after either ACK order")
            let count = workout.device.writes.count
            expect(!workout.requestWorkoutPower(session: session, authorization: authorization, step: 0, requested: 999) &&
                   workout.device.writes.count == count,
                   "the same bounded workout step is not resent for a different over-limit request")
        }

        let inclination = SensorHubFTMSHarness(simulation: false)
        let inclineID = inclination.trainerDeviceID!
        inclination.trainerHasControl = true
        inclination.trainerCapabilities.inclination = true
        inclination.ftmsCapabilities[inclineID] = inclination.trainerCapabilities
        let coarse = FTMSValueRange(minimum: 0, maximum: 12, increment: 4)
        inclination.ftmsInclinationRanges[inclineID] = coarse
        inclination.trainerInclinationRange = coarse
        expect(inclination.trainerGradeControlRange == FTMSValueRange(minimum: 0, maximum: 4, increment: 4),
               "D100 inclination UI ends at the last legal step, not at an invented 6% grid point")
        inclination.setTrainerGrade(6)
        expect(inclination.device.writes == [Data([0x03, 0x28, 0x00])] &&
               inclination.trainerPendingCommand == .setInclination(4),
               "6% on a 4% grid cannot quantize upward to an illegal 8% D100 command")
        inclination.acknowledge(.setInclination(4), indicationFirst: true)
        expect(inclination.trainerTargetGrade == 4, "inclination ACK confirms 4%, not the original 6% request")

        let simulation = SensorHubFTMSHarness()
        simulation.trainerHasControl = true
        expect(simulation.trainerGradeControlRange == FTMSValueRange(minimum: 0, maximum: 6, increment: 0.5),
               "D100 simulation UI exposes only 0...6%")
        simulation.setTrainerGrade(8)
        expect(simulation.trainerPendingCommand == .setSimulationGrade(6), "manual SIM request respects 6% limit")
        simulation.acknowledge(.setSimulationGrade(6), indicationFirst: false)
        simulation.setTrainerGrade(-5)
        expect(simulation.trainerPendingCommand == .setSimulationGrade(0), "negative D100 SIM request becomes neutral grade")
        simulation.acknowledge(.setSimulationGrade(0), indicationFirst: true)

        let negativeOrigin = SensorHubFTMSHarness()
        negativeOrigin.trainerHasControl = true
        negativeOrigin.ftmsPowerRanges[negativeOrigin.trainerDeviceID!] =
            FTMSValueRange(minimum: -49, maximum: 1000, increment: 13)
        expect(negativeOrigin.trainerPowerControlRange == FTMSValueRange(minimum: 3, maximum: 588, increment: 13),
               "clipping a negative origin advances whole steps instead of shifting the device grid to zero")
        negativeOrigin.setTrainerPower(0)
        expect(negativeOrigin.trainerPendingCommand == .setPower(3), "lowest nonnegative actual power step remains 3 W")

        let impossible = SensorHubFTMSHarness()
        impossible.trainerHasControl = true
        impossible.trainerIsRunning = true
        impossible.ftmsPowerRanges[impossible.trainerDeviceID!] =
            FTMSValueRange(minimum: 601, maximum: 1000, increment: 1)
        expect(impossible.trainerPowerControlRange == nil, "no invented range when all advertised targets exceed 600 W")
        impossible.setTrainerPower(700)
        expect(impossible.device.writes.isEmpty && impossible.trainerPendingToken == nil,
               "no common-transport write outside the model/device intersection")
        expect(!impossible.requestWorkoutPower(session: UUID(), authorization: impossible.currentWorkoutTrainerAuthorization!,
                                              step: 0, requested: 700) && impossible.workoutTrainerOwnership.session == nil,
               "an impossible workout target never acquires ownership")

        let generic = SensorHubFTMSHarness()
        generic.records[generic.trainerDeviceID!]?.model = "Generic FTMS trainer"
        generic.trainerHasControl = true
        expect(generic.trainerPowerControlRange?.maximum == 1000 &&
               generic.trainerGradeControlRange == FTMSValueRange(minimum: -10, maximum: 15, increment: 0.5),
               "unknown model retains the existing generic power and simulation bounds")
        generic.setTrainerPower(900)
        expect(generic.trainerPendingCommand == .setPower(900), "unknown trainer is not assigned the D100 power ceiling")
        generic.acknowledge(.setPower(900), indicationFirst: false)
        generic.setTrainerGrade(-5)
        expect(generic.trainerPendingCommand == .setSimulationGrade(-5), "generic simulation retains its existing signed range")

        let stopped = SensorHubFTMSHarness()
        stopped.trainerHasControl = true
        stopped.trainerStopGate.requireManualStop()
        stopped.setTrainerPower(900)
        expect(stopped.device.writes.isEmpty && stopped.trainerStopGate.state == .manualRequired,
               "model normalization cannot bypass the existing manual-stop gate")
    }
}

@main
private enum SensorHubFTMSHarnessMain {
    static func main() throws {
        SensorHubFTMSHarness.normalStartupSequences()
        print("SensorHubFTMSHarness: all 8 normal Start/ACK/write orderings passed")
        SensorHubFTMSHarness.terminalStatusWhilePending()
        SensorHubFTMSHarness.hardFailureAndForeignCallbacks()
        SensorHubFTMSHarness.statusIngressAndDiscovery()
        SensorHubFTMSHarness.failedTerminalControlAndTimeout()
        let originalAssertions = SensorHubFTMSHarness.assertions
        SensorHubFTMSHarness.expect(originalAssertions == 516, "all 516 existing adapter assertions are preserved")
        SensorHubFTMSHarness.forgettingWhileProcedurePending()
        SensorHubFTMSHarness.forgettingFailureKeepsRecovery()
        try SensorHubFTMSHarness.forgettingWithoutActiveControl()
        SensorHubFTMSHarness.forgettingOfflineProfileTrainer()
        let originalWithForgetAssertions = SensorHubFTMSHarness.assertions
        SensorHubFTMSHarness.expect(originalWithForgetAssertions == 965, "all 965 existing adapter assertions are preserved")
        SensorHubFTMSHarness.genericTrainerCapabilitiesAndResistanceStartup()
        SensorHubFTMSHarness.capabilityFallbackStaysWithTheSameTrainer()
        SensorHubFTMSHarness.compatibilityFailuresCannotBypassTerminalControl()
        let compatibilityAssertions = SensorHubFTMSHarness.assertions
        SensorHubFTMSHarness.expect(compatibilityAssertions == 1233, "all 1233 existing adapter assertions are preserved")
        SensorHubFTMSHarness.positiveERGFloorUsesActualAdvertisedBaseline()
        SensorHubFTMSHarness.positiveERGFloorCoastingStopsWithoutInvalidZero()
        SensorHubFTMSHarness.capabilityFallbackHonorsPositiveERGFloor()
        SensorHubFTMSHarness.bootstrapRecoveryAndBoundaries()
        try SensorHubFTMSHarness.modelLimitsUseActualWireAndOwnership()
        SensorHubFTMSHarness.proAccessEnforcedAtActualCommandBoundary()
        try SensorHubFTMSHarness.persistentRecoveryUsesActualCommandBoundary()
        print("SensorHubFTMSHarness: \(SensorHubFTMSHarness.assertions) assertions passed against extracted production adapter methods")
    }
}
