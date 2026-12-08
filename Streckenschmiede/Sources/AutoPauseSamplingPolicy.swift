import Foundation

/// Ask Core Location for continuous fixes only when the enabled auto-pause
/// algorithm needs evidence. Core Location still controls actual delivery.
enum AutoPauseSamplingPolicy {
    enum Sampling: Equatable { case normal, continuous }
    static func sampling(autoPauseEnabled: Bool, recording: Bool, autoPaused: Bool) -> Sampling {
        autoPauseEnabled && (recording || autoPaused) ? .continuous : .normal
    }
}
