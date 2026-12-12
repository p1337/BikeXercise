import Foundation
import CoreLocation

struct LibraryTrainingSample: Codable {
    let elapsed: Double
    let distance: Double
    let speed: Double?
    let heartRate: Double?
    let cadence: Double?
    let power: Double?
}

/// No coordinates: a trainer session references an existing route, or a plan.
/// All sensor samples are local; no synthetic GPS track is generated.
struct LibraryTrainingSession: Codable, Identifiable {
    let id: UUID
    let routeID: String?
    let title: String
    let mode: String
    let startedAt: Date
    var endedAt: Date
    var activeSeconds: Double = 0
    var distance: Double = 0
    var completed = false
    var closed = false
    var samples: [LibraryTrainingSample] = []
    var ghostCapture: GhostTrainingCapture? = nil
    var averagePower: Double? { average(samples.compactMap(\.power)) }
    var averageHeartRate: Double? { average(samples.compactMap(\.heartRate)) }
    var averageCadence: Double? { average(samples.compactMap(\.cadence)) }
    private func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

struct LibraryTrainingRecorder {
    private(set) var session: LibraryTrainingSession?
    private var lastUptime: Double?
    private var lastSave: Double = 0
    private var lastSample: Double = -5

    mutating func begin(routeID: String?, title: String, mode: String, now: Date = Date(),
                        ghostRoute: GhostTrainingRoute? = nil) {
        session = LibraryTrainingSession(id: UUID(), routeID: routeID, title: title, mode: mode,
            startedAt: now, endedAt: now)
        session?.ghostCapture = ghostRoute.map { GhostTrainingCapture(route: $0) }
        lastUptime = ProcessInfo.processInfo.systemUptime
        lastSave = 0
        lastSample = -5
    }

    mutating func recordGhost(_ observation: GhostTrainingObservation?) {
        session?.ghostCapture?.record(observation)
    }

    /// Called by the existing timers, not a second simulation loop. Checkpoint
    /// every 15 active seconds; ignore suspension gaps and paused intervals.
    mutating func tick(active: Bool, distance: Double?, speed: Double?, heartRate: Double?,
                       cadence: Double?, power: Double?, now: Date = Date()) throws {
        guard var value = session else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let dt = min(2, max(0, uptime - (lastUptime ?? uptime)))
        lastUptime = uptime
        guard active else { return }
        value.activeSeconds += dt
        value.endedAt = now
        if let distance, distance.isFinite { value.distance = max(value.distance, distance) }
        else if let speed, speed.isFinite, speed >= 0 { value.distance += speed / 3.6 * dt }
        if value.activeSeconds - lastSample >= 5 {
            value.samples.append(LibraryTrainingSample(elapsed: value.activeSeconds, distance: value.distance,
                speed: valid(speed), heartRate: valid(heartRate), cadence: valid(cadence), power: valid(power)))
            lastSample = value.activeSeconds
        }
        session = value
        if value.activeSeconds - lastSave >= 15 {
            try UnifiedRideStore.saveTraining(value)
            lastSave = value.activeSeconds
        }
    }

    mutating func finish(distance: Double? = nil, completed: Bool = false, now: Date = Date()) throws {
        guard var value = session else { return }
        if let distance, distance.isFinite { value.distance = max(value.distance, distance) }
        value.endedAt = now
        value.completed = completed
        value.closed = true
        session = value
        if value.activeSeconds >= 1 { try UnifiedRideStore.saveTraining(value) }
        session = nil
        lastUptime = nil
    }

    private func valid(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}

/// Direction-sensitive and deliberately conservative: nearby parallel routes
/// or different endpoints should stay separate. Original tracks are untouched.
enum LibraryRouteMatcher {
    struct Shape {
        let length: Double
        let points: [CLLocationCoordinate2D]
    }

    static func shape(_ coordinates: [CLLocationCoordinate2D]) -> Shape? {
        guard coordinates.count >= 2 else { return nil }
        var distances = [0.0]
        for i in 1..<coordinates.count {
            distances.append(distances[i-1] + meters(coordinates[i-1], coordinates[i]))
        }
        guard let length = distances.last, length >= 300, length.isFinite else { return nil }
        var result: [CLLocationCoordinate2D] = []
        var index = 1
        for step in 0...40 {
            let target = length * Double(step) / 40
            while index < distances.count - 1 && distances[index] < target { index += 1 }
            let a = coordinates[index-1], b = coordinates[index]
            let f = min(1, max(0, (target - distances[index-1]) / max(0.001, distances[index] - distances[index-1])))
            result.append(CLLocationCoordinate2D(latitude: a.latitude + (b.latitude-a.latitude)*f,
                longitude: a.longitude + (b.longitude-a.longitude)*f))
        }
        return Shape(length: length, points: result)
    }

    static func matches(_ a: Shape, _ b: Shape) -> Bool {
        guard abs(a.length-b.length) <= max(100, a.length * 0.05),
              let startA = a.points.first, let startB = b.points.first,
              let endA = a.points.last, let endB = b.points.last,
              meters(startA,startB) <= 80, meters(endA,endB) <= 80 else { return false }
        let deviations = zip(a.points,b.points).map { meters($0.0,$0.1) }.sorted()
        return deviations[deviations.count/2] <= 25 && deviations[Int(Double(deviations.count-1)*0.90)] <= 65
            && (deviations.last ?? .infinity) <= 120
    }

    private static func meters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
