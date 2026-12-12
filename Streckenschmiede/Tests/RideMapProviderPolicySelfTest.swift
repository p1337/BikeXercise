import Foundation

@main
struct RideMapProviderPolicySelfTest {
    static func main() {
        // This is the descriptor consumed unchanged by LiveRideMap's renderer.
        let legacy = RideMapProviderPolicy.resolve(requestedRawValue: "cycleOSM", thunderforestKey: nil)
        precondition(legacy.requested == .cycleOSM && legacy.effective == .openStreetMap)
        precondition(legacy.title == RideMapLayer.openStreetMap.title)
        precondition(legacy.tileTemplate == "https://tile.openstreetmap.org/{z}/{x}/{y}.png")
        precondition(legacy.substitutionNotice?.contains(RideMapLayer.cycleOSM.title) == true)
        precondition(legacy.compactSubstitutionNotice?.hasPrefix("OpenStreetMap statt") == true)
        precondition(legacy.attributionLinks.map(\.url.absoluteString) == ["https://www.openstreetmap.org/copyright"])

        let withoutKey = RideMapProviderPolicy.availableLayers(thunderforestKey: nil)
        precondition(withoutKey == [.appleStandard, .appleSatellite, .appleHybrid, .openStreetMap])
        let sampleKey = String(repeating: "a", count: 32) // synthetic, never transmitted
        let withKey = RideMapProviderPolicy.availableLayers(thunderforestKey: sampleKey)
        precondition(withKey == withoutKey + [.openCycleMap])

        let thunderforest = RideMapProviderPolicy.resolve(requestedRawValue: "openCycleMap", thunderforestKey: sampleKey)
        precondition(thunderforest.effective == .openCycleMap && thunderforest.substitutionNotice == nil)
        precondition(thunderforest.tileTemplate == "https://tile.thunderforest.com/cycle/{z}/{x}/{y}.png?apikey=" + sampleKey)
        precondition(thunderforest.attributionLinks.map(\.url.absoluteString) == [
            "https://www.thunderforest.com/", "https://www.openstreetmap.org/copyright"
        ])
        precondition(Set(thunderforest.attributionLinks.map(\.id)).count == 2)

        let unavailable = RideMapProviderPolicy.resolve(requestedRawValue: "openCycleMap", thunderforestKey: "invalid")
        precondition(unavailable.requested == .openCycleMap && unavailable.effective == .appleStandard)
        precondition(unavailable.title == "Apple Karte" && unavailable.tileTemplate == nil)
        precondition(unavailable.attributionLinks.isEmpty && unavailable.substitutionNotice != nil)

        // A key cannot enable the excluded host; every selectable descriptor
        // has matching renderer identity and visible title/attribution.
        for key in [nil, sampleKey] as [String?] {
            for requested in RideMapLayer.allCases {
                let resolved = RideMapProviderPolicy.resolve(requestedRawValue: requested.rawValue, thunderforestKey: key)
                precondition(resolved.effective != .cycleOSM)
                precondition(resolved.tileTemplate?.contains("openstreetmap.fr") != true)
                precondition(resolved.title == resolved.effective.title)
                if resolved.effective.usesOSMData {
                    precondition(resolved.tileTemplate != nil)
                    precondition(resolved.attributionLinks.contains { $0.url.absoluteString == "https://www.openstreetmap.org/copyright" })
                } else {
                    precondition(resolved.tileTemplate == nil && resolved.attributionLinks.isEmpty)
                }
            }
        }
        let unknown = RideMapProviderPolicy.resolve(requestedRawValue: "future-unsupported-layer", thunderforestKey: nil)
        precondition(unknown.effective == .appleStandard && unknown.tileTemplate == nil)
        print("RideMapProviderPolicy: legacy fallback, truthful descriptor, selectable providers and licence links passed")
    }
}
