import Foundation

enum RideSessionPhase: String, Codable {
    case idle
    case preparing
    case recording
    case paused
    case finishing
    case finished
    case recoveryRequired
}

struct RideSample: Codable, Equatable {
    let latitude: Double
    let longitude: Double
    let altitude: Double
    let horizontalAccuracy: Double
    let verticalAccuracy: Double
    let speedMetersPerSecond: Double
    let courseDegrees: Double
    let timestamp: Date
    let heartRateBpm: Int?
    let cadenceRpm: Int?
    let powerWatts: Int?
    let temperatureCelsius: Double?
    // Original accepted GPS metadata; absent in legacy recordings.
    let speedAccuracyMetersPerSecond: Double?
    let courseAccuracyDegrees: Double?
    let isSimulatedBySoftware: Bool?
    // Original sensor timing/provenance for future Health writes. A GPS fix
    // must not re-date a previously received measurement or echo Health data.
    let heartRateIsDirectBluetooth: Bool?
    let heartRateMeasuredStart: Date?
    let heartRateMeasuredEnd: Date?
    let cadenceMeasuredAt: Date?
    let powerMeasuredAt: Date?

    init(
        latitude: Double,
        longitude: Double,
        altitude: Double,
        horizontalAccuracy: Double,
        verticalAccuracy: Double,
        speedMetersPerSecond: Double,
        courseDegrees: Double,
        timestamp: Date,
        heartRateBpm: Int? = nil,
        cadenceRpm: Int? = nil,
        powerWatts: Int? = nil,
        temperatureCelsius: Double? = nil,
        speedAccuracyMetersPerSecond: Double? = nil,
        courseAccuracyDegrees: Double? = nil,
        isSimulatedBySoftware: Bool? = nil,
        heartRateIsDirectBluetooth: Bool? = nil,
        heartRateMeasuredStart: Date? = nil,
        heartRateMeasuredEnd: Date? = nil,
        cadenceMeasuredAt: Date? = nil,
        powerMeasuredAt: Date? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy
        self.speedMetersPerSecond = speedMetersPerSecond
        self.courseDegrees = courseDegrees
        self.timestamp = timestamp
        self.heartRateBpm = heartRateBpm
        self.cadenceRpm = cadenceRpm
        self.powerWatts = powerWatts
        self.temperatureCelsius = temperatureCelsius
        self.speedAccuracyMetersPerSecond = speedAccuracyMetersPerSecond
        self.courseAccuracyDegrees = courseAccuracyDegrees
        self.isSimulatedBySoftware = isSimulatedBySoftware
        self.heartRateIsDirectBluetooth = heartRateIsDirectBluetooth
        self.heartRateMeasuredStart = heartRateMeasuredStart
        self.heartRateMeasuredEnd = heartRateMeasuredEnd
        self.cadenceMeasuredAt = cadenceMeasuredAt
        self.powerMeasuredAt = powerMeasuredAt
    }
}

struct RideDurations: Equatable {
    let totalSeconds: TimeInterval
    let ridingSeconds: TimeInterval
    let pausedSeconds: TimeInterval
}

struct RideSessionSnapshot: Codable, Equatable {
    let schemaVersion: Int
    let rideID: UUID
    var phase: RideSessionPhase
    let startedAt: Date
    var stateChangedAt: Date
    var endedAt: Date?
    var accumulatedRidingSeconds: TimeInterval
    var accumulatedPausedSeconds: TimeInterval
    var distanceMeters: Double
    var maximumSpeedKmh: Double
    var latestSpeedKmh: Double
    var ascentMeters: Double
    var descentMeters: Double
    var samples: [RideSample]
    // Optional for v1 snapshots written before raw evidence capture.
    var healthSpeedEvidence: HealthRideSpeedCapture? = nil
    // Legacy snapshots intentionally retain unknown pause provenance.
    var healthPauseTimeline: HealthRidePauseTimeline? = nil
    // Missing means unknown, including legacy and automatic day recordings.
    var healthActivityOrigin: HealthRideActivityOrigin? = nil
}

/// Gate periodic persistence by monotonic attempt time, not successful writes.
/// Forced transitions still attempt persistence immediately.
struct RidePersistenceCadence {
    private var lastAttemptUptime: TimeInterval?

    mutating func beginAttempt(force: Bool, uptime: TimeInterval) -> Bool {
        guard uptime.isFinite, uptime >= 0 else { return false }
        if !force, let previous = lastAttemptUptime, uptime - previous < 5 { return false }
        lastAttemptUptime = uptime
        return true
    }

    mutating func reset() { lastAttemptUptime = nil }
}

/// Pending archive retries have their own budget, independent of GPS saves.
/// Explicit stop/export can retry now; an automatic GPS/foreground tick cannot
/// turn an archive failure into an unrestricted loop of forced writes.
struct RideArchiveRetryGate {
    private var rideID: UUID?
    private var cadence = RidePersistenceCadence()

    mutating func begin(rideID: UUID, automatic: Bool, uptime: TimeInterval) -> Bool {
        if self.rideID != rideID {
            self.rideID = rideID
            cadence.reset()
        }
        return cadence.beginAttempt(force: !automatic, uptime: uptime)
    }

    static func needsWarning(archiveAwaitingSave: Bool, persistenceFailed: Bool) -> Bool {
        archiveAwaitingSave || persistenceFailed
    }
}

/// Owns all ride state transitions, timers, metrics and the recoverable on-disk snapshot.
/// LocationCore supplies measurements but never changes the state independently.
final class RideSessionEngine {
    private(set) var snapshot: RideSessionSnapshot?
    private(set) var lastPersistenceUnderlyingError: NSError?
    private(set) var lastPersistenceError: String? {
        didSet { lastPersistenceUnderlyingError = nil }
    }

    private let storeURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private(set) var lastPersistedAt: Date?
    private var persistenceCadence = RidePersistenceCadence()
    private let persistenceUptime: () -> TimeInterval
    private let writeSnapshot: (Data, URL) throws -> Void

    var phase: RideSessionPhase { snapshot?.phase ?? .idle }
    var hasRecovery: Bool { phase == .recoveryRequired }
    /// A completed session is still authoritative until the archive write succeeds.
    var hasPendingArchive: Bool { phase == .finished && !samples.isEmpty }
    var samples: [RideSample] { snapshot?.samples ?? [] }

    init(storeURL: URL? = nil, now: Date = Date(),
         persistenceUptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         writeSnapshot: @escaping (Data, URL) throws -> Void = { data, url in
             try data.write(to: url, options: .atomic)
         }) {
        self.storeURL = storeURL ?? Self.defaultStoreURL()
        self.persistenceUptime = persistenceUptime
        self.writeSnapshot = writeSnapshot
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        decoder.dateDecodingStrategy = .millisecondsSince1970
        loadRecoverableSession(now: now)
    }

    @discardableResult
    func start(now: Date = Date(), outdoorCycling: Bool = false,
               physicalDevice: Bool = true) -> RideSessionSnapshot? {
        if let snapshot, hasPendingArchive { return snapshot }
        if let snapshot {
            // A completed empty session is the same explicit discard case
            // as finishSession; no active/recoverable session may be replaced.
            guard snapshot.phase == .finished, snapshot.samples.isEmpty else {
                lastPersistenceError = "Vorherige Sitzung muss zuerst gesichert werden"
                return nil
            }
            guard clearFinalizedSession(matching: snapshot) else { return nil }
        }
        do {
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            guard ownershipEvidence().permitsPersistence(rideID: nil) else {
                lastPersistenceError = "Neue Fahrt gesperrt: vorhandene Sitzungsdatei nicht eindeutig frei"
                return nil
            }
        } catch {
            lastPersistenceError = error.localizedDescription
            lastPersistenceUnderlyingError = error as NSError
            return nil
        }
        let newRideID = UUID()
        let newSnapshot = RideSessionSnapshot(
            schemaVersion: 1,
            rideID: newRideID,
            phase: .recording,
            startedAt: now,
            stateChangedAt: now,
            endedAt: nil,
            accumulatedRidingSeconds: 0,
            accumulatedPausedSeconds: 0,
            distanceMeters: 0,
            maximumSpeedKmh: 0,
            latestSpeedKmh: 0,
            ascentMeters: 0,
            descentMeters: 0,
            samples: [],
            healthSpeedEvidence: HealthRideSpeedCapture(),
            healthPauseTimeline: HealthRidePauseTimeline(startedAt: now),
            healthActivityOrigin: outdoorCycling
                ? .explicitCycling(rideID: newRideID, startedAt: now, physicalDevice: physicalDevice) : nil
        )
        snapshot = newSnapshot
        persist(force: true, now: now)
        guard lastPersistenceError == nil else {
            // Do not announce a recording whose first durable write failed.
            // A file that may have survived is protected by the next ownership check.
            snapshot = nil
            return nil
        }
        return newSnapshot
    }

    func pause(now: Date = Date()) {
        guard phase == .recording else { return }
        snapshot?.healthPauseTimeline?.pause(at: now)
        snapshot?.healthSpeedEvidence?.closeRecordingInterval(at: now)
        advanceCurrentPhase(to: now)
        snapshot?.phase = .paused
        snapshot?.latestSpeedKmh = 0
        snapshot?.stateChangedAt = now
        persist(force: true, now: now)
    }

    func resume(now: Date = Date()) {
        guard phase == .paused || phase == .recoveryRequired else { return }
        if phase == .recoveryRequired {
            snapshot?.healthPauseTimeline?.markUnknownInterruption()
            snapshot?.healthActivityOrigin?.exclude(.unknownInterruption)
        }
        else { snapshot?.healthPauseTimeline?.resume(at: now) }
        snapshot?.healthSpeedEvidence?.beginRecordingInterval()
        advanceCurrentPhase(to: now)
        snapshot?.phase = .recording
        snapshot?.stateChangedAt = now
        persist(force: true, now: now)
    }

    @discardableResult
    func finish(now: Date = Date()) -> RideSessionSnapshot? {
        guard snapshot != nil,
              phase == .recording || phase == .paused || phase == .recoveryRequired else {
            return snapshot
        }
        if phase == .recording { snapshot?.healthSpeedEvidence?.closeRecordingInterval(at: now) }
        snapshot?.healthPauseTimeline?.finish(at: now)
        advanceCurrentPhase(to: now)
        snapshot?.phase = .finishing
        snapshot?.latestSpeedKmh = 0
        snapshot?.stateChangedAt = now
        persist(force: true, now: now)
        snapshot?.phase = .finished
        snapshot?.endedAt = now
        persist(force: true, now: now)
        return snapshot
    }

    // Capture the raw observation separately from the visible route/metrics.
    // Called even for a fix that the GPX geometry or speed filter will reject.
    func captureRawHealthSpeed(speedMetersPerSecond: Double, speedAccuracyMetersPerSecond: Double?,
                               horizontalAccuracyMeters: Double, softwareSimulated: Bool?,
                               timestamp: Date, receivedAt: Date, includeBoundaryFix: Bool = false) {
        guard phase == .recording, let intervalStart = snapshot?.stateChangedAt,
              let startedAt = snapshot?.startedAt, timestamp >= startedAt else { return }
        if softwareSimulated == true { snapshot?.healthActivityOrigin?.exclude(.softwareSimulation) }
        snapshot?.healthSpeedEvidence?.observe(
            speedMetersPerSecond: speedMetersPerSecond,
            speedAccuracyMetersPerSecond: speedAccuracyMetersPerSecond,
            horizontalAccuracyMeters: horizontalAccuracyMeters,
            softwareSimulated: softwareSimulated,
            timestamp: timestamp, intervalStart: intervalStart, receivedAt: receivedAt,
            includeBoundaryFix: includeBoundaryFix
        )
    }

    func markHealthSpeedCoverageGap() {
        guard phase == .recording else { return }
        snapshot?.healthSpeedEvidence?.markCoverageGap()
    }

    func excludeHealthActivity(_ reason: HealthRideActivityOrigin.Exclusion, now: Date = Date()) {
        guard phase == .recording || phase == .paused,
              let origin = snapshot?.healthActivityOrigin, !origin.exclusions.contains(reason) else { return }
        snapshot?.healthActivityOrigin?.exclude(reason)
        persist(force: true, now: now)
    }

    // Persist rejected-only batches too, after existing GPX updates, without
    // changing the session's five-second write cadence.
    func persistHealthSpeedEvidenceIfDue(now: Date) {
        guard phase == .recording, snapshot?.healthSpeedEvidence != nil else { return }
        persist(force: false, now: now)
    }

    @discardableResult
    func append(_ sample: RideSample, now: Date = Date()) -> Bool {
        guard phase == .recording,
              sample.horizontalAccuracy >= 0,
              sample.horizontalAccuracy < 40,
              abs(sample.timestamp.timeIntervalSince(now)) < 20,
              sample.speedMetersPerSecond < 0 || sample.speedMetersPerSecond <= 35 else {
            return false
        }

        if let last = snapshot?.samples.last {
            let seconds = sample.timestamp.timeIntervalSince(last.timestamp)
            guard seconds > 0 else { return false }
            let distance = Self.distanceMeters(from: last, to: sample)
            guard distance >= 3, distance < 300 else { return false }
            let derivedSpeed = distance / seconds
            let measuredSpeed = sample.speedMetersPerSecond >= 0
                ? sample.speedMetersPerSecond
                : derivedSpeed
            guard measuredSpeed <= 35, derivedSpeed <= 35 else { return false }
            let latestSpeedKmh = max(0, measuredSpeed * 3.6)
            let previousMaximumSpeedKmh = snapshot?.maximumSpeedKmh ?? 0
            snapshot?.distanceMeters += distance
            snapshot?.latestSpeedKmh = latestSpeedKmh
            snapshot?.maximumSpeedKmh = max(previousMaximumSpeedKmh, latestSpeedKmh)
            if sample.verticalAccuracy >= 0, sample.verticalAccuracy < 30,
               last.verticalAccuracy >= 0, last.verticalAccuracy < 30 {
                let change = sample.altitude - last.altitude
                if change >= 1 { snapshot?.ascentMeters += change }
                if change <= -1 { snapshot?.descentMeters += abs(change) }
            }
        } else {
            let initialSpeed = sample.speedMetersPerSecond >= 0
                ? sample.speedMetersPerSecond * 3.6
                : 0
            snapshot?.latestSpeedKmh = initialSpeed
            snapshot?.maximumSpeedKmh = initialSpeed
        }
        snapshot?.samples.append(sample)
        persist(force: false, now: now)
        return true
    }

    func durations(at now: Date = Date()) -> RideDurations {
        guard let snapshot else {
            return RideDurations(totalSeconds: 0, ridingSeconds: 0, pausedSeconds: 0)
        }
        let end = snapshot.endedAt ?? now
        let total = max(0, end.timeIntervalSince(snapshot.startedAt))
        var riding = snapshot.accumulatedRidingSeconds
        var paused = snapshot.accumulatedPausedSeconds
        let current = max(0, end.timeIntervalSince(snapshot.stateChangedAt))
        if snapshot.phase == .recording { riding += current }
        if snapshot.phase == .paused || snapshot.phase == .recoveryRequired { paused += current }
        return RideDurations(
            totalSeconds: total,
            ridingSeconds: max(0, min(riding, total)),
            pausedSeconds: max(0, min(paused, total))
        )
    }

    /// Re-read durable ownership before an archive removal; an unreadable
    /// snapshot is not evidence that the corresponding ride is absent.
    func ownershipEvidence() -> RideSessionOwnershipEvidence {
        RideSessionOwnershipEvidence.assess(storeURL: storeURL, inMemoryRideID: snapshot?.rideID, decodeRideID: { bytes in
            let loaded = try decoder.decode(RideSessionSnapshot.self, from: bytes)
            guard loaded.schemaVersion == 1 else {
                throw NSError(domain: "BikeXercise.SessionOwnership", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Unbekannte Sitzungsdatei"])
            }
            return loaded.rideID
        })
    }

    /// Finalization is retryable, but may not publish a finished archive or
    /// discard the only copy of accepted samples after a failed session save.
    func requireDurableFinishedSnapshot(now: Date) throws {
        guard let snapshot, snapshot.phase == .finished, snapshot.endedAt != nil,
              ownershipEvidence() == .verified([snapshot.rideID]) else {
            throw NSError(domain: "BikeXercise.SessionArchive", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Abgeschlossene Sitzungsidentität unklar"])
        }
        if DurableRideSnapshotVerification.verify(expected: snapshot, storeURL: storeURL,
                                                    encoder: encoder, decoder: decoder) {
            return
        }
        persist(force: true, now: now)
        guard lastPersistenceError == nil,
              DurableRideSnapshotVerification.verify(expected: snapshot, storeURL: storeURL,
                                                     encoder: encoder, decoder: decoder) else {
            var details: [String: Any] = [NSLocalizedDescriptionKey: lastPersistenceError ?? "Abgeschlossene Sitzung nicht dauerhaft bestätigt"]
            if let cause = lastPersistenceUnderlyingError { details[NSUnderlyingErrorKey] = cause }
            throw NSError(domain: "BikeXercise.SessionArchive", code: 2, userInfo: details)
        }
    }

    func persistNow(now: Date = Date()) {
        persist(force: true, now: now)
    }

    /// A successful archive write does not authorize clearing a different
    /// generation of the same ride. Re-read the exact durable snapshot without
    /// repairing or rewriting it, immediately before the serialized clear.
    @discardableResult
    func clearFinalizedSession(matching expected: RideSessionSnapshot) -> Bool {
        guard expected.phase == .finished, expected.endedAt != nil,
              snapshot == expected,
              DurableRideSnapshotVerification.verify(expected: expected, storeURL: storeURL,
                                                     encoder: encoder, decoder: decoder) else {
            lastPersistenceError = "Archivierte Sitzung stimmt nicht mehr mit den Originaldaten überein"
            return false
        }
        return clearPersistedSession()
    }

    @discardableResult
    func clearPersistedSession() -> Bool {
        guard ownershipEvidence() == .verified(Set([snapshot?.rideID].compactMap { $0 })) else {
            lastPersistenceError = "Sitzungsdatei gehört nicht eindeutig zur aktuellen Fahrt"
            return false
        }
        do {
            try RideSessionFileClearPolicy.removePersistedFile(at: storeURL)
            snapshot = nil
            lastPersistedAt = nil
            persistenceCadence.reset()
            lastPersistenceError = nil
            return true
        } catch {
            lastPersistenceError = error.localizedDescription
            lastPersistenceUnderlyingError = error as NSError
            return false
        }
    }

    private func advanceCurrentPhase(to now: Date) {
        guard let current = snapshot else { return }
        let delta = max(0, now.timeIntervalSince(current.stateChangedAt))
        if current.phase == .recording {
            snapshot?.accumulatedRidingSeconds += delta
        } else if current.phase == .paused || current.phase == .recoveryRequired {
            snapshot?.accumulatedPausedSeconds += delta
        }
    }

    private func persist(force: Bool, now: Date) {
        guard let snapshot else { return }
        let uptime = persistenceUptime()
        guard uptime.isFinite, uptime >= 0 else {
            lastPersistenceError = "Sitzungssicherung: monotone Zeit nicht verfügbar"
            return
        }
        // Reserve the interval before any expensive ownership read or write, even on failure.
        guard persistenceCadence.beginAttempt(force: force, uptime: uptime) else { return }
        do {
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            guard ownershipEvidence().permitsPersistence(rideID: snapshot.rideID) else {
                lastPersistenceError = "Sitzungsdatei gehört nicht eindeutig zur aktuellen Fahrt"
                return
            }
            try writeSnapshot(encoder.encode(snapshot), storeURL)
            lastPersistedAt = now
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = error.localizedDescription
            lastPersistenceUnderlyingError = error as NSError
        }
    }

    private func loadRecoverableSession(now: Date) {
        guard FileManager.default.fileExists(atPath: storeURL.path) else { return }
        do {
            let parent = try FileManager.default.attributesOfItem(atPath: storeURL.deletingLastPathComponent().path)
            let file = try FileManager.default.attributesOfItem(atPath: storeURL.path)
            guard parent[.type] as? FileAttributeType == .typeDirectory,
                  file[.type] as? FileAttributeType == .typeRegular else {
                lastPersistenceError = "Sitzungsdatei nicht regulär"
                return
            }
            var loaded = try decoder.decode(
                RideSessionSnapshot.self,
                from: Data(contentsOf: storeURL)
            )
            guard loaded.schemaVersion == 1 else {
                throw NSError(
                    domain: "Streckenschmiede.RideSession",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Unbekannte Sitzungsdatei"]
                )
            }
            if loaded.phase == .idle { return }
            if loaded.phase == .finished || loaded.phase == .finishing {
                // Keep empty completed snapshots identifiable as well.
                // Crash between finish and archive must never reopen the ride or
                // count the subsequent downtime as extra activity.
                loaded.phase = .finished
                loaded.endedAt = loaded.endedAt ?? loaded.stateChangedAt
                loaded.latestSpeedKmh = 0
                snapshot = loaded
                persist(force: true, now: now)
                return
            }
            let lastValidActivity = min(now, loaded.samples.last?.timestamp ?? loaded.stateChangedAt)
            if loaded.phase == .recording {
                loaded.accumulatedRidingSeconds += max(
                    0,
                    lastValidActivity.timeIntervalSince(loaded.stateChangedAt)
                )
                loaded.accumulatedPausedSeconds += max(
                    0,
                    now.timeIntervalSince(lastValidActivity)
                )
            } else {
                loaded.accumulatedPausedSeconds += max(
                    0,
                    now.timeIntervalSince(loaded.stateChangedAt)
                )
            }
            // A crash/relaunch cannot certify observation coverage in the interruption.
            loaded.healthSpeedEvidence?.markCoverageGap()
            loaded.healthPauseTimeline?.markUnknownInterruption()
            loaded.phase = .recoveryRequired
            loaded.latestSpeedKmh = 0
            loaded.stateChangedAt = now
            loaded.endedAt = nil
            snapshot = loaded
            persist(force: true, now: now)
        } catch {
            lastPersistenceError = error.localizedDescription
            lastPersistenceUnderlyingError = error as NSError
        }
    }

    private static func defaultStoreURL() -> URL {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("Streckenschmiede", isDirectory: true)
            .appendingPathComponent("active-ride-v1.json", isDirectory: false)
    }

    private static func distanceMeters(from start: RideSample, to end: RideSample) -> Double {
        let radius = 6_371_000.0
        let latitude1 = start.latitude * .pi / 180
        let latitude2 = end.latitude * .pi / 180
        let latitudeDelta = (end.latitude - start.latitude) * .pi / 180
        let longitudeDelta = (end.longitude - start.longitude) * .pi / 180
        let a = sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(latitude1) * cos(latitude2)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}

/// Only a regular active-session file may be removed. Missing is success;
/// an inaccessible, symlink or directory path is not. The session owner
/// clears in-memory state only after this returns.
enum RideSessionFileClearPolicy {
    private static func isMissing(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == NSCocoaErrorDomain
            && (e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError)
    }

    static func removePersistedFile(at url: URL, fileManager: FileManager = .default) throws {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try fileManager.attributesOfItem(atPath: url.path) }
        catch { if isMissing(error) { return }; throw error }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw NSError(domain: "BikeXercise.SessionClear", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Aktive Sitzungsdatei hat einen unerwarteten Dateityp"])
        }
        do { try fileManager.removeItem(at: url) }
        catch { if isMissing(error) { return }; throw error }
    }
}
