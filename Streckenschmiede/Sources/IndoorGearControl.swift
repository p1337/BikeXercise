import Foundation

/// Shared touch/Click input timing for software-only gear preselection.
/// This type neither controls a trainer nor changes measured power or ride speed.
/// Source identifiers must include the input device/session and button, so a
/// release from one controller cannot release another controller's held button.
struct IndoorGearControl: Sendable {
    struct Step: Equatable, Sendable {
        let fromGear: Int
        let toGear: Int
        let direction: ClickShiftDirection
        let ratio: Double
        /// Actual same-direction changes in the current short feedback sequence.
        let sequenceSteps: Int
    }

    private struct Hold: Sendable {
        let direction: ClickShiftDirection
        let startedAt: TimeInterval
    }

    private var engine: ClickGearEngine
    private var holds: [String: Hold] = [:]
    private var expiredSources: Set<String> = []
    private var activeDirection: ClickShiftDirection?
    private var nextRepeatAt: TimeInterval?
    private var lastObservedAt: TimeInterval?
    private var feedbackDirection: ClickShiftDirection?
    private var feedbackAt: TimeInterval?
    private var feedbackSteps = 0
    private let holdDelay: TimeInterval
    private let repeatInterval: TimeInterval
    private let maximumHoldDuration: TimeInterval

    var selectedGear: Int { engine.acceptedGear ?? engine.configuration.startGear }
    var count: Int { engine.configuration.count }
    var ratio: Double { engine.configuration.ratios[selectedGear - 1] }

    init(
        ratios: [Double],
        selectedGear: Int? = nil,
        holdDelay: TimeInterval = 0.6,
        repeatInterval: TimeInterval = 0.3,
        maximumHoldDuration: TimeInterval = 10
    ) throws {
        guard holdDelay.isFinite, holdDelay >= 0.3,
              repeatInterval.isFinite, repeatInterval >= 0.3,
              maximumHoldDuration.isFinite,
              maximumHoldDuration > holdDelay else { throw ClickGearError.invalidTiming }
        var configuration = ClickGearConfiguration.standard
        configuration.ratios = ratios
        configuration.startGear = selectedGear ?? max(1, ratios.count / 2)
        engine = try ClickGearEngine(configuration: configuration)
        self.holdDelay = holdDelay
        self.repeatInterval = repeatInterval
        self.maximumHoldDuration = maximumHoldDuration
    }

    /// `nil` means release/neutral. Duplicate down events do not produce extra
    /// steps or prolong the lost-release watchdog. All times use one monotonic
    /// clock (for example ProcessInfo.processInfo.systemUptime).
    @discardableResult
    mutating func handle(
        source: String,
        direction: ClickShiftDirection?,
        at now: TimeInterval
    ) -> Step? {
        guard observe(now), !source.isEmpty else { return nil }
        guard let direction else {
            holds.removeValue(forKey: source)
            expiredSources.remove(source)
            // Releasing an opposing input may leave another button held. Arm
            // its delay afresh; a release by itself must never shift a gear.
            return reconcile(at: now, allowImmediateStep: false)
        }
        guard !expiredSources.contains(source) else { return nil }
        guard holds[source]?.direction != direction else { return nil }
        holds[source] = Hold(direction: direction, startedAt: now)
        return reconcile(at: now, allowImmediateStep: true)
    }

    /// At most one step per poll. A delayed frame never replays missed repeats.
    @discardableResult
    mutating func poll(at now: TimeInterval) -> Step? {
        guard observe(now), let direction = activeDirection,
              let due = nextRepeatAt, now >= due else { return nil }
        nextRepeatAt = now + repeatInterval
        return select(direction, at: now)
    }

    /// Pause, background, leaving the ride, session/device change or disconnect.
    /// Selection survives, but no held input or deferred repeat survives.
    mutating func cancelAll() {
        holds.removeAll()
        expiredSources.removeAll()
        activeDirection = nil
        nextRepeatAt = nil
        lastObservedAt = nil
        feedbackDirection = nil
        feedbackAt = nil
        feedbackSteps = 0
    }

    private mutating func observe(_ now: TimeInterval) -> Bool {
        guard now.isFinite else {
            cancelAll()
            return false
        }
        if let lastObservedAt, now < lastObservedAt {
            cancelAll()
            self.lastObservedAt = now
            return false
        }
        lastObservedAt = now
        let expired = holds.filter { now - $0.value.startedAt >= maximumHoldDuration }.map(\.key)
        for source in expired {
            holds.removeValue(forKey: source)
            expiredSources.insert(source)
        }
        if !expired.isEmpty {
            _ = reconcile(at: now, allowImmediateStep: false)
        }
        return true
    }

    private mutating func reconcile(at now: TimeInterval, allowImmediateStep: Bool) -> Step? {
        let firstDirection = holds.values.first?.direction
        let direction = holds.values.allSatisfy { $0.direction == firstDirection } ? firstDirection : nil
        guard direction != activeDirection else { return nil }
        activeDirection = direction
        nextRepeatAt = direction == nil ? nil : now + holdDelay
        guard allowImmediateStep, let direction else { return nil }
        return select(direction, at: now)
    }

    private mutating func select(_ direction: ClickShiftDirection, at now: TimeInterval) -> Step? {
        let previous = selectedGear
        guard let intent = try? engine.selectSoftwareGear(direction, at: now) else { return nil }
        if feedbackDirection == direction, let feedbackAt, now - feedbackAt <= 0.75 {
            feedbackSteps += 1
        } else {
            feedbackSteps = 1
        }
        feedbackDirection = direction
        feedbackAt = now
        return Step(fromGear: previous, toGear: intent.gear, direction: direction,
                    ratio: intent.ratio, sequenceSteps: feedbackSteps)
    }
}
