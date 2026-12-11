import Foundation

@main
enum HealthVitalsDisabledSelfTest {
    static func main() {
        #if HEALTHKIT_ENABLED
        preconditionFailure("This test exercises the build without HealthKit")
        #else
        let suite = "BikeXercise.HealthVitalsDisabledTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: HealthVitalsMonitor.enabledDefaultsKey)
        let monitor = HealthVitalsMonitor(defaults: defaults)
        precondition(!monitor.isAvailable && !monitor.isEnabled, "disabled build cannot claim available Health")
        precondition(!monitor.isRefreshing, "no pending query in disabled build")
        precondition(monitor.latestHeartRate == nil && monitor.latestOxygenSaturation == nil,
                     "disabled build invents no health readings")
        monitor.start()
        monitor.refresh()
        monitor.setForegroundActive(false)
        monitor.setForegroundActive(true)
        precondition(!monitor.isRefreshing && monitor.latestHeartRate == nil,
                     "lifecycle is harmless without HealthKit")
        precondition(defaults.bool(forKey: HealthVitalsMonitor.enabledDefaultsKey),
                     "opening unsupported build does not erase stored opt-in")
        monitor.disable()
        precondition(!defaults.bool(forKey: HealthVitalsMonitor.enabledDefaultsKey),
                     "explicit disable persists preference")
        precondition(!monitor.isEnabled && !monitor.status.isEmpty,
                     "explicit disable remains visible")
        print("7/7 HealthVitals disabled-build assertions passed")
        #endif
    }
}
