import Foundation

@main struct HealthImportSyncPolicySelfTest {
    static func main() {
        var checks = 0
        func check(_ actual: Bool, _ expected: Bool) {
            precondition(actual == expected)
            checks += 1
        }
        for changed in [false, true] {
            for exists in [false, true] {
                for hasRoute in [false, true] {
                    check(HealthImportSyncPolicy.needsImport(changed: changed, exists: exists, hasRoute: hasRoute),
                          !(exists && hasRoute && !changed))
                }
            }
        }
        for failures in [0, 1, 5] {
            for cancelled in [false, true] {
                check(HealthImportSyncPolicy.canAdvanceAnchor(failures: failures, cancelled: cancelled), failures == 0 && !cancelled)
            }
        }
        print("Health import policy: \(checks) assertions passed")
    }
}
