import Foundation

enum RideMapLayer: String, CaseIterable, Identifiable {
    case appleStandard
    case appleSatellite
    case appleHybrid
    case openStreetMap
    // Keep the stored value readable. This public host has no confirmed
    // commercial-app permission; it is never an effective request provider.
    case cycleOSM
    case openCycleMap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleStandard: "Apple Karte"
        case .appleSatellite: "Apple Satellit"
        case .appleHybrid: "Apple Hybrid"
        case .openStreetMap: "OpenStreetMap"
        case .cycleOSM: "OSM Fahrrad · CyclOSM"
        case .openCycleMap: "OpenCycleMap"
        }
    }

    var systemImage: String {
        switch self {
        case .appleStandard: "map"
        case .appleSatellite: "globe.americas.fill"
        case .appleHybrid: "square.2.layers.3d"
        case .openStreetMap: "signpost.right.and.left"
        case .cycleOSM, .openCycleMap: "bicycle"
        }
    }

    var usesOSMData: Bool {
        self == .openStreetMap || self == .cycleOSM || self == .openCycleMap
    }

    static var openCycleMapKey: String? {
        RideMapProviderPolicy.validThunderforestKey(
            Bundle.main.object(forInfoDictionaryKey: "THUNDERFOREST_API_KEY") as? String
        )
    }

    static var availableLayers: [RideMapLayer] {
        RideMapProviderPolicy.availableLayers(thunderforestKey: openCycleMapKey)
    }
}

struct RideMapAttribution: Equatable, Identifiable {
    let title: String
    let url: URL
    var id: String { url.absoluteString }
}

struct RideMapProviderResolution: Equatable {
    let requested: RideMapLayer
    let effective: RideMapLayer
    let tileTemplate: String?
    let attributionLinks: [RideMapAttribution]

    /// Always describe the layer that the renderer actually receives.
    var title: String { effective.title }

    var substitutionNotice: String? {
        guard requested != effective else { return nil }
        return "\(requested.title) ist derzeit nicht verfügbar. Angezeigt wird \(effective.title)."
    }

    var compactSubstitutionNotice: String? {
        guard requested != effective else { return nil }
        return "\(effective.title) statt \(requested.title)"
    }
}

/// One policy for the whole shipped product, independent of trial/PRO state.
/// Reading an old preference never overwrites it or creates an OsmFR request.
enum RideMapProviderPolicy {
    static func validThunderforestKey(_ value: String?) -> String? {
        guard let value, value.count == 32,
              value.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return value
    }

    static func resolve(
        requestedRawValue: String,
        thunderforestKey: String? = RideMapLayer.openCycleMapKey
    ) -> RideMapProviderResolution {
        let requested = RideMapLayer(rawValue: requestedRawValue) ?? .appleStandard
        let key = validThunderforestKey(thunderforestKey)
        let effective: RideMapLayer
        switch requested {
        case .cycleOSM:
            effective = .openStreetMap
        case .openCycleMap where key == nil:
            effective = .appleStandard
        default:
            effective = requested
        }

        let template: String?
        switch effective {
        case .openStreetMap:
            template = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
        case .openCycleMap:
            // The effective provider is only reachable with a validated key.
            template = key.map { "https://tile.thunderforest.com/cycle/{z}/{x}/{y}.png?apikey=\($0)" }
        default:
            template = nil
        }

        var attribution: [RideMapAttribution] = []
        if effective == .openCycleMap {
            attribution.append(.init(
                title: "Maps © Thunderforest",
                url: URL(string: "https://www.thunderforest.com/")!
            ))
        }
        if effective.usesOSMData {
            attribution.append(.init(
                title: "© OpenStreetMap contributors",
                url: URL(string: "https://www.openstreetmap.org/copyright")!
            ))
        }
        return .init(requested: requested, effective: effective,
                     tileTemplate: template, attributionLinks: attribution)
    }

    static func availableLayers(thunderforestKey: String?) -> [RideMapLayer] {
        RideMapLayer.allCases.filter { layer in
            resolve(requestedRawValue: layer.rawValue, thunderforestKey: thunderforestKey).effective == layer
        }
    }
}
