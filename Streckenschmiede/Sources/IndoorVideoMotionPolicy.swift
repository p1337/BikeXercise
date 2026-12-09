import Foundation

/// Gate virtual progression before integrating power. A seek or buffer wait
/// freezes the existing kinetic state rather than accumulating hidden motion.
/// The established recorded-video course coordinate convention is unchanged.
enum IndoorVideoMotionPolicy {
    static func canIntegrate(active: Bool, ready: Bool, seeking: Bool,
                             waiting: Bool) -> Bool {
        active && ready && !seeking && !waiting
    }

    /// Advance by the actual integrated travel, not the end speed times dt.
    /// A finite course boundary is authoritative; never invent overshoot.
    static func nextDistance(current: Double, integratedMeters: Double,
                             courseEnd: Double) -> Double? {
        guard current.isFinite, current >= 0,
              integratedMeters.isFinite, integratedMeters >= 0,
              courseEnd.isFinite, courseEnd >= current else { return nil }
        return current + min(integratedMeters, courseEnd - current)
    }
}
