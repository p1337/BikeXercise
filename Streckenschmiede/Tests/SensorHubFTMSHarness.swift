import Foundation

// Test-only radio objects. They record I/O; no FTMS command/status decision is
// implemented here. The script inserts the actual adapter methods below.
private struct CBUUID: Equatable {
    let uuidString: String
    init(string: String) { uuidString = string.uppercased() }
}
private enum FixtureRadioState { case poweredOn, poweredOff }
private enum FixturePeripheralState { case connected, disconnected }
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
    var reads: [String] = []
    var notifyRequests: [String] = []
    init(_ id: UUID) { identifier = id }
    func writeValue(_ data: Data, for characteristic: CBCharacteristic, type: FixtureWriteType) {
        precondition(characteristic.uuid.uuidString == "2AD9", "fixture only permits FTMS writes")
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
    func cancelPeripheralConnection(_ peripheral: CBPeripheral) {
        preconditionFailure("Unexpected real-disconnect boundary in FTMS sequence fixture")
    }
}
private struct FixtureRecord {
    var model: String? = "D100"
    var isClick = false
    var canControlFTMS = true
}

private final class SensorHubFTMSHarness {
    var trainerDeviceID: UUID?
    var trainerHasControl = false
    var trainerIsRunning = false
    var trainerCommandInFlight = false
    var trainerControlStatus = ""
    var status = ""
    var trainerProtocolDiagnostics: [String] = []
    var trainerProtocolSequence = 0
    var trainerCapabilities = FTMSTargetCapabilities()
    var trainerPowerRange: FTMSValueRange?
    var trainerTargetResistance: Double?
    var trainerTargetPower: Int?
    var trainerTargetGrade: Double?
    var trainerStopGate = TrainerStopGate()
    var trainerRecovery = TrainerRecoveryGate()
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
    var roadTrainerConfirmedGear: Int?
    var foregroundActive = true
    var cadenceSource: UUID?
    var powerSource: UUID?
    var fixtureTelemetryAvailable = true
    var fixtureCadence: Double? = 80
    var fixturePower: Int? = 100
    var clickSessions: [UUID: ClickSessionMachine] = [:]
    var clickWriteCharacteristics: [UUID: CBCharacteristic] = [:]
    static let clickServices = [CBUUID(string: ClickGATT.service), CBUUID(string: ClickGATT.legacyService)]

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
    func isTrainer(_ id: UUID) -> Bool { records[id] != nil }
    func maybeInitializeClick(_ peripheral: CBPeripheral) {
        preconditionFailure("FTMS discovery must not initialize a Click")
    }
    func publishDevices() { } // UI publication is outside the protocol sequence.

    init(simulation: Bool = true) {
        let id = UUID()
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
}

@main
private enum SensorHubFTMSHarnessMain {
    static func main() {
        SensorHubFTMSHarness.normalStartupSequences()
        print("SensorHubFTMSHarness: all 8 normal Start/ACK/write orderings passed")
        SensorHubFTMSHarness.terminalStatusWhilePending()
        SensorHubFTMSHarness.hardFailureAndForeignCallbacks()
        SensorHubFTMSHarness.statusIngressAndDiscovery()
        SensorHubFTMSHarness.failedTerminalControlAndTimeout()
        print("SensorHubFTMSHarness: \(SensorHubFTMSHarness.assertions) assertions passed against extracted production adapter methods")
    }
}
