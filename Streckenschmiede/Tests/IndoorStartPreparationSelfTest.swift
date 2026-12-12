import Foundation

@main
struct IndoorStartPreparationSelfTest {
    static var assertions = 0
    static func expect(_ value: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        precondition(value(), message)
    }

    static var empty: IndoorStartPreparationPolicy.Input {
        .init(start: "", destination: "", guided: false,
              startLatitude: nil, startLongitude: nil,
              destinationLatitude: nil, destinationLongitude: nil)
    }

    static func testAutomaticEntryAndExplicitRetry() {
        var state = IndoorStartPreparationPolicy()
        let first = state.beginAutomatic(input: empty, freeMode: true,
                                         hasRoute: false, rideActive: false)!
        expect(state.accepts(first, input: empty, rideActive: false), "fresh free entry owns one GPS request")
        expect(state.beginAutomatic(input: empty, freeMode: true,
            hasRoute: false, rideActive: false) == nil, "repeated onAppear cannot request GPS again")
        state.cancel()
        expect(!state.accepts(first, input: empty, rideActive: false), "leaving cancels old GPS ownership")
        expect(state.beginAutomatic(input: empty, freeMode: true,
            hasRoute: false, rideActive: false) == nil, "returning from a ride cannot automatically recenter")
        let explicit = state.begin(input: empty, freeMode: true, rideActive: false)!
        expect(state.accepts(explicit, input: empty, rideActive: false), "explicit GPS retry remains available")
        expect(!state.accepts(first, input: empty, rideActive: false), "old GPS completion cannot own explicit retry")

        for scenario in 0..<4 {
            var separate = IndoorStartPreparationPolicy()
            var input = empty
            if scenario == 3 { input.start = "Manuell gewählter Start" }
            expect(separate.beginAutomatic(input: input, freeMode: scenario != 0,
                hasRoute: scenario == 1, rideActive: scenario == 2) == nil,
                "non-free, imported route, active ride or existing manual input forbids automatic GPS")
        }
        var targetOnly = empty
        targetOnly.destination = "Ausgewähltes Ziel"
        var targetState = IndoorStartPreparationPolicy()
        expect(targetState.beginAutomatic(input: targetOnly, freeMode: true,
            hasRoute: false, rideActive: false) == nil, "an existing destination is not silently overridden")
    }

    static func testLateResultsAndEditorChanges() {
        var state = IndoorStartPreparationPolicy()
        var input = empty
        input.start = "Aktuelle Position"
        input.startLatitude = 48.8
        input.startLongitude = 9.3
        let before = state.begin(input: input, freeMode: true, rideActive: false)!
        expect(input.canCalculate, "free ride needs a start but no invented destination")
        expect(state.ownsInput(input), "programmatic field changes match their preparation snapshot")
        expect(state.accepts(before, input: input, rideActive: false), "unchanged request may prepare its route")
        expect(!state.accepts(before, input: input, rideActive: true), "ride start rejects late preparation")

        var changed = input
        changed.start = "Neuer manueller Start"
        expect(!state.ownsInput(changed), "late dictation must invalidate even while routing UI is disabled")
        expect(!state.accepts(before, input: changed, rideActive: false), "typing invalidates old snapshot before UI callback")
        changed = input
        changed.startLatitude = 49
        expect(!state.accepts(before, input: changed, rideActive: false), "same label with a new coordinate is a different request")
        changed = input
        changed.destination = "Anderes Ziel"
        expect(!state.accepts(before, input: changed, rideActive: false), "new target cannot be overwritten by old location")
        changed = input
        changed.guided = true
        expect(!state.accepts(before, input: changed, rideActive: false), "free/guided mode change rejects old results")
        expect(!changed.canCalculate, "guided ride never invents a missing destination")
        changed.destination = "Ausdrückliches Ziel"
        expect(changed.canCalculate, "guided route uses the chosen destination")

        let latest = state.begin(input: changed, freeMode: true, rideActive: false)!
        state.finish(before)
        expect(state.accepts(latest, input: changed, rideActive: false), "old defer cannot finish a newer calculation")
        expect(!state.accepts(before, input: input, rideActive: false), "older route result is stale even if old input is restored")
        state.finish(latest)
        expect(!state.accepts(latest, input: changed, rideActive: false), "one result commits once")
        expect(state.ownsInput(changed), "deferred programmatic onChange cannot erase a cached successful route")
        let repeated = state.begin(input: changed, freeMode: true, rideActive: false)!
        expect(repeated.id != latest.id, "same inputs still receive a new request identity")
        state.cancel()
        expect(!state.ownsInput(changed), "cancel removes input ownership")
        expect(!state.accepts(repeated, input: changed, rideActive: false), "timeout/cancel rejects graph and geocoding callbacks")
        expect(state.begin(input: input, freeMode: false, rideActive: false) == nil, "GPS/route setup cannot change GPX/video")
        expect(state.begin(input: input, freeMode: true, rideActive: true) == nil, "GPS button cannot prepare an active ride")
    }

    static func testPositionFreshnessAndRequestIdentity() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var state = CurrentPositionRequestPolicy()
        let first = state.begin(at: start)
        func accepts(_ ticket: CurrentPositionRequestPolicy.Ticket,
                     latitude: Double = 48.8, longitude: Double = 9.3,
                     accuracy: Double = 12, sampleOffset: Double = 1,
                     nowOffset: Double = 2) -> Bool {
            state.acceptsFix(for: ticket, latitude: latitude, longitude: longitude,
                accuracy: accuracy, timestamp: start.addingTimeInterval(sampleOffset),
                now: start.addingTimeInterval(nowOffset))
        }
        expect(accepts(first), "fresh accurate location is accepted")
        expect(accepts(first, accuracy: 100), "existing maximum accuracy boundary remains supported")
        expect(accepts(first, accuracy: 0), "zero accuracy is a valid platform value")
        for accuracy in [-1, 100.01, .infinity, .nan] {
            expect(!accepts(first, accuracy: accuracy), "invalid or insufficient accuracy cannot start a route")
        }
        for latitude in [-90.01, 90.01, .infinity, .nan] {
            expect(!accepts(first, latitude: latitude), "invalid latitude")
        }
        for longitude in [-180.01, 180.01, .infinity, .nan] {
            expect(!accepts(first, longitude: longitude), "invalid longitude")
        }
        expect(!accepts(first, sampleOffset: -3), "cached location older than the request is rejected")
        expect(accepts(first, sampleOffset: -2), "small platform timestamp rounding is tolerated")
        expect(!accepts(first, sampleOffset: -21), "old cached fix cannot masquerade as current GPS")
        expect(!accepts(first, sampleOffset: 5, nowOffset: 2), "far future timestamp is rejected")
        expect(accepts(first, sampleOffset: 4, nowOffset: 2), "bounded clock tolerance")
        expect(!accepts(first, sampleOffset: 20, nowOffset: 21), "request deadline also gates late callbacks")
        expect(accepts(first, sampleOffset: 20, nowOffset: 20), "deadline boundary is deterministic")
        expect(!accepts(first, sampleOffset: -1, nowOffset: -1), "clock reversal cannot validate a pre-request callback")
        state.cancel()
        expect(!accepts(first), "cancelled request cannot finish")
        let second = state.begin(at: start)
        expect(!state.matches(first), "old timeout does not match the new request")
        expect(!accepts(first), "old callback with fresh-looking coordinates remains stale")
        expect(accepts(second), "new request accepts its own valid fix")
        expect(first.id != second.id, "request IDs differ even at the same clock instant")
        state.cancel()
        expect(state.active == nil, "cancel removes active request state")
    }

    static func main() {
        testAutomaticEntryAndExplicitRetry()
        testLateResultsAndEditorChanges()
        testPositionFreshnessAndRequestIdentity()
        print("IndoorStartPreparationSelfTest: \(assertions) assertions passed")
    }
}
