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
        let metric = HealthImportSyncPolicy.preservedMetric
        check(metric(nil, 150) == 150, true)
        check(metric(0, 150) == 0, true)
        check(metric(200, 150) == 200, true)
        check(metric(.nan, 150) == 150, true)
        check(metric(.infinity, 150) == 150, true)
        check(metric(-1, 150) == 150, true)
        check(metric(nil, nil) == nil, true)
        check(metric(nil, .nan) == nil, true)
        check(metric(-1, -2) == nil, true)
        let route = HealthImportSyncPolicy.preservedRoute
        let old = Data([1, 2]), new = Data([3, 4])
        check(route(nil, old) == old, true)
        check(route(new, old) == old, true)
        check(route(new, nil) == new, true)
        check(route(new, Data()) == new, true)
        check(route(Data(), old) == old, true)
        check(route(Data(), nil) == nil, true)
        check(route(nil, nil) == nil, true)
        print("Health import policy: \(checks) assertions passed")
    }
}
