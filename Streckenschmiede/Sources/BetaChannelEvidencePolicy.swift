import Foundation

/// The exact marker is written only by the validated Ad Hoc archive path
/// and checked in the signed exported Info.plist before publication.
/// iOS enforces the installed profile's device restriction. This is not a
/// runtime UDID lookup, an Apple receipt, or protection against re-signing.
enum BetaChannelEvidencePolicy {
    static let markerKey = "BikeXerciseBetaChannel"
    static let adHocMarker = "adhoc-v1"

    static func isEligible(marker: Any?, realIOSDevice: Bool) -> Bool {
        realIOSDevice && (marker as? String) == adHocMarker
    }

    static var verifiedCurrentBuild: Bool {
        #if os(iOS) && !targetEnvironment(simulator) && !targetEnvironment(macCatalyst)
        return isEligible(marker: Bundle.main.object(forInfoDictionaryKey: markerKey), realIOSDevice: !ProcessInfo.processInfo.isiOSAppOnMac)
        #else
        return false
        #endif
    }
}
