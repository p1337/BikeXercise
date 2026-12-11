import Foundation

/// A shared Zwift GATT characteristic does not make an FTMS trainer a Click.
/// Check the established device role before parsing or emitting controller data.
enum ClickPacketIngress {
    static func decode(_ data: Data, isClick: Bool, isTrainer: Bool) throws -> ClickPacket? {
        guard isClick && !isTrainer else { return nil }
        return try ClickPacketDecoder.decode(data)
    }
}

/// Packet-error recovery belongs to the exact controller that reported it.
/// Neutral button bitmaps are valid recovery evidence; idle, battery, unknown
/// and malformed packets are not evidence of recovered button reception.
struct ClickPacketRecoveryPolicy {
    static let deviceIssue = "Ungültiges Click-Paket verworfen"
    struct Recovery {
        let clearDeviceIssue: Bool
        let clearGlobalStatus: Bool
    }

    private var issues: [UUID: String] = [:]
    private var globalOwner: UUID?

    mutating func reject(deviceID: UUID, message: String) {
        issues[deviceID] = message
        globalOwner = deviceID
    }

    mutating func recover(deviceID: UUID, packet: ClickPacket, deviceIssue: String?,
                          globalStatus: String) -> Recovery {
        switch packet {
        case .handshake, .buttons: break
        default: return .init(clearDeviceIssue: false, clearGlobalStatus: false)
        }
        guard let message = issues.removeValue(forKey: deviceID) else {
            return .init(clearDeviceIssue: false, clearGlobalStatus: false)
        }
        let ownsStatus = globalOwner == deviceID
        if ownsStatus { globalOwner = nil }
        return .init(clearDeviceIssue: deviceIssue == Self.deviceIssue,
                     clearGlobalStatus: ownsStatus && globalStatus == message)
    }
}

enum ClickServicePresentationPolicy {
    static func names(_ names: [String], isTrainer: Bool) -> [String] {
        var result = Set(names)
        if isTrainer, result.remove("Click V2") != nil { result.insert("Zwift-Dienst") }
        return result.sorted()
    }
}

/// A successful RideOn reply establishes protocol readiness, not evidence that
/// a physical button has arrived. Keep a bounded, connection-local description
/// of the received packet classes; never retain raw data or device identifiers.
struct ClickReceptionDiagnostics: Equatable {
    static let maximumCount = 9_999
    private(set) var packetCount = 0
    private(set) var buttonPacketCount = 0
    private(set) var filteredPacketCount = 0
    private(set) var unknownPacketCount = 0
    private(set) var malformedPacketCount = 0
    private(set) var hasAcceptedButton = false
    private(set) var lastPacket = "Noch kein Click-Paket"
    private(set) var lastUnknownPacket: String?
    private(set) var lastMalformedPacket: String?

    private func incremented(_ value: Int) -> Int { min(Self.maximumCount, value + 1) }

    mutating func observe(_ packet: ClickPacket, acceptedButtons: Set<ClickButton>? = nil,
                          suppressedAfterReconnect: Bool = false) {
        packetCount = incremented(packetCount)
        switch packet {
        case .handshake:
            lastPacket = "RideOn-Antwort"
        case let .buttons(pressed, bitmap):
            buttonPacketCount = incremented(buttonPacketCount)
            let mask = String(format: "%08X", bitmap)
            guard let acceptedButtons else {
                lastPacket = "Tastenpaket 0x\(mask) vor Steuerbereitschaft"
                return
            }
            if !pressed.isEmpty && acceptedButtons.isEmpty {
                filteredPacketCount = incremented(filteredPacketCount)
                lastPacket = "Tastenpaket 0x\(mask): durch Seitenzuordnung ausgefiltert"
            } else if acceptedButtons.isEmpty {
                lastPacket = "Tastenpaket 0x\(mask): keine Taste gedrückt"
            } else {
                hasAcceptedButton = true
                lastPacket = suppressedAfterReconnect
                    ? "Taste erkannt – nach Wiederverbindung zuerst loslassen"
                    : "Tastenpaket 0x\(mask): \(acceptedButtons.count) Taste(n) erkannt"
            }
        case .battery: lastPacket = "Batteriemeldung"
        case .idle: lastPacket = "Bereitschaftsmeldung"
        case let .unknown(opcode, payload):
            unknownPacketCount = incremented(unknownPacketCount)
            let identity = Self.packetIdentity(opcode: opcode,
                vendorSubtype: opcode == 0xFF ? payload.first : nil, byteCount: payload.count + 1)
            lastUnknownPacket = identity
            lastPacket = "Unbekannter Pakettyp \(identity)"
        case .encryptionRequired: lastPacket = "Verschlüsselungsanforderung"
        case .stopped: lastPacket = "Übertragung beendet"
        case .lostControl: lastPacket = "Steuerung übernommen"
        }
    }

    mutating func observeMalformed(_ data: Data? = nil, error: ClickPacketError? = nil) {
        packetCount = incremented(packetCount)
        malformedPacketCount = incremented(malformedPacketCount)
        lastPacket = "Ungültiges Click-Paket"
        if let data, let error {
            lastMalformedPacket = Self.packetIdentity(opcode: data.first,
                vendorSubtype: data.first == 0xFF ? data.dropFirst().first : nil,
                byteCount: data.count) + " · \(error.diagnosticLabel)"
        }
    }

    var readyLabel: String {
        hasAcceptedButton ? "Tasteneingabe bestätigt" : "Bereit – noch keine Tasteneingabe"
    }

    var summary: String {
        let current = "Seit Verbindung: \(packetCount) Pakete · \(buttonPacketCount) Tastenpakete\n"
            + "Seitenfilter: \(filteredPacketCount) · unbekannt: \(unknownPacketCount) · ungültig: \(malformedPacketCount)\n"
            + "Zuletzt: \(lastPacket)"
        // Two fixed metadata slots survive later battery/idle packets. There
        // is no payload history, identifier, authentication challenge or token.
        let details = [lastUnknownPacket.map { "Letzter unbekannter Typ: \($0)" },
                       lastMalformedPacket.map { "Letzter Paketfehler: \($0)" }].compactMap { $0 }
        return ([current] + details).joined(separator: "\n")
    }

    private static func packetIdentity(opcode: UInt8?, vendorSubtype: UInt8?, byteCount: Int) -> String {
        let type = opcode.map { String(format: "0x%02X", $0) } ?? "Typ fehlt"
        let subtype = vendorSubtype.map { String(format: "/0x%02X", $0) } ?? ""
        return "\(type)\(subtype) · \(byteCount) Byte"
    }
}

/// Only keys that were actually held when a required notification was lost
/// are blocked. A fresh connection's first press is accepted normally. A held
/// key must appear released in a valid packet before it may act again.
struct ClickReconnectInputGate {
    private(set) var waitingForRelease: Set<ClickButton> = []

    mutating func suspend(_ knownPressed: Set<ClickButton>) {
        waitingForRelease.formUnion(knownPressed)
    }

    mutating func accept(_ pressed: Set<ClickButton>) -> Set<ClickButton> {
        waitingForRelease.formIntersection(pressed)
        return pressed.subtracting(waitingForRelease)
    }
}

enum ClickSubscriptionPolicy {
    /// Once subscribing has started, either required characteristic becoming
    /// inactive must invalidate readiness, even when CoreBluetooth reports no
    /// NSError. Attention/disconnected callbacks must not restart that process.
    static func lostRequiredSubscription(isNotifying: Bool, phase: ClickSessionPhase) -> Bool {
        guard !isNotifying else { return false }
        switch phase {
        case .subscribing, .initializing, .awaitingInput, .receiving: return true
        case .discovered, .connecting, .discovering, .attention, .disconnected: return false
        }
    }
}
