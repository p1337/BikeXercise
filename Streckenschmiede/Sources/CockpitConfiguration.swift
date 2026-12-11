import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum RideDataField: String, CaseIterable, Identifiable {
    case speed
    case distance
    case averageSpeed
    case maximumSpeed
    case ridingTime
    case totalTime
    case pausedTime
    case elevation
    case grade
    case ascent
    case descent
    case heartRate
    case cadence
    case power
    case powerBalance
    case temperature
    case sensorBattery
    case calories
    case cameraFeed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speed: "Tempo"
        case .distance: "Distanz"
        case .averageSpeed: "Ø Tempo"
        case .maximumSpeed: "Maximum"
        case .ridingTime: "Fahrtzeit"
        case .totalTime: "Gesamtzeit"
        case .pausedTime: "Pausenzeit"
        case .elevation: "Höhe"
        case .grade: "Steigung"
        case .ascent: "Aufstieg"
        case .descent: "Abstieg"
        case .heartRate: "Puls"
        case .cadence: "Kadenz"
        case .power: "Leistung"
        case .powerBalance: "Balance"
        case .temperature: "Temperatur"
        case .sensorBattery: "Sensorakku"
        case .calories: "Kalorien"
        case .cameraFeed: "Kamera / Livebild"
        }
    }

    var sourceKind: RideMetricSourceKind {
        switch self {
        case .speed, .distance, .averageSpeed, .maximumSpeed,
             .elevation, .grade, .ascent, .descent:
            .gps
        case .ridingTime, .totalTime, .pausedTime:
            .rideSession
        case .heartRate, .cadence, .power, .powerBalance,
             .temperature, .sensorBattery:
            .bluetooth
        case .calories:
            .ftms
        case .cameraFeed:
            .wifi
        }
    }
}

enum RideMetricSourceKind: String, Equatable {
    case gps
    case rideSession
    case bluetooth
    case ftms
    case wifi
    case appleWatch
    case appleHealth
    case estimate
    case unavailable

    var compactLabel: String {
        switch self {
        case .gps: "GPS"
        case .rideSession: "FAHRT"
        case .bluetooth: "BLE"
        case .ftms: "FTMS"
        case .wifi: "WLAN"
        case .appleWatch: "WATCH"
        case .appleHealth: "HEALTH"
        case .estimate: "SCHÄTZUNG"
        case .unavailable: "–"
        }
    }

    var title: String {
        switch self {
        case .gps: "iPhone-GPS"
        case .rideSession: "Fahrtsitzung"
        case .bluetooth: "Bluetooth-Sensor"
        case .ftms: "FTMS-Trainer"
        case .wifi: "Kamera-Livestream"
        case .appleWatch: "Apple Watch"
        case .appleHealth: "Apple Health"
        case .estimate: "Schätzung"
        case .unavailable: "Keine Quelle"
        }
    }
}

struct RideMetricSource: Equatable {
    let kind: RideMetricSourceKind
    let deviceName: String?

    static func builtIn(_ kind: RideMetricSourceKind) -> RideMetricSource {
        RideMetricSource(kind: kind, deviceName: nil)
    }

    static func connectedSensor(name: String?, isFTMS: Bool) -> RideMetricSource {
        RideMetricSource(
            kind: isFTMS ? .ftms : .bluetooth,
            deviceName: normalizedDeviceName(name)
        )
    }

    static let unavailable = RideMetricSource(kind: .unavailable, deviceName: nil)

    var compactLabel: String { kind.compactLabel }

    var accessibilityLabel: String {
        guard let deviceName else { return kind.title }
        return "\(kind.title), \(deviceName)"
    }

    private static func normalizedDeviceName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return String(trimmed.prefix(80))
    }
}

enum CockpitTextSize: String, CaseIterable, Identifiable {
    case compact
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: "Klein"
        case .medium: "Mittel"
        case .large: "Groß"
        }
    }
}

enum CockpitConfiguration {
    static let allowedFieldCounts = [1, 2, 4, 6, 8]
    static let maximumFieldCount = 8
    static let defaultFields: [RideDataField] = [
        .speed,
        .distance,
        .averageSpeed,
        .maximumSpeed,
        .ridingTime,
        .elevation,
        .heartRate,
        .power
    ]

    static func normalizedFieldCount(_ count: Int) -> Int {
        allowedFieldCounts.contains(count) ? count : 6
    }

    static func field(rawValue: String, slot: Int) -> RideDataField {
        if let field = RideDataField(rawValue: rawValue) { return field }
        let safeSlot = min(max(slot, 0), defaultFields.count - 1)
        return defaultFields[safeSlot]
    }

    static func suggestedTextSize(fieldCount: Int) -> CockpitTextSize {
        switch normalizedFieldCount(fieldCount) {
        case 1: .large
        case 2, 4: .medium
        default: .compact
        }
    }

    static func textSize(rawValue: String, fieldCount: Int) -> CockpitTextSize {
        CockpitTextSize(rawValue: rawValue) ?? suggestedTextSize(fieldCount: fieldCount)
    }
}


/// A rectangular camera tile uses actual cockpit slots. Values of covered
/// fields stay configured and reappear when the camera is shrunk or detached.
struct CameraCockpitBlock: Equatable {
    let anchor: Int
    let width: Int
    let height: Int
    let columns: Int
    var slots: [Int] {
        (0..<height).flatMap { row in
            (0..<width).map { col in anchor + row * columns + col }
        }
    }
}

enum CameraCockpitGridPolicy {
    static func columns(for count: Int) -> Int {
        switch CockpitConfiguration.normalizedFieldCount(count) {
        case 1: return 1
        case 2, 4: return 2
        case 6: return 3
        default: return 4
        }
    }

    static func block(slot: Int, fieldCount: Int, requestedSpan: Int) -> CameraCockpitBlock? {
        let count = CockpitConfiguration.normalizedFieldCount(fieldCount)
        guard (0..<count).contains(slot) else { return nil }
        let columns = columns(for: count)
        let rows = count / columns
        let width = requestedSpan >= 2 ? min(2, columns) : 1
        let height = requestedSpan >= 4 && width == 2 ? min(2, rows) : 1
        let row = min(slot / columns, rows - height)
        let col = min(slot % columns, columns - width)
        return CameraCockpitBlock(anchor: row * columns + col, width: width,
                                  height: height, columns: columns)
    }
}


/// Geometry-only rules shared by the real dock, drag preview and field picker.
/// Neither rotation nor opening a picker changes the saved field sizes.
enum CameraDockLayoutPolicy {
    static func usesColumns(size: CGSize, docked: Bool) -> Bool {
        docked && size.width > size.height && size.height > 0
    }

    static func dockFrame(in root: CGRect) -> CGRect {
        if usesColumns(size: root.size, docked: true) {
            return CGRect(x: root.minX, y: root.minY, width: root.width / 2, height: root.height)
        }
        return CGRect(x: root.minX, y: root.minY, width: root.width,
                      height: min(root.width * 9 / 16, root.height * 0.36))
    }

    static func isDockEdge(_ point: CGPoint, root: CGRect, reach: CGFloat) -> Bool {
        root.width > root.height ? point.x <= root.minX + reach : point.y <= root.minY + reach
    }

    static func stripCellWidth(available: CGFloat, fieldCount: Int, textSize: CockpitTextSize) -> CGFloat {
        let minimum: CGFloat
        switch textSize {
        case .compact: minimum = 84
        case .medium: minimum = 112
        case .large: minimum = 320
        }
        return max(minimum, (max(0, available) - CGFloat(max(0, fieldCount - 1)) * 4) / CGFloat(max(1, fieldCount)))
    }

    static func pickerFrame(in root: CGRect, anchor: CGRect?) -> CGRect {
        let inset: CGFloat = 8
        let width = min(300, max(0, root.width - inset * 2))
        let maxHeight = min(510, max(0, root.height - inset * 2))
        let preferredX = anchor.map { $0.minX } ?? root.minX + inset
        let x = min(max(root.minX + inset, preferredX), root.maxX - inset - width)
        let below = anchor.map { max(0, root.maxY - inset - $0.maxY - 5) } ?? maxHeight
        let above = anchor.map { max(0, $0.minY - root.minY - inset - 5) } ?? 0
        let useBelow = below >= min(230, maxHeight)
        let useAbove = !useBelow && above >= min(230, maxHeight) && above > below
        let height = min(maxHeight, useBelow ? below : (useAbove ? above : maxHeight))
        let preferredY = useBelow ? (anchor?.maxY ?? root.minY) + 5 :
            (useAbove ? (anchor?.minY ?? root.maxY) - height - 5 : root.midY - height / 2)
        let y = min(max(root.minY + inset, preferredY), root.maxY - inset - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
