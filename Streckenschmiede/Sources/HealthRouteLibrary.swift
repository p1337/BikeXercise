#if HEALTHKIT_ENABLED
import SwiftUI
import HealthKit
import CoreLocation

@MainActor
final class HealthRouteLibrary: ObservableObject {
    static let shared = HealthRouteLibrary()
    private static let automaticSyncKey = "healthAutomaticSyncEnabledV1"
    @Published private(set) var automaticSyncEnabled = UserDefaults.standard.bool(forKey: HealthRouteLibrary.automaticSyncKey)
    @Published var workouts: [HKWorkout] = []
    @Published var busy = false
    @Published var message = ""
    private let store = HKHealthStore()

    // Authorization is explicit once; subsequent automatic refreshes never prompt.
    func refresh(requestAuthorization: Bool = false) async {
        guard automaticSyncEnabled || requestAuthorization else { return }
        guard !busy else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            message = "Apple Health ist nicht verfügbar."; return
        }
        busy = true; defer { busy = false }
        do {
            var types: Set<HKObjectType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
            let quantityIdentifiers: [HKQuantityTypeIdentifier] = [.heartRate, .cyclingCadence, .cyclingPower, .cyclingSpeed, .activeEnergyBurned, .distanceCycling]
            for identifier in quantityIdentifiers {
                if let type = HKObjectType.quantityType(forIdentifier: identifier) { types.insert(type) }
            }
            if requestAuthorization {
                try await store.requestAuthorization(toShare: [], read: types)
                // A successful request is not proof of read access. HealthKit hides read denial.
                automaticSyncEnabled = true
                UserDefaults.standard.set(true, forKey: Self.automaticSyncKey)
            }
            let predicate = HKQuery.predicateForWorkouts(with: .cycling)
            let result: [HKWorkout] = try await withCheckedThrowingContinuation { continuation in
                let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate,
                    limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: samples as? [HKWorkout] ?? []) }
                }
                store.execute(query)
            }
            workouts = result
            var imported = 0
            var failures = 0
            let previous = Dictionary(uniqueKeysWithValues: try UnifiedRideStore.records().map { ($0.id, $0) })
            for workout in result {
                if Task.isCancelled { break }
                let id = "health-" + workout.uuid.uuidString
                message = "Apple Health: \(imported + failures)/\(result.count) gespeichert …"
                let old = previous[id]
                var record = makeRecord(workout)
                do {
                    var route = try UnifiedRideStore.routeData(id: id)
                    if route == nil {
                        do { route = try await fetchRouteData(workout) }
                        catch { record.routeStatus = error.localizedDescription }
                    }
                    record.hasRoute = route != nil
                    if record.hasRoute { record.routeStatus = nil }
                    // Preserve formerly authorized metrics when Health now omits them.
                    record.distance = record.distance ?? old?.distance
                    record.ascent = record.ascent ?? old?.ascent
                    record.descent = record.descent ?? old?.descent
                    record.calories = record.calories ?? old?.calories
                    record.heartRate = record.heartRate ?? old?.heartRate
                    record.cadence = record.cadence ?? old?.cadence
                    record.power = record.power ?? old?.power
                    record.maximumSpeed = record.maximumSpeed ?? old?.maximumSpeed
                    try UnifiedRideStore.save(record, gpx: route)
                    imported += 1
                } catch { failures += 1 }
            }
            NotificationCenter.default.post(name: .bikeXerciseHealthImported, object: nil)
            message = result.isEmpty ? "Keine sichtbaren Radtrainings. Gespeicherte Fahrten bleiben erhalten." :
                "\(imported) Fahrten lokal gespeichert" + (failures > 0 ? " · \(failures) Speicherfehler" : "")
        } catch { message = error.localizedDescription }
    }

    private func makeRecord(_ workout: HKWorkout) -> LibraryRideRecord {
        func quantity(_ identifier: HKQuantityTypeIdentifier, _ unit: HKUnit, maximum: Bool = false) -> Double? {
            guard let type = HKObjectType.quantityType(forIdentifier: identifier),
                  let stats = workout.statistics(for: type) else { return nil }
            let q = maximum ? stats.maximumQuantity() : stats.averageQuantity()
            return q?.doubleValue(for: unit)
        }
        let ascent = (workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        let descent = (workout.metadata?[HKMetadataKeyElevationDescended] as? HKQuantity)?.doubleValue(for: .meter())
        return LibraryRideRecord(id: "health-" + workout.uuid.uuidString, source: "Apple Health",
            title: workout.sourceRevision.source.name, date: workout.startDate,
            distance: workout.totalDistance?.doubleValue(for: .meter()), duration: workout.duration,
            ascent: ascent, descent: descent, calories: workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()),
            heartRate: quantity(.heartRate, .count().unitDivided(by: .minute())),
            cadence: quantity(.cyclingCadence, .count().unitDivided(by: .minute())),
            power: quantity(.cyclingPower, .watt()),
            maximumSpeed: quantity(.cyclingSpeed, .meter().unitDivided(by: .second()), maximum: true).map { $0 * 3.6 })
    }

    func load(_ workout: HKWorkout) async throws -> URL {
        let id = "health-" + workout.uuid.uuidString
        if let _ = try UnifiedRideStore.routeData(id: id) { return try UnifiedRideStore.playbackURL(id: id) }
        let data = try await fetchRouteData(workout)
        var record = makeRecord(workout)
        record.hasRoute = true
        try UnifiedRideStore.save(record, gpx: data)
        return try UnifiedRideStore.playbackURL(id: id)
    }

    private func fetchRouteData(_ workout: HKWorkout) async throws -> Data {
        let routes: [HKWorkoutRoute] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: workout),
                limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples as? [HKWorkoutRoute] ?? []) }
            }
            store.execute(query)
        }
        var segments: [[CLLocation]] = []
        for route in routes {
            let locations: [CLLocation] = try await withCheckedThrowingContinuation { continuation in
                let collector = HealthLocationCollector(continuation)
                let query = HKWorkoutRouteQuery(route: route) { _, locations, done, error in
                    collector.receive(locations ?? [], done: done, error: error)
                }
                store.execute(query)
            }
            let valid = locations.filter { CLLocationCoordinate2DIsValid($0.coordinate) && $0.horizontalAccuracy >= 0 }
                .sorted { $0.timestamp < $1.timestamp }
            if valid.count > 1 { segments.append(valid) }
        }
        guard !segments.isEmpty else {
            throw NSError(domain: "Streckenschmiede.Health", code: 1, userInfo: [NSLocalizedDescriptionKey: "Keine GPS-Route vorhanden oder Lesefreigabe fehlt."])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"BikeXercise\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>Apple Health Radfahrt</name>"
        for segment in segments {
            xml += "<trkseg>"
            for point in segment {
                xml += "<trkpt lat=\"\(point.coordinate.latitude)\" lon=\"\(point.coordinate.longitude)\">"
                if point.verticalAccuracy >= 0 && point.altitude.isFinite { xml += "<ele>\(point.altitude)</ele>" }
                xml += "<time>\(formatter.string(from: point.timestamp))</time></trkpt>"
            }
            xml += "</trkseg>"
        }
        xml += "</trk></gpx>"
        return Data(xml.utf8)
    }
}

extension Notification.Name {
    static let bikeXerciseHealthImported = Notification.Name("BikeXercise.HealthImported")
}

private final class HealthLocationCollector {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[CLLocation], Error>?
    private var locations: [CLLocation] = []
    init(_ continuation: CheckedContinuation<[CLLocation], Error>) { self.continuation = continuation }
    func receive(_ batch: [CLLocation], done: Bool, error: Error?) {
        lock.lock(); defer { lock.unlock() }
        guard let continuation else { return }
        if let error { self.continuation = nil; continuation.resume(throwing: error); return }
        locations.append(contentsOf: batch)
        if done { self.continuation = nil; continuation.resume(returning: locations) }
    }
}

struct HealthRouteLibraryView: View {
    @ObservedObject var sensors: SensorHub
    @ObservedObject private var library = HealthRouteLibrary.shared
    @State private var selectedURL: URL?
    @State private var importing = false
    @State private var errorMessage = ""
    @State private var showRide = false

    var body: some View {
        List {
            Section {
                if !library.automaticSyncEnabled {
                    Button { Task { await library.refresh(requestAuthorization: true) } } label: {
                        Label("Apple Health verbinden", systemImage: "heart.text.square")
                    }.disabled(library.busy || importing)
                } else {
                    Label("Automatischer Health-Import aktiviert", systemImage: "heart.text.square")
                    Button("Erneut versuchen") { Task { await library.refresh() } }.disabled(library.busy || importing)
                }
                if library.busy || importing { ProgressView() }
                if !library.message.isEmpty { Text(library.message).font(.caption) }
                if !errorMessage.isEmpty { Text(errorMessage).foregroundStyle(.orange) }
                Text("Nur lesen. GPS-Routen werden lokal auf diesem iPhone gespeichert. Trainings ohne GPS können nicht nachgefahren werden.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Radfahrten") {
                ForEach(library.workouts, id: \.uuid) { workout in
                    Button {
                        importing = true; errorMessage = ""; selectedURL = nil
                        Task {
                            defer { importing = false }
                            do { selectedURL = try await library.load(workout); showRide = true }
                            catch { errorMessage = error.localizedDescription }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(workout.startDate, format: .dateTime.day().month().year().hour().minute()).font(.headline)
                            Text(String(format: "%.1f km · %.0f min", (workout.totalDistance?.doubleValue(for: .meter()) ?? 0) / 1000, workout.duration / 60)).font(.caption).foregroundStyle(.secondary)
                            Label("Strecke nachfahren", systemImage: "play.circle").foregroundStyle(.orange)
                        }
                    }.disabled(importing)
                }
            }
            if let selectedURL { ShareLink(item: selectedURL) { Label("GPX teilen", systemImage: "square.and.arrow.up") } }
        }
        .task { await library.refresh() }
        .navigationTitle("Apple Health")
        .navigationDestination(isPresented: $showRide) {
            if let selectedURL { IndoorWorldView(mode: .route, sensors: sensors, initialRouteURL: selectedURL) }
        }
    }
}

#else
import SwiftUI
struct HealthRouteLibraryView: View {
    @ObservedObject var sensors: SensorHub
    var body: some View {
        ContentUnavailableView("Apple Health noch nicht freigeschaltet", systemImage: "heart.text.square", description: Text("Das Apple-Provisioning-Profil muss HealthKit unterstützen. GPX-Dateien können weiterhin direkt importiert werden."))
            .navigationTitle("Apple Health")
    }
}
#endif
