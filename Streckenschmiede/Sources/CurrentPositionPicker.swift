import Combine
import CoreLocation
import Foundation

/// One-shot positioning for address inputs and the initial free-ride setup.
/// This never starts a ride or changes the recording location manager.
@MainActor
final class CurrentPositionPicker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var isLocating = false
    private var manager: CLLocationManager?
    private var requestPolicy = CurrentPositionRequestPolicy()
    private var completion: ((Result<CLLocationCoordinate2D, Error>) -> Void)?
    private var timeout: Task<Void, Never>?
    private var updating = false

    enum PositionError: LocalizedError {
        case permission, unavailable
        var errorDescription: String? {
            switch self {
            case .permission: return "Bitte erlaube BikeXercise den Standortzugriff in den iPhone-Einstellungen."
            case .unavailable: return "Keine ausreichend genaue aktuelle GPS-Position verfügbar. Versuche es erneut."
            }
        }
    }

    func request(_ completion: @escaping (Result<CLLocationCoordinate2D, Error>) -> Void) {
        guard !isLocating else { return }
        let ticket = requestPolicy.begin(at: Date())
        let manager = CLLocationManager()
        self.manager = manager
        self.completion = completion
        isLocating = true
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.delegate = self
        // Bound permission waiting as well as acquisition. A timeout from an
        // older request cannot finish a subsequently started request.
        timeout = Task { @MainActor [weak self, weak manager] in
            do {
                try await Task.sleep(nanoseconds: UInt64(CurrentPositionRequestPolicy.timeoutSeconds * 1_000_000_000))
            } catch { return }
            guard let self, let manager, self.manager === manager,
                  self.requestPolicy.matches(ticket) else { return }
            self.finish(.failure(PositionError.unavailable), ticket: ticket)
        }
        advanceAuthorization(manager)
    }

    func cancel() {
        timeout?.cancel()
        timeout = nil
        if updating { manager?.stopUpdatingLocation() }
        manager?.delegate = nil
        manager = nil
        updating = false
        requestPolicy.cancel()
        completion = nil
        isLocating = false
    }

    private func advanceAuthorization(_ manager: CLLocationManager) {
        guard isLocating, self.manager === manager,
              let ticket = requestPolicy.active else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            guard !updating else { return }
            updating = true
            manager.startUpdatingLocation()
        case .denied, .restricted:
            finish(.failure(PositionError.permission), ticket: ticket)
        @unknown default:
            finish(.failure(PositionError.unavailable), ticket: ticket)
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>,
                        ticket: CurrentPositionRequestPolicy.Ticket) {
        guard requestPolicy.matches(ticket), let callback = completion else { return }
        cancel()
        callback(result)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self, weak manager] in
            guard let self, let manager else { return }
            self.advanceAuthorization(manager)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self, weak manager] in
            guard let self, let manager, self.manager === manager,
                  self.isLocating, let ticket = self.requestPolicy.active else { return }
            let now = Date()
            guard let location = locations.reversed().first(where: {
                self.requestPolicy.acceptsFix(for: ticket,
                    latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                    accuracy: $0.horizontalAccuracy, timestamp: $0.timestamp, now: now)
            }) else { return }
            self.finish(.success(location.coordinate), ticket: ticket)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self, weak manager] in
            guard let self, let manager, self.manager === manager,
                  self.isLocating, let ticket = self.requestPolicy.active else { return }
            if (error as? CLError)?.code == .locationUnknown { return }
            self.finish(.failure(error), ticket: ticket)
        }
    }
}
