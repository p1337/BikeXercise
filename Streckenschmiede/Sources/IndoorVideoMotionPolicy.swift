import Foundation

/// Gate virtual progression before integrating power. A seek or buffer wait
/// freezes the existing kinetic state rather than accumulating hidden motion.
/// The established recorded-video course coordinate convention is unchanged.
enum IndoorVideoMotionPolicy {
    static func canIntegrate(active: Bool, ready: Bool, seeking: Bool,
                             waiting: Bool) -> Bool {
        active && ready && !seeking && !waiting
    }

    /// The course is complete even if the player is still behind its final
    /// timestamp. Request the endpoint independently of the normal drift
    /// threshold. At the physical media boundary seek one 600-Hz seek tick
    /// inside the asset, not beyond its last presentable interval.
    static func terminalSeekTarget(courseSeconds: Double, mediaDuration: Double) -> Double? {
        let seekTick = 1.0 / 600.0
        guard courseSeconds.isFinite, courseSeconds >= 0,
              mediaDuration.isFinite, mediaDuration > 0,
              courseSeconds <= mediaDuration + seekTick else { return nil }
        return min(courseSeconds, max(0, mediaDuration - seekTick))
    }

    static func canResumeRealVideo(current: Double, courseEnd: Double) -> Bool {
        current.isFinite && current >= 0 && courseEnd.isFinite && courseEnd > current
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
