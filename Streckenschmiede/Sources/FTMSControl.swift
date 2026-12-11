import Foundation

enum FTMSControlError: Error, Equatable {
    case truncated
    case invalidPacket
    case unsupported
    case rangeUnavailable
    case outOfRange
}

struct FTMSTargetCapabilities: Equatable {
    var inclination = false
    var resistance = false
    var power = false
    var indoorBikeSimulation = false
}

struct FTMSValueRange: Equatable {
    let minimum: Double
    let maximum: Double
    let increment: Double

    func quantized(_ value: Double) throws -> Double {
        guard value.isFinite, minimum.isFinite, maximum.isFinite, increment.isFinite,
              increment >= 0, minimum <= maximum,
              value >= minimum - 0.000_001,
              value <= maximum + 0.000_001 else {
            throw FTMSControlError.outOfRange
        }
        guard increment > 0 else { return min(max(value, minimum), maximum) }
        let count = (maximum - minimum) / increment
        guard count.isFinite else { throw FTMSControlError.outOfRange }
        let maxStep = floor(count + 1e-9)
        let steps = min(max(((value - minimum) / increment).rounded(), 0), maxStep)
        let result = minimum + steps * increment
        guard result.isFinite, result <= maximum + 1e-9 else { throw FTMSControlError.outOfRange }
        return result
    }
}

enum FTMSControlResult: UInt8, Equatable {
    case success = 0x01
    case opcodeNotSupported = 0x02
    case invalidParameter = 0x03
    case operationFailed = 0x04
    case controlNotPermitted = 0x05

    var message: String {
        switch self {
        case .success: return "Bestätigt"
        case .opcodeNotSupported: return "Befehl nicht unterstützt"
        case .invalidParameter: return "Wert vom Trainer abgelehnt"
        case .operationFailed: return "Trainer konnte den Befehl nicht ausführen"
        case .controlNotPermitted: return "Trainersteuerung nicht erlaubt"
        }
    }
}

struct FTMSControlResponse: Equatable {
    let requestOpcode: UInt8
    let result: FTMSControlResult
}

enum FTMSMachineStatus: Equatable {
    case reset
    case stopped
    case paused
    case safetyStop
    case started
    case controlPermissionLost
    case other(UInt8)
}

enum FTMSControlCommand: Equatable {
    case requestControl
    case startOrResume
    case stop
    case pause
    case setResistance(Double)
    case setPower(Int)
    case setInclination(Double)
    case setSimulationGrade(Double)

    var opcode: UInt8 {
        switch self {
        case .requestControl: return 0x00
        case .setInclination: return 0x03
        case .setResistance: return 0x04
        case .setPower: return 0x05
        case .startOrResume: return 0x07
        case .stop, .pause: return 0x08
        case .setSimulationGrade: return 0x11
        }
    }

    var title: String {
        switch self {
        case .requestControl: return "Steuerung anfordern"
        case .startOrResume: return "Training starten"
        case .stop: return "Not-Stopp"
        case .pause: return "Training pausieren"
        case .setResistance: return "Widerstand setzen"
        case .setPower: return "ERG-Leistung setzen"
        case .setInclination, .setSimulationGrade: return "Steigung setzen"
        }
    }
}

enum FTMSControlCodec {
    static func targetCapabilities(_ data: Data) throws -> FTMSTargetCapabilities {
        let bytes = Array(data)
        guard bytes.count >= 8 else { throw FTMSControlError.truncated }
        let target = readUInt32(bytes, offset: 4)
        return FTMSTargetCapabilities(
            inclination: target & (1 << 1) != 0,
            resistance: target & (1 << 2) != 0,
            power: target & (1 << 3) != 0,
            indoorBikeSimulation: target & (1 << 13) != 0
        )
    }

    static func valueRange(_ data: Data, resolution: Double) throws -> FTMSValueRange {
        let bytes = Array(data)
        guard bytes.count >= 6 else { throw FTMSControlError.truncated }
        let minimum = Double(readInt16(bytes, offset: 0)) * resolution
        let maximum = Double(readInt16(bytes, offset: 2)) * resolution
        let increment = Double(readUInt16(bytes, offset: 4)) * resolution
        guard minimum <= maximum, increment >= 0 else { throw FTMSControlError.invalidPacket }
        return FTMSValueRange(minimum: minimum, maximum: maximum, increment: increment)
    }

    static func encode(
        _ command: FTMSControlCommand,
        capabilities: FTMSTargetCapabilities,
        resistanceRange: FTMSValueRange?,
        inclinationRange: FTMSValueRange?,
        powerRange: FTMSValueRange?
    ) throws -> Data {
        var bytes = [command.opcode]
        switch command {
        case .requestControl, .startOrResume:
            break
        case .stop:
            bytes.append(0x01)
        case .pause:
            bytes.append(0x02)
        case let .setResistance(value):
            guard capabilities.resistance else { throw FTMSControlError.unsupported }
            guard let resistanceRange else { throw FTMSControlError.rangeUnavailable }
            let value = try resistanceRange.quantized(value)
            try appendScaledInt16(value, resolution: 0.1, to: &bytes)
        case let .setPower(watts):
            guard capabilities.power else { throw FTMSControlError.unsupported }
            guard let powerRange else { throw FTMSControlError.rangeUnavailable }
            let value = try powerRange.quantized(Double(watts))
            try appendScaledInt16(value, resolution: 1, to: &bytes)
        case let .setInclination(percent):
            guard capabilities.inclination else { throw FTMSControlError.unsupported }
            guard let inclinationRange else { throw FTMSControlError.rangeUnavailable }
            let value = try inclinationRange.quantized(percent)
            try appendScaledInt16(value, resolution: 0.1, to: &bytes)
        case let .setSimulationGrade(percent):
            guard capabilities.indoorBikeSimulation else { throw FTMSControlError.unsupported }
            guard percent.isFinite, (-10.0...15.0).contains(percent) else {
                throw FTMSControlError.outOfRange
            }
            appendInt16(0, to: &bytes) // wind speed: 0.000 m/s
            try appendScaledInt16(percent, resolution: 0.01, to: &bytes)
            bytes.append(40) // rolling resistance coefficient: 0.0040
            bytes.append(51) // wind resistance coefficient: 0.51 kg/m
        }
        return Data(bytes)
    }

    /// Record the actual encoded target, not the pre-quantization UI request.
    static func wireCommand(_ request: FTMSControlCommand, payload: Data) throws -> FTMSControlCommand {
        let bytes = Array(payload)
        guard bytes.first == request.opcode else { throw FTMSControlError.invalidPacket }
        switch request {
        case .setResistance, .setPower, .setInclination, .setSimulationGrade:
            let index = request.opcode == 0x11 ? 3 : 1
            guard bytes.count == (index == 3 ? 7 : 3) else { throw FTMSControlError.invalidPacket }
            let raw = Int16(bitPattern: UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8))
            switch request {
            case .setResistance: return .setResistance(Double(raw) / 10)
            case .setPower: return .setPower(Int(raw))
            case .setInclination: return .setInclination(Double(raw) / 10)
            case .setSimulationGrade: return .setSimulationGrade(Double(raw) / 100)
            default: throw FTMSControlError.invalidPacket
            }
        case .requestControl, .startOrResume, .stop, .pause: return request
        }
    }

    static func response(_ data: Data) throws -> FTMSControlResponse {
        let bytes = Array(data)
        guard bytes.count >= 3 else { throw FTMSControlError.truncated }
        guard bytes[0] == 0x80, let result = FTMSControlResult(rawValue: bytes[2]) else {
            throw FTMSControlError.invalidPacket
        }
        return FTMSControlResponse(requestOpcode: bytes[1], result: result)
    }

    static func machineStatus(_ data: Data) throws -> FTMSMachineStatus {
        let bytes = Array(data)
        guard let opcode = bytes.first else { throw FTMSControlError.truncated }
        switch opcode {
        case 0x01: return .reset
        case 0x02:
            guard bytes.count >= 2 else { throw FTMSControlError.truncated }
            switch bytes[1] {
            case 0x01: return .stopped
            case 0x02: return .paused
            default: return .other(opcode) // Reserved parameters do not prove a stop.
            }
        case 0x03: return .safetyStop
        case 0x04: return .started
        case 0xFF: return .controlPermissionLost
        default: return .other(opcode)
        }
    }

    private static func readUInt16(_ bytes: [UInt8], offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readInt16(_ bytes: [UInt8], offset: Int) -> Int16 {
        Int16(bitPattern: readUInt16(bytes, offset: offset))
    }

    private static func readUInt32(_ bytes: [UInt8], offset: Int) -> UInt32 {
        UInt32(readUInt16(bytes, offset: offset))
            | (UInt32(readUInt16(bytes, offset: offset + 2)) << 16)
    }

    private static func appendInt16(_ value: Int16, to bytes: inout [UInt8]) {
        let raw = UInt16(bitPattern: value)
        bytes.append(UInt8(raw & 0xFF))
        bytes.append(UInt8(raw >> 8))
    }

    private static func appendScaledInt16(
        _ value: Double,
        resolution: Double,
        to bytes: inout [UInt8]
    ) throws {
        let raw = (value / resolution).rounded()
        guard raw >= Double(Int16.min), raw <= Double(Int16.max) else {
            throw FTMSControlError.outOfRange
        }
        appendInt16(Int16(raw), to: &bytes)
    }
}

/** Serial stop priority. A Bluetooth stop is not a physical emergency stop. */
struct TrainerStopGate: Equatable {
    enum State: Equatable { case idle, waitingForPrevious, waitingForStop, confirmed, manualRequired }
    enum Action: Equatable { case none, sendStop, adviseManualStop }
    private(set) var state: State = .idle
    var permitsOrdinaryCommands: Bool { state == .idle }

    mutating func requestStop(
        connected: Bool,
        hasControl: Bool,
        pending: Bool,
        pendingIsStop: Bool,
        pendingMayGrantControl: Bool = false
    ) -> Action {
        switch state {
        case .manualRequired, .waitingForPrevious, .waitingForStop: return .none
        case .confirmed, .idle: break
        }
        // Only the adapter's current Request Control may establish control at
        // its matching ACK. Keep that procedure serialized; do not infer control
        // now or send Stop until procedureCompleted checks the actual grant.
        guard connected,
              hasControl || (pending && !pendingIsStop && pendingMayGrantControl) else { return fail() }
        if pending {
            state = pendingIsStop ? .waitingForStop : .waitingForPrevious
            return .none
        }
        state = .waitingForStop
        return .sendStop
    }

    mutating func procedureCompleted(wasStop: Bool, succeeded: Bool, connected: Bool, hasControl: Bool) -> Action {
        switch state {
        case .waitingForPrevious:
            guard !wasStop, connected, hasControl else { return fail() }
            state = .waitingForStop
            return .sendStop
        case .waitingForStop:
            guard wasStop else { return .none }
            guard succeeded else { return fail() }
            state = .confirmed
            return .none
        default: return .none
        }
    }

    mutating func transportUncertain() -> Action {
        guard state == .waitingForPrevious || state == .waitingForStop else { return .none }
        return fail()
    }

    mutating func observedStopped() {
        guard state != .idle else { return }
        state = .confirmed
    }

    mutating func beginNewSession(explicit: Bool, connected: Bool, noPending: Bool) -> Bool {
        guard explicit, connected, noPending, state == .confirmed else { return false }
        state = .idle
        return true
    }

    mutating func requireManualStop() { state = .manualRequired }

    mutating func acknowledgeManualStop(explicit: Bool, transportReady: Bool) -> Bool {
        guard explicit, transportReady, state == .manualRequired else { return false }
        state = .confirmed
        return true
    }

    private mutating func fail() -> Action {
        state = .manualRequired
        return .adviseManualStop
    }
}

/// Bind subscription confirmation to a particular live GATT characteristic.
struct FTMSIndicationGate {
    private var current: ObjectIdentifier?
    private var confirmed = false

    mutating func install(_ token: ObjectIdentifier?) {
        guard current != token else { return }
        current = token
        confirmed = false
    }

    @discardableResult
    mutating func receive(_ token: ObjectIdentifier, subscribed: Bool) -> Bool {
        guard current == token else { return false }
        confirmed = subscribed
        return true
    }

    func ready(_ token: ObjectIdentifier, writable: Bool, indicatable: Bool, notifying: Bool) -> Bool {
        current == token && confirmed && writable && indicatable && notifying
    }
}

struct TrainerRecoveryGate: Equatable {
    private(set) var owner: UUID?

    mutating func record(_ id: UUID) {
        if owner == nil { owner = id }
    }

    func permitsSelection(_ id: UUID) -> Bool {
        owner == nil || owner == id
    }

    func permitsReconnect(_ id: UUID, quarantined: Bool, connected: Bool, assigned: Bool, pending: Bool) -> Bool {
        owner == id && quarantined && connected && assigned && !pending
    }

    mutating func acknowledge(_ id: UUID, transportReady: Bool) -> Bool {
        guard owner == id, transportReady else { return false }
        owner = nil
        return true
    }
}


/// Workout ownership survives the view and binds a target to the accepted FTMS token.
struct WorkoutTrainerOwnership: Equatable {
    struct Target: Equatable {
        let step: Int
        let watts: Int
    }
    struct Pending: Equatable {
        let token: UUID
        let target: Target
    }
    private(set) var session: UUID?
    private(set) var trainer: UUID?
    private(set) var pending: Pending?
    private(set) var confirmed: Target?
    private(set) var terminalRequested = false

    /// Reserve before an explicit road-ride control/start handshake so manual
    /// and structured-workout commands cannot interleave with its preparation.
    mutating func reserve(session: UUID, trainer: UUID) -> Bool {
        guard self.session == nil, !terminalRequested, pending == nil else { return false }
        self.session = session
        self.trainer = trainer
        return true
    }

    /// Only a rejected control request, before any load/start command was sent,
    /// can abandon a reservation without claiming a physical stop confirmation.
    mutating func cancelReservation(session: UUID, trainer: UUID) -> Bool {
        guard self.session == session, self.trainer == trainer,
              pending == nil, confirmed == nil, !terminalRequested else { return false }
        self = Self()
        return true
    }

    func permitsTarget(session: UUID, trainer: UUID, target: Target) -> Bool {
        guard !terminalRequested, pending == nil else { return false }
        if let owner = self.session {
            guard owner == session, self.trainer == trainer else { return false }
        }
        return confirmed != target
    }

    mutating func accepted(session: UUID, trainer: UUID, target: Target, token: UUID) -> Bool {
        guard permitsTarget(session: session, trainer: trainer, target: target) else { return false }
        self.session = session
        self.trainer = trainer
        pending = Pending(token: token, target: target)
        return true
    }

    @discardableResult
    mutating func complete(trainer: UUID, token: UUID, succeeded: Bool) -> Bool {
        guard self.trainer == trainer, let pending, pending.token == token else { return false }
        self.pending = nil
        if succeeded && !terminalRequested { confirmed = pending.target }
        return true
    }

    mutating func requestTerminalStop(session: UUID) -> UUID? {
        guard self.session == session, let trainer, !terminalRequested else { return nil }
        terminalRequested = true
        return trainer
    }

    @discardableResult
    mutating func release(trainer: UUID, stopConfirmed: Bool) -> Bool {
        guard self.trainer == trainer, terminalRequested, stopConfirmed, pending == nil else { return false }
        self = Self()
        return true
    }

    mutating func transportLost(trainer: UUID) {
        guard self.trainer == trainer else { return }
        pending = nil
        confirmed = nil
        terminalRequested = true
    }
}

 
/// A workout must keep the trainer and control generation explicitly authorized at its start.
struct WorkoutTrainerAuthorization: Equatable {
    let trainer: UUID
    let generation: UUID

    func permits(trainer: UUID?, generation: UUID, ready: Bool) -> Bool {
        ready && self.trainer == trainer && self.generation == generation
    }
}

/// Do not discard a live selection or let a stale command completion revive a terminal state.
enum FTMSStatusSafetyPolicy {
    enum Selection: Equatable { case unchanged, blocked, select }

    static func selection(isCurrent: Bool, running: Bool) -> Selection {
        if isCurrent { return .unchanged }
        return running ? .blocked : .select
    }

    static func invalidatesPending(_ command: FTMSControlCommand?, on status: FTMSMachineStatus) -> Bool {
        guard command != nil else { return false }
        switch status {
        case .reset, .safetyStop:
            return true
        // Stop/Pause still terminate ownership, but the adapter drains the
        // matching pending ACK through TrainerStopGate before issuing Stop.
        // Discarding that token here would turn a known status into transport
        // uncertainty. Control-permission loss is handled separately by the hub.
        default:
            return false
        }
    }
}

/// ACK provenance: only the latest accepted target mode is a usable baseline.
struct FTMSConfirmedTargets: Equatable {
    var resistance: Double?
    var power: Int?
    var grade: Double?

    static func accepting(_ command: FTMSControlCommand) -> Self {
        switch command {
        case let .setResistance(value): return Self(resistance: value)
        case let .setPower(value): return Self(power: value)
        case let .setInclination(value), let .setSimulationGrade(value): return Self(grade: value)
        case .requestControl, .startOrResume, .stop, .pause: return Self()
        }
    }
}
