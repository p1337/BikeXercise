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
