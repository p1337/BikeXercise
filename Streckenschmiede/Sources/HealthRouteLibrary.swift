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
    private var refreshTask: Task<Void, Never>?
    private var refreshPending = false
    private var authorizationPending = false
    private var observers: [HKObserverQuery] = []
    private var hasLoadedWorkoutSnapshot = false

    // A view disappearing must not cancel an in-progress database import.
    // Coalesce overlapping requests instead of silently losing an observer event.
    func refresh(requestAuthorization: Bool = false) async {
        guard automaticSyncEnabled || requestAuthorization else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            message = "Apple Health ist nicht verfügbar."; return
        }
        refreshPending = true
        authorizationPending = authorizationPending || requestAuthorization
        if let refreshTask {
            await refreshTask.value
            return
        }
        busy = true
        let task = Task { @MainActor in
            defer { self.refreshTask = nil; self.busy = false }
            while self.refreshPending && !Task.isCancelled {
                let authorize = self.authorizationPending
                self.authorizationPending = false
                self.refreshPending = false
                await self.performRefresh(requestAuthorization: authorize)
            }
        }
        refreshTask = task
        await task.value
    }

    private func startObserversIfNeeded() {
        guard automaticSyncEnabled, observers.isEmpty else { return }
        let types: [HKSampleType] = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        for type in types {
            let predicate = type == HKObjectType.workoutType() ? HKQuery.predicateForWorkouts(with: .cycling) : nil
            let query = HKObserverQuery(sampleType: type, predicate: predicate) { [weak self] _, completion, error in
                Task { @MainActor in
                    defer { completion() }
                    guard let self else { return }
                    if let error {
                        self.message = error.localizedDescription
                        return
                    }
                    await self.refresh()
                }
            }
            observers.append(query)
            store.execute(query)
        }
        // Background delivery requires an additional signed entitlement.
        // Do not request it or change the provisioning profile implicitly.
    }

    private func anchorURL() throws -> URL {
        try UnifiedRideStore.directory().appendingPathComponent("health-workout-anchor-v1")
    }

    private func readAnchor() -> HKQueryAnchor? {
        guard let url = try? anchorURL(), let data = try? Data(contentsOf: url) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    private func saveAnchor(_ anchor: HKQueryAnchor) throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
        try data.write(to: anchorURL(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private struct WorkoutChanges {
        let added: [HKWorkout]
        let deleted: Set<UUID>
        let anchor: HKQueryAnchor?
    }

    private func changes(after anchor: HKQueryAnchor?) async throws -> WorkoutChanges {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(type: HKObjectType.workoutType(),
                predicate: HKQuery.predicateForWorkouts(with: .cycling), anchor: anchor,
                limit: HKObjectQueryNoLimit) { _, samples, deleted, next, error in
                    if let error { continuation.resume(throwing: error) }
                    else {
                        continuation.resume(returning: WorkoutChanges(added: samples as? [HKWorkout] ?? [],
                            deleted: Set((deleted ?? []).map(\.uuid)), anchor: next))
                    }
                }
            store.execute(query)
        }
    }

    private func visibleWorkoutSnapshot() async throws -> [HKWorkout] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(),
                predicate: HKQuery.predicateForWorkouts(with: .cycling),
                limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: samples as? [HKWorkout] ?? []) }
                }
            store.execute(query)
        }
    }

    private func performRefresh(requestAuthorization: Bool) async {
        guard automaticSyncEnabled || requestAuthorization else { return }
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
            startObserversIfNeeded()
            var anchor = readAnchor()
            // The list needs a one-time visible snapshot after relaunch. Only
            // changed, new or incomplete local rows need to be written again.
            var snapshot = workouts
            if !hasLoadedWorkoutSnapshot, anchor != nil {
                snapshot = try await visibleWorkoutSnapshot()
            }
            let delta: WorkoutChanges
            do { delta = try await changes(after: anchor) }
            catch {
                guard anchor != nil else { throw error }
                // A stale/corrupt cursor can be recovered by an idempotent replay.
                delta = try await changes(after: nil)
                anchor = nil
            }
            var byID: [UUID: HKWorkout] = [:]
            if anchor != nil {
                for workout in snapshot { byID[workout.uuid] = workout }
            }
            for workout in delta.added { byID[workout.uuid] = workout }
            for id in delta.deleted { byID.removeValue(forKey: id) }
            // Never propagate Health deletions to the user's local archive.
            let result = byID.values.sorted { $0.startDate > $1.startDate }
            workouts = result
            hasLoadedWorkoutSnapshot = true
            let changedIDs = Set(delta.added.map(\.uuid))
            var imported = 0
            var failures = 0
            let previous = Dictionary(uniqueKeysWithValues: try UnifiedRideStore.records().map { ($0.id, $0) })
            let candidates = result.filter { workout in
                let old = previous["health-" + workout.uuid.uuidString]
                return HealthImportSyncPolicy.needsImport(changed: changedIDs.contains(workout.uuid),
                    exists: old != nil, hasRoute: old?.hasRoute == true)
            }
            for workout in candidates {
                if Task.isCancelled { break }
                let id = "health-" + workout.uuid.uuidString
                message = "Apple Health: \(imported + failures)/\(candidates.count) aktualisiert …"
                var record = makeRecord(workout)
                do {
                    // The archive is authoritative; a Health cache row is not a local original.
                    if try ownArchive(for: workout) != nil { continue }
                    var route = try UnifiedRideStore.routeData(id: id)
                    if route?.isEmpty != false {
                        do { route = try await fetchRouteData(workout) }
                        catch { record.routeStatus = error.localizedDescription }
                    }
                    if try saveImported(record, route: route, workout: workout) == nil {
                        imported += 1
                    }
                } catch { failures += 1 }
            }
            if HealthImportSyncPolicy.canAdvanceAnchor(failures: failures, cancelled: Task.isCancelled),
               let next = delta.anchor {
                try saveAnchor(next)
            }
            NotificationCenter.default.post(name: .bikeXerciseHealthImported, object: nil)
            message = result.isEmpty ? "Keine sichtbaren Radtrainings. Gespeicherte Fahrten bleiben erhalten." :
                "\(result.count) sichtbare Fahrten · \(imported) lokal aktualisiert" + (failures > 0 ? " · \(failures) Speicherfehler, erneuter Versuch folgt" : "")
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

    // Only the actual HealthKit source, canonical sync identity and a current
    // finalized local archive prove an echo. Never infer identity from GPX or title.
    private func ownArchive(for workout: HKWorkout) throws -> RideArchiveEntry? {
        let object = HealthExportRemoteObject(id: workout.uuid,
            sourceBundleID: workout.sourceRevision.source.bundleIdentifier,
            syncID: workout.metadata?[HKMetadataKeySyncIdentifier] as? String,
            syncVersion: workout.metadata?[HKMetadataKeySyncVersion] as? Int,
            parentWorkoutID: nil)
        guard let rideID = HealthExportReconciliation.ownImportRideID(object,
            expectedSource: HKSource.default().bundleIdentifier) else { return nil }
        // An unreadable archive is not evidence that the original is absent.
        return try RideArchiveStore.load().first { $0.rideID == rideID && $0.finalizedAt != nil }
    }

    func replayLibraryID(for workout: HKWorkout) throws -> String {
        if let original = try ownArchive(for: workout) { return "local-" + original.rideID.uuidString }
        return "health-" + workout.uuid.uuidString
    }

    private func originalPlaybackURL(_ entry: RideArchiveEntry) throws -> URL {
        guard let url = RideArchiveStore.gpxURL(for: entry),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, (info.fileSize ?? 0) > 0 else {
            throw NSError(domain: "BikeXercise.Health", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Lokale Originalfahrt vorhanden, aber ihre GPS-Datei fehlt. Keine Ersatzstrecke erzeugt."])
        }
        return url
    }

    // Both import paths use this synchronous main-actor write boundary. Re-read
    // the archive after any HealthKit await, before reading or writing a cache row.
    private func saveImported(_ incoming: LibraryRideRecord, route: Data?, workout: HKWorkout) throws -> RideArchiveEntry? {
        if let original = try ownArchive(for: workout) { return original }
        var record = incoming
        let old = try UnifiedRideStore.record(id: record.id)
        let oldRoute = try UnifiedRideStore.routeData(id: record.id)
        let preserved = HealthImportSyncPolicy.preservedRoute(route, previous: oldRoute)
        record.hasRoute = preserved != nil
        record.routeStatus = record.hasRoute ? nil : (record.routeStatus ?? old?.routeStatus)
        record.distance = HealthImportSyncPolicy.preservedMetric(record.distance, previous: old?.distance)
        record.duration = HealthImportSyncPolicy.preservedMetric(record.duration, previous: old?.duration)
        record.ascent = HealthImportSyncPolicy.preservedMetric(record.ascent, previous: old?.ascent)
        record.descent = HealthImportSyncPolicy.preservedMetric(record.descent, previous: old?.descent)
        record.calories = HealthImportSyncPolicy.preservedMetric(record.calories, previous: old?.calories)
        record.heartRate = HealthImportSyncPolicy.preservedMetric(record.heartRate, previous: old?.heartRate)
        record.cadence = HealthImportSyncPolicy.preservedMetric(record.cadence, previous: old?.cadence)
        record.power = HealthImportSyncPolicy.preservedMetric(record.power, previous: old?.power)
        record.maximumSpeed = HealthImportSyncPolicy.preservedMetric(record.maximumSpeed, previous: old?.maximumSpeed)
        try UnifiedRideStore.save(record, gpx: preserved)
        return nil
    }

    func load(_ workout: HKWorkout) async throws -> URL {
        // Check before the cache fast path, so an old Health row cannot mask
        // a known local original. Never delete or overwrite old rows here.
        if let original = try ownArchive(for: workout) { return try originalPlaybackURL(original) }
        let id = "health-" + workout.uuid.uuidString
        if let cached = try UnifiedRideStore.routeData(id: id), !cached.isEmpty {
            return try UnifiedRideStore.playbackURL(id: id)
        }
        let data: Data
        do {
            data = try await fetchRouteData(workout)
        } catch {
            // An original may have appeared while the route request was suspended.
            if let original = try ownArchive(for: workout) { return try originalPlaybackURL(original) }
            throw error
        }
        if let original = try saveImported(makeRecord(workout), route: data, workout: workout) {
            return try originalPlaybackURL(original)
        }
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
    @State private var selectedLibraryID: String?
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
                        importing = true; errorMessage = ""; selectedURL = nil; selectedLibraryID = nil
                        Task {
                            defer { importing = false }
                            do {
                                let url = try await library.load(workout)
                                selectedLibraryID = try library.replayLibraryID(for: workout)
                                selectedURL = url
                                showRide = true
                            }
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
            if let selectedURL { IndoorWorldView(mode: .route, sensors: sensors, initialRouteURL: selectedURL,
                                                libraryRouteID: selectedLibraryID) }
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
