import Foundation

struct GhostLiveObservation {
    let coordinate: GhostCoordinate?
    let horizontalAccuracy: Double?
    let fixTimestamp: Double?
    let now: Double
    let totalSeconds: Double
    let activeSeconds: Double
    let paused: Bool
    let course: Double?
    var finishRequested = false
}

struct GhostLiveFrame {
    enum State: Equatable { case waitingStart, running, paused, finished, unavailable(String) }
    struct Comparison: Identifiable {
        let id: String
        let role: GhostReferenceSet.Role
        let coordinate: GhostCoordinate
        let heading: Double
        let timeDifference: Double
        let distanceDifference: Double
        let referenceFinished: Bool
    }
    let state: State
    let basis: GhostTimeBasis
    let comparisons: [Comparison]
    let progressMeters: Double?
    let comparisonSeconds: Double?
}

/// A session is owned by one exact route/replay revision. The caller creates
/// a new value on reference changes and actual restarts, never on a UI tick.
struct GhostLiveComparisonSession {
    private let references: GhostReferenceSet
    private var totalOrigin: Double?
    private var activeOrigin: Double?
    private var previousTotal: Double?
    private var previousActive: Double?
    private var progress = 0.0
    private var lastFixTimestamp: Double?
    private var lastCoordinate: GhostCoordinate?
    private var frozenFinishSeconds: Double?
    private var invalidClock = false

    init(references: GhostReferenceSet) { self.references = references }

    mutating func update(_ observation: GhostLiveObservation) -> GhostLiveFrame {
        let o = observation
        guard o.now.isFinite, o.totalSeconds.isFinite, o.activeSeconds.isFinite,
              o.totalSeconds >= 0, o.activeSeconds >= 0,
              o.activeSeconds <= o.totalSeconds + 0.01 else {
            invalidClock = true
            return frame(.unavailable("Vergleichszeit nicht verfügbar."), seconds: nil)
        }
        if let total = previousTotal, let active = previousActive,
           (o.totalSeconds < total || o.activeSeconds < active) { invalidClock = true }
        previousTotal = o.totalSeconds
        previousActive = o.activeSeconds
        guard !invalidClock else {
            return frame(.unavailable("Zeitbasis geändert. Ghost bei der nächsten Nachfahrt neu starten."), seconds: nil)
        }
        if let final = frozenFinishSeconds { return frame(.finished, seconds: final) }
        if totalOrigin != nil, o.paused, !o.finishRequested {
            return frame(.paused, seconds: seconds(for: o))
        }
        guard let coordinate = o.coordinate, coordinate.valid,
              let accuracy = o.horizontalAccuracy, accuracy.isFinite, (0...30).contains(accuracy),
              let timestamp = o.fixTimestamp, timestamp.isFinite,
              o.now - timestamp >= -1, o.now - timestamp <= 5 else {
            return frame(.unavailable("GPS/Position noch nicht ausreichend genau oder aktuell."), seconds: nil)
        }
        if let previous = lastFixTimestamp {
            guard timestamp >= previous else {
                return frame(.unavailable("Verspätete Positionsmessung."), seconds: nil)
            }
            if timestamp == previous {
                guard coordinate == lastCoordinate else {
                    return frame(.unavailable("Widersprüchliche Positionsmessung."), seconds: nil)
                }
                return frame(.running, seconds: seconds(for: o))
            }
        }
        if totalOrigin == nil {
            guard !o.paused,
                  coordinate.meters(to: references.route.points[0]) <= 18,
                  let initial = references.route.project(coordinate, from: 0, through: min(18, references.route.length),
                      maximumCrossTrack: 15, course: o.course), initial.meters <= 18 else {
                return frame(.waitingStart, seconds: nil)
            }
            totalOrigin = o.totalSeconds
            activeOrigin = o.activeSeconds
            progress = 0
            lastFixTimestamp = timestamp
            lastCoordinate = coordinate
            return frame(.running, seconds: 0)
        }
        let elapsed = max(0, timestamp - (lastFixTimestamp ?? timestamp))
        // After a long gap, require reacquisition near the last confirmed
        // progress. A distant point does not prove which loop/leg was ridden.
        let advance = elapsed > 15 ? 30 : max(25, min(5, elapsed) * 50)
        guard let projected = references.route.project(coordinate,
                from: max(0, progress - 12), through: min(references.route.length, progress + advance),
                maximumCrossTrack: 18, course: o.course), projected.meters >= progress - 12 else {
            return frame(.unavailable("Abseits der Vergleichsstrecke oder Fortschritt nicht eindeutig."), seconds: nil)
        }
        progress = max(progress, projected.meters)
        lastFixTimestamp = timestamp
        lastCoordinate = coordinate
        guard let seconds = seconds(for: o) else { return frame(.waitingStart, seconds: nil) }
        if progress >= references.route.length - 2,
           coordinate.meters(to: references.route.points[references.route.points.count - 1]) <= 8 {
            progress = references.route.length
            frozenFinishSeconds = seconds
            return frame(.finished, seconds: seconds)
        }
        return frame(.running, seconds: seconds)
    }

    private func seconds(for observation: GhostLiveObservation) -> Double? {
        guard let totalOrigin, let activeOrigin else { return nil }
        let value = references.basis == .active
            ? observation.activeSeconds - activeOrigin : observation.totalSeconds - totalOrigin
        return value.isFinite && value >= 0 ? value : nil
    }

    private func frame(_ state: GhostLiveFrame.State, seconds: Double?) -> GhostLiveFrame {
        let comparisons: [GhostLiveFrame.Comparison]
        if let seconds {
            comparisons = references.entries.map { entry in
                let reference = entry.reference
                let meters = reference.meters(at: seconds)
                return .init(id: entry.id, role: entry.role,
                    coordinate: references.route.coordinate(at: meters),
                    heading: references.route.heading(at: meters),
                    timeDifference: seconds - reference.seconds(at: progress),
                    distanceDifference: progress - meters,
                    referenceFinished: seconds >= reference.duration)
            }
        } else { comparisons = [] }
        return .init(state: state, basis: references.basis, comparisons: comparisons,
                     progressMeters: totalOrigin == nil ? nil : progress, comparisonSeconds: seconds)
    }
}

/// Explicit phase transitions share the existing view/ride lifecycle. Total
/// time keeps pauses; active time freezes them. Monotonic uptime avoids clock
/// changes and there is no second simulation or recording timer.
struct GhostReplayClock {
    private var beganAt: Double?
    private var lastUptime: Double?
    private var wasRunning = false
    private(set) var total = 0.0
    private(set) var active = 0.0
    private(set) var valid = true

    mutating func start(at uptime: Double) {
        self = Self()
        guard uptime.isFinite, uptime >= 0 else { valid = false; return }
        beganAt = uptime
        lastUptime = uptime
        wasRunning = true
    }

    mutating func update(at uptime: Double, running: Bool) {
        guard valid, let beganAt, let previous = lastUptime else { return }
        guard uptime.isFinite, uptime >= previous else { valid = false; return }
        if wasRunning { active += uptime - previous }
        total = uptime - beganAt
        lastUptime = uptime
        wasRunning = running
    }
}
