import Foundation
@main struct SelfTest {
    static func main() {
        var n = 0
        for enabled in [false,true] {
            for recording in [false,true] {
                for autoPaused in [false,true] {
                    let actual = AutoPauseSamplingPolicy.sampling(autoPauseEnabled: enabled, recording: recording, autoPaused: autoPaused)
                    let expected: AutoPauseSamplingPolicy.Sampling = enabled && (recording || autoPaused) ? .continuous : .normal
                    precondition(actual == expected)
                    n += 1
                    print("PASS enabled=\(enabled) recording=\(recording) autoPaused=\(autoPaused) → \(actual)")
                }
            }
        }
        print("\(n) checks passed")
    }
}
