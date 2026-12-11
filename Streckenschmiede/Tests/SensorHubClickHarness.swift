import Foundation

// Test-only transport objects record subscriptions/writes. Production lifecycle,
// callback filtering, decoder, edge tracker and reconnect gate run unchanged.
private struct CBUUID: Equatable {
    let uuidString: String
    init(string: String) { uuidString = string.uppercased() }
}
private enum FixtureRadioState { case poweredOn, poweredOff }
private enum FixturePeripheralState { case connected, connecting, disconnected }
private enum FixtureWriteType { case withResponse, withoutResponse }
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
    var isNotifying = false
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
    var delegate: AnyObject?
    var canSendWriteWithoutResponse = true
    var writes: [Data] = []
    var notifyRequests: [String] = []
    var serviceDiscoveryRequests = 0
    var characteristicDiscoveryRequests: [String] = []
    init(_ id: UUID) { identifier = id }
    func maximumWriteValueLength(for type: FixtureWriteType) -> Int { 512 }
    func writeValue(_ data: Data, for characteristic: CBCharacteristic, type: FixtureWriteType) {
        precondition(characteristic.uuid.uuidString == ClickGATT.write.uppercased(), "Click test entered trainer writes")
        precondition(data == ClickGATT.initialize || data == ClickGATT.readDeviceInfo, "Unknown Click payload")
        writes.append(data)
    }
    func setNotifyValue(_ value: Bool, for characteristic: CBCharacteristic) {
        precondition(value, "Fixture only expects notification subscriptions")
        notifyRequests.append(characteristic.uuid.uuidString)
    }
    func readValue(for characteristic: CBCharacteristic) { }
    func discoverServices(_ serviceUUIDs: [CBUUID]?) { serviceDiscoveryRequests += 1 }
    func discoverCharacteristics(_ characteristicUUIDs: [CBUUID]?, for service: CBService) {
        characteristicDiscoveryRequests.append(service.uuid.uuidString)
    }
}
private final class CBCentralManager {
    var state = FixtureRadioState.poweredOn
    var cancelledConnections: [UUID] = []
    func cancelPeripheralConnection(_ peripheral: CBPeripheral) {
        // Model the asynchronous request, never invent a disconnect callback.
        cancelledConnections.append(peripheral.identifier)
    }
}
private struct FixtureRecord {
    var services = ["Click V2"]
    var isClick = true
    var canControlFTMS = false
    var connectionState = "Verbunden"
    var manufacturer: String?
    var model: String?
    var firmware: String?
    var hardware: String?
    var heartRateBpm: Int?
    var cadenceRpm: Double?
    var powerWatts: Int?
    var pedalBalancePercent: Double?
    var speedKmh: Double?
    var temperatureCelsius: Double?
    var batteryPercent: Int?
    var totalEnergyKcal: Int?
    var clickLastButton: String?
    var clickIssue: String?
    var clickSide: String?
}
private final class FixtureInvalidationSubject {
    var sends = 0
    func send(_ value: Void) { sends += 1 }
}
private final class FixtureClickSubject {
    var values: [IndoorClickInput] = []
    func send(_ value: IndoorClickInput) { values.append(value) }
    var downEvents: [ClickButtonEvent] { values.flatMap(\.events).filter { $0.phase == .down } }
}

// INSERT_VERBATIM_INPUT_TYPE

private final class SensorHubClickHarness {
    var manager: CBCentralManager! = CBCentralManager()
    var peripherals: [UUID: CBPeripheral] = [:]
    var records: [UUID: FixtureRecord] = [:]
    var desiredConnections: Set<UUID> = []
    var rememberedIDs: [UUID] = []
    var manuallyExcluded: Set<UUID> = []
    var bikeBindings: [UUID: Bool]?
    var forgetPolicy = SensorForgetPolicy()
    var pendingForgottenTrainerID: UUID?
    var status = ""
    var clickStatus = ""
    var foregroundActive = true
    var manualScanActive = false
    var reconnectTimer: DispatchSourceTimer?
    var nextAutoAttempt: [UUID: Date] = [:]
    var clickSessions: [UUID: ClickSessionMachine] = [:]
    var clickRegistry = ClickControllerRegistry()
    var clickSuggestedSides: [UUID: ClickControllerSide] = [:]
    var clickTrackers: [UUID: ClickButtonTracker] = [:]
    var clickPacketRecovery = ClickPacketRecoveryPolicy()
    var clickReceptionDiagnostics: [UUID: ClickReceptionDiagnostics] = [:]
    var clickReconnectInputGates: [UUID: ClickReconnectInputGate] = [:]
    var clickReconnectPolicies: [UUID: ClickReconnectPolicy] = [:]
    var clickWriteCharacteristics: [UUID: CBCharacteristic] = [:]
    var clickSubscribedUUIDs: [UUID: Set<String>] = [:]
    var clickWriteQueues: [UUID: [Data]] = [:]
    var clickDeadlines: [UUID: DispatchWorkItem] = [:]
    var clickReconnectTasks: [UUID: DispatchWorkItem] = [:]
    var clickInputSessions: [UUID: UUID] = [:]
    var indoorClickInputs = FixtureClickSubject()
    var indoorClickInvalidations = FixtureInvalidationSubject()
    static let clickServices = [CBUUID(string: ClickGATT.service), CBUUID(string: ClickGATT.legacyService)]
    static let clickNotificationUUIDs = Set([ClickGATT.notify.uppercased(), ClickGATT.indicate.uppercased()])
    static let supportedServices = [CBUUID(string: "1826")]
    var sensorBootstrapRetryPolicies: [UUID: SensorBootstrapRetryPolicy] = [:]
    var sensorBootstrapRetryTasks: [UUID: [SensorBootstrapOperation: DispatchWorkItem]] = [:]
    var sensorBootstrapResumeIDs: Set<UUID> = []

    // Unrelated sensor/control fields are present solely so entire unchanged
    // callbacks compile. Their consumers below fail if this Click test enters
    // an unrelated measurement or trainer decision path.
    var trainerDeviceID: UUID?
    var trainerHasControl = false
    var trainerIsRunning = false
    var trainerAuthorizationGeneration = UUID()
    var trainerPendingCommand: FTMSControlCommand?
    var trainerDeferredResponse: FTMSControlResponse?
    var trainerWriteConfirmed = false
    var trainerQuarantinedIDs: Set<UUID> = []
    var ftmsControlPoints: [UUID: CBCharacteristic] = [:]
    var ftmsStatusCharacteristics: [UUID: CBCharacteristic] = [:]
    var ftmsIndicationGates: [UUID: FTMSIndicationGate] = [:]
    var ftmsCapabilities: [UUID: FTMSTargetCapabilities] = [:]
    var ftmsResistanceRanges: [UUID: FTMSValueRange] = [:]
    var ftmsInclinationRanges: [UUID: FTMSValueRange] = [:]
    var ftmsPowerRanges: [UUID: FTMSValueRange] = [:]
    var revolutionStates: [UUID: Bool] = [:]
    var roadCrankEvidence: [UUID: Bool] = [:]
    var bluetoothHeartRateReadings: [UUID: Bool] = [:]
    var metricUpdateTimes: [SensorMetricKind: [UUID: Date]] = [:]
    var metricReceiveUptimes: [SensorMetricKind: [UUID: TimeInterval]] = [:]
    var resistanceLevel: Double?
    var resistanceSource: UUID?
    var fixtureReconnectIDs: [UUID] = []
    func publishDevices() { }
    func updateClickSnapshot(_ id: UUID) { }
    func refreshHeartRate() { }
    func clearLiveValues(from id: UUID) { }
    func clearTrainerProcedure() { }
    func clearTrainerSelection(deviceID: UUID) { precondition(trainerDeviceID == nil) }
    func invalidateRoadFeedbackConnection(_ id: UUID) { }
    func scheduleClickReconnect(_ peripheral: CBPeripheral) { fixtureReconnectIDs.append(peripheral.identifier) }
    func retrySensor(_ peripheral: CBPeripheral) { preconditionFailure("Click test entered sensor reconnect") }
    func finishForgettingDevice(_ id: UUID) { }
    func updateConnectionState(for peripheral: CBPeripheral) {
        records[peripheral.identifier]?.connectionState = peripheral.state == .connected ? "Verbunden" : "Getrennt"
    }
    func scheduleClickDeadline(_ peripheral: CBPeripheral, seconds: TimeInterval, message: String) { }
    func displayName(for peripheral: CBPeripheral) -> String { "Fixture Click" }
    func clickButtonName(_ button: ClickButton) -> String { "\(button.rawValue)" }
    func clickPhaseName(_ phase: ClickButtonPhase) -> String { phase.rawValue }
    func decodedString(_ data: Data) -> String? { String(data: data, encoding: .utf8) }
    func acceptBluetoothHeartRate(_ value: Int, contactDetected: Bool?, deviceID: UUID, receivedAt: Date) {
        preconditionFailure("Click test entered heart-rate parsing")
    }
    func updateRevolutions(_ value: RevolutionMeasurement, profile: BikeRevolutionProfile, deviceID: UUID, receivedAt: Date) {
        preconditionFailure("Click test entered revolution parsing")
    }
    func markUpdated(_ metric: SensorMetricKind, deviceID: UUID, at date: Date) { preconditionFailure("Unexpected sensor data") }
    func recalculate(_ metric: SensorMetricKind) { preconditionFailure("Unexpected sensor data") }
    func publishTrainerMetadata(for id: UUID) { preconditionFailure("Unexpected trainer metadata") }
    func receiveTrainerStatus(_ data: Data, peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        preconditionFailure("Unexpected trainer status")
    }
    func handleTrainerResponse(_ response: FTMSControlResponse, deviceID: UUID) { preconditionFailure("Unexpected trainer response") }
    func isCurrentFTMSCallback(_ peripheral: CBPeripheral, _ characteristic: CBCharacteristic) -> Bool { false }
    func readyFTMSControlPoint(_ id: UUID) -> CBCharacteristic? { nil }
    func loseTrainerControl(_ message: String) { preconditionFailure("Unexpected trainer control loss") }
    func failTrainerCommand(_ message: String) { preconditionFailure("Unexpected trainer write failure") }
    func recordTrainerProtocol(_ message: String) { preconditionFailure("Unexpected trainer protocol") }
    func reconcileTrainerSelection() { }

    deinit {
        for tasks in sensorBootstrapRetryTasks.values { tasks.values.forEach { $0.cancel() } }
        clickDeadlines.values.forEach { $0.cancel() }
        clickReconnectTasks.values.forEach { $0.cancel() }
    }

    // INSERT_VERBATIM_PRODUCTION_MEMBERS
}

extension SensorHubClickHarness {
    static var assertions = 0
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        guard condition() else {
            FileHandle.standardError.write(Data("SensorHubClickHarness FAILED after \(assertions) assertions: \(message)\n".utf8))
            exit(1)
        }
    }

    struct Channel {
        let peripheral: CBPeripheral
        let service: CBService
        let notify: CBCharacteristic
        let indicate: CBCharacteristic
        let write: CBCharacteristic
    }

    func install(_ id: UUID = UUID(), side: ClickControllerSide = .left) -> Channel {
        let device = CBPeripheral(id)
        let service = CBService(ClickGATT.service)
        let notify = CBCharacteristic(ClickGATT.notify, properties: [.notify])
        let indicate = CBCharacteristic(ClickGATT.indicate, properties: [.indicate])
        let write = CBCharacteristic(ClickGATT.write, properties: [.write])
        service.characteristics = [notify, indicate, write]
        for characteristic in service.characteristics! { characteristic.service = service }
        device.services = [service]
        peripherals[id] = device
        records[id] = FixtureRecord()
        desiredConnections.insert(id)
        clickSuggestedSides[id] = side
        let channel = Channel(peripheral: device, service: service, notify: notify, indicate: indicate, write: write)
        discover(channel)
        return channel
    }

    func discover(_ channel: Channel) {
        prepareConnectedClickDiscovery(channel.peripheral, newConnection: true)
        peripheral(channel.peripheral, didDiscoverCharacteristicsFor: channel.service, error: nil)
        for characteristic in [channel.notify, channel.indicate] {
            characteristic.isNotifying = true
            peripheral(channel.peripheral, didUpdateNotificationStateFor: characteristic, error: nil)
        }
        Self.expect(clickSessions[channel.peripheral.identifier]?.phase == .awaitingInput,
                    "actual discovery/subscription sends RideOn and awaits its response")
        Self.expect(channel.peripheral.writes.contains(ClickGATT.initialize), "actual adapter wrote documented RideOn")
        receive(ClickGATT.initialize, channel: channel, characteristic: channel.indicate)
        Self.expect(clickSessions[channel.peripheral.identifier]?.phase == .receiving,
                    "actual current response enables Click input")
    }

    func receive(_ data: Data, channel: Channel, characteristic: CBCharacteristic? = nil) {
        let characteristic = characteristic ?? channel.notify
        characteristic.value = data
        peripheral(channel.peripheral, didUpdateValueFor: characteristic, error: nil)
    }

    static func frame(_ pressed: Set<ClickButton>) -> Data {
        var bitmap = UInt32.max
        for button in pressed { bitmap &= ~button.rawValue }
        var bytes: [UInt8] = [0x23, 0x08]
        repeat {
            var byte = UInt8(bitmap & 0x7f)
            bitmap >>= 7
            if bitmap > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while bitmap > 0
        return Data(bytes)
    }

    static func heldKeysSurviveTransportReset() {
        for origin in ["disconnect", "radio loss", "new discovery"] {
            let hub = SensorHubClickHarness()
            var channel = hub.install()
            let id = channel.peripheral.identifier
            hub.receive(frame([.minus]), channel: channel)
            expect(hub.indoorClickInputs.downEvents.map(\.button) == [.minus], "first physical key is accepted")
            if origin == "disconnect" {
                channel.peripheral.state = .disconnected
                hub.centralManager(hub.manager, didDisconnectPeripheral: channel.peripheral, error: nil)
                expect(hub.fixtureReconnectIDs == [id], "actual disconnect requests only this known Click")
                channel = hub.install(id)
            } else if origin == "radio loss" {
                hub.manager.state = .poweredOff
                hub.invalidateBluetoothTransport()
                expect(hub.peripherals.isEmpty, "radio loss removes stale transport objects")
                hub.manager.state = .poweredOn
                channel = hub.install(id)
            } else {
                hub.discover(channel)
            }
            let before = hub.indoorClickInputs.downEvents.count
            hub.receive(frame([.minus]), channel: channel)
            expect(hub.indoorClickInputs.downEvents.count == before,
                    "\(origin): a known held key must not become a fresh down edge after reconnect")
            expect(hub.indoorClickInputs.values.last?.pressed.isEmpty == true,
                    "\(origin): still-held input cannot restart continuous shifting")
            hub.receive(frame([.minus, .left]), channel: channel)
            expect(hub.indoorClickInputs.downEvents.last?.button == .left,
                    "\(origin): a different fresh button remains usable")
            hub.receive(frame([]), channel: channel)
            hub.receive(frame([.minus]), channel: channel)
            expect(hub.indoorClickInputs.downEvents.last?.button == .minus &&
                   hub.indoorClickInputs.downEvents.count == before + 2,
                    "\(origin): after real release the held key becomes usable exactly once")
        }
    }

    static func staleChannelsCannotChangeLiveSession() {
        let hub = SensorHubClickHarness()
        let current = hub.install()
        let oldNotify = CBCharacteristic(ClickGATT.notify, properties: [.notify])
        oldNotify.isNotifying = true
        oldNotify.service = current.service
        let oldWrite = CBCharacteristic(ClickGATT.write, properties: [.write])
        oldWrite.service = current.service
        // Same peripheral and UUID, but superseded characteristic instances.
        let before = hub.indoorClickInputs.values.count
        let invalidations = hub.indoorClickInvalidations.sends
        let packets = hub.clickReceptionDiagnostics[current.peripheral.identifier]?.packetCount
        hub.receive(frame([.minus]), channel: current, characteristic: oldNotify)
        hub.receive(Data([0x23]), channel: current, characteristic: oldNotify)
        hub.receive(Data([0xFE]), channel: current, characteristic: oldNotify)
        hub.peripheral(current.peripheral, didWriteValueFor: oldWrite,
                       error: NSError(domain: "fixture", code: 1))
        expect(hub.indoorClickInputs.values.count == before, "obsolete characteristic cannot dispatch a button")
        expect(hub.indoorClickInvalidations.sends == invalidations, "obsolete data/write errors cannot invalidate live input")
        expect(hub.clickReceptionDiagnostics[current.peripheral.identifier]?.packetCount == packets,
               "obsolete packet does not pollute current connection diagnostics")
        expect(hub.clickSessions[current.peripheral.identifier]?.phase == .receiving && hub.manager.cancelledConnections.isEmpty,
               "obsolete callback cannot fail/disconnect current live session")

        let oldService = CBService(ClickGATT.service)
        let orphan = CBCharacteristic(ClickGATT.indicate, properties: [.indicate])
        orphan.isNotifying = true
        orphan.service = oldService
        oldService.characteristics = [orphan]
        hub.receive(Data([0xFE]), channel: current, characteristic: orphan)
        expect(hub.clickSessions[current.peripheral.identifier]?.phase == .receiving,
               "a detached service cannot stop the current session")

        current.notify.isNotifying = false
        hub.receive(frame([.minus]), channel: current)
        expect(hub.indoorClickInputs.values.count == before, "inactive notification channel cannot produce live button input")
        current.notify.isNotifying = true
        hub.receive(frame([.minus]), channel: current)
        expect(hub.indoorClickInputs.downEvents.map(\.button) == [.minus], "fresh current button remains functional")
        hub.peripheral(current.peripheral, didWriteValueFor: current.write,
                       error: NSError(domain: "fixture", code: 2))
        expect(hub.clickSessions[current.peripheral.identifier]?.phase == .attention &&
               hub.manager.cancelledConnections == [current.peripheral.identifier],
               "actual current write failure still invalidates and disconnects its controller")
    }

    static func independentControllerAndForgottenDevice() {
        let hub = SensorHubClickHarness()
        let left = hub.install()
        let right = hub.install(side: .right)
        hub.receive(frame([.minus]), channel: left)
        left.peripheral.state = .disconnected
        hub.centralManager(hub.manager, didDisconnectPeripheral: left.peripheral, error: nil)
        hub.receive(frame([.plus]), channel: right)
        expect(hub.indoorClickInputs.downEvents.last?.button == .plus, "left reconnect gate cannot block a fresh right press")
        hub.forgetPolicy.forget(right.peripheral.identifier, trainer: false)
        let before = hub.indoorClickInputs.values.count
        hub.receive(frame([.a]), channel: right)
        expect(hub.indoorClickInputs.values.count == before, "forgotten controller cannot dispatch late input")
    }

    static func run() {
        heldKeysSurviveTransportReset()
        staleChannelsCannotChangeLiveSession()
        independentControllerAndForgottenDevice()
        print("SensorHubClickHarness: \(assertions) assertions passed")
    }
}

@main
enum SensorHubClickHarnessMain {
    static func main() { SensorHubClickHarness.run() }
}
