import Foundation

/// Policy only. RideTracker and RideSessionEngine continue to own recording,
/// persistence, authorization callbacks and location updates.
enum OutdoorRecordingMode: String, Codable { case automatic, manual }
enum OutdoorRecordingPhase: Equatable { case idle, active, paused, recovery, pendingArchive }
enum OutdoorRecordingEvent: Equatable { case automaticTick, explicitStart, explicitResumeRecovery, explicitStop, modeChanged }
enum OutdoorRecordingAction: Equatable {
    case none, start, resumeRecovery, archive, requireAuthorization, requireRecoveryDecision, requireArchiveRetry
}
struct OutdoorRecordingContext {
    var mode: OutdoorRecordingMode
    var phase: OutdoorRecordingPhase
    var authorized: Bool
    var startedAt: Date?
    var manuallyStoppedAt: Date?
    var now: Date
}
enum OutdoorRecordingPolicy {
    static func decide(_ event: OutdoorRecordingEvent, _ context: OutdoorRecordingContext,
                       calendar: Calendar = .autoupdatingCurrent) -> OutdoorRecordingAction {
        let c = context
        // Settings changes must not implicitly start, finish or erase a ride.
        if event == .modeChanged { return .none }
        if event == .explicitStop {
            switch c.phase {
            case .active, .paused, .recovery: return .archive
            case .pendingArchive: return .requireArchiveRetry
            case .idle: return .none
            }
        }
        // A failed save is a barrier: a new engine.start would replace the snapshot.
        if c.phase == .pendingArchive { return .requireArchiveRetry }
        if event == .explicitResumeRecovery {
            guard c.phase == .recovery else { return .none }
            return c.authorized ? .resumeRecovery : .requireAuthorization
        }
        if event == .explicitStart {
            if c.phase == .recovery { return .requireRecoveryDecision }
            guard c.phase == .idle else { return .none }
            return c.authorized ? .start : .requireAuthorization
        }
        guard c.mode == .automatic, c.authorized else { return .none }
        // Preserve the existing automatic daily-stop policy. A later day may
        // restart automatic mode, but NEVER manual mode. Future stop timestamps
        // (clock moved back) are conservatively kept blocked.
        if let stop = c.manuallyStoppedAt,
           stop > c.now || calendar.isDate(stop, inSameDayAs: c.now) { return .none }
        let rollover = c.startedAt.map { $0 <= c.now && !calendar.isDate($0, inSameDayAs: c.now) } ?? false
        switch c.phase {
        case .idle: return .start
        case .active, .paused: return rollover ? .archive : .none
        case .recovery: return rollover ? .archive : .resumeRecovery
        case .pendingArchive: return .requireArchiveRetry
        }
    }
}
