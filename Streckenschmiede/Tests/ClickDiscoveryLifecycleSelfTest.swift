import Foundation

@main
enum ClickDiscoveryLifecycleSelfTest {
    private static var assertions = 0

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        guard condition() else { fatalError(message) }
    }

    private static func frame(pressed: Set<ClickButton>) -> Data {
        var bitmap = UInt32.max
        for button in pressed { bitmap &= ~button.rawValue }
        var bytes: [UInt8] = [0x23, 0x08]
        repeat {
            var byte = UInt8(bitmap & 0x7f)
            bitmap >>= 7
            if bitmap > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while bitmap > 0
        return Data(bytes)
    }

    private static func finishValidatedInitialization(_ session: inout ClickSessionMachine) throws {
        check(session.phase == .discovering, "a connected transport starts at discovery, never receiving")
        check(!session.advance(to: .receiving), "connected alone is not valid button readiness")
        check(session.advance(to: .subscribing), "actual service discovery permits subscribing")
        check(session.advance(to: .initializing), "actual subscriptions permit initialization")
        check(session.advance(to: .awaitingInput), "sent RideOn waits for the response")
        let response = try ClickPacketDecoder.decode(ClickGATT.initialize + Data([2, 3]))
        check(response == .handshake, "the existing source-backed RideOn response is validated")
        check(session.advance(to: .receiving), "only the validated response completes initialization")
    }

    private static func verifyLeftButtons(_ session: ClickSessionMachine) throws {
        var tracker = ClickButtonTracker()
        var gears = try IndoorGearControl(ratios: [0.8, 1, 1.5, 2, 3], selectedGear: 3)
        let expected: [ClickButton] = [.minus, .left, .up, .right, .down]
        var uptime = 10.0
        for button in expected {
            guard case let .buttons(pressed, _) = try ClickPacketDecoder.decode(frame(pressed: [button])) else {
                fatalError("valid controller bitmap did not decode")
            }
            let events = session.phase == .receiving ? tracker.update(pressed, at: uptime) : []
            check(events.count == 1 && events[0].button == button && events[0].phase == .down,
                  "each real left controller press reaches the input bridge after restoration")
            if button == .minus {
                _ = gears.handle(source: "left-session-minus", direction: .down, at: uptime)
                check(gears.selectedGear == 2, "real restored minus changes one gear")
            }
            uptime += 0.1
            let release = tracker.update([], at: uptime)
            check(release.count == 1 && release[0].phase == .up,
                  "left controller release remains observable")
            _ = gears.handle(source: "left-session-minus", direction: nil, at: uptime)
            uptime += 0.1
        }
        check(gears.poll(at: uptime + 1) == nil, "released restored input cannot keep shifting")
    }

    static func main() throws {
        // Reproduce the old known-by-name restoration path: no didConnect
        // callback is delivered, and the previous direct transition was denied.
        var oldRestoredPath = ClickSessionMachine()
        check(!oldRestoredPath.advance(to: .subscribing), "old restored path stays stuck without discovery preparation")
        check(oldRestoredPath.phase == .discovered, "rejected old path does not accidentally become ready")

        // Both iOS restoration and retrievePeripherals can deliver a connected
        // known-by-name device whose state machine was just created.
        for origin in ["restored connected", "retrieved connected"] {
            var session = ClickSessionMachine()
            check(session.beginConnectedDiscovery(), "\(origin) can prepare service discovery without didConnect")
            try finishValidatedInitialization(&session)
            try verifyLeftButtons(session)
        }

        // Normal asynchronous connect and selecting an already connected
        // peripheral use exactly the same discovery preparation.
        for origin in ["normal didConnect", "toggle already connected"] {
            var session = ClickSessionMachine()
            check(session.advance(to: .connecting), "\(origin) starts connecting")
            check(session.beginConnectedDiscovery(), "\(origin) proceeds through actual connected discovery")
            try finishValidatedInitialization(&session)
        }

        // Retrying a failed or disconnected connection requires a newly
        // verified live transport and still repeats the complete handshake.
        for failed in [false, true] {
            var session = ClickSessionMachine()
            _ = session.beginConnectedDiscovery()
            try finishValidatedInitialization(&session)
            if failed { session.fail("old subscription failed") }
            else { _ = session.advance(to: .disconnected) }
            check(!session.advance(to: .receiving), "late notification cannot resurrect failed/disconnected input")
            check(session.beginConnectedDiscovery(), "newly connected retry starts discovery")
            check(session.reason == nil, "new connected attempt clears old lifecycle failure")
            try finishValidatedInitialization(&session)
        }

        // A second discovery callback is common when several GATT services are
        // present. Do not rewind initialization or lose a valid input session.
        var progressing = ClickSessionMachine()
        _ = progressing.beginConnectedDiscovery()
        check(progressing.beginConnectedDiscovery(), "discovery preparation is idempotent while discovering")
        for phase in [ClickSessionPhase.subscribing, .initializing, .awaitingInput, .receiving] {
            check(progressing.advance(to: phase), "normal initialization transition")
            let reason = progressing.reason
            check(!progressing.beginConnectedDiscovery(), "late discovery cannot restart advanced initialization")
            check(progressing.phase == phase && progressing.reason == reason,
                  "late discovery preserves the actual advanced phase")
        }
        try verifyLeftButtons(progressing)

        // A valid bitmap proves that its bytes decode; it is deliberately not
        // substituted for the documented handshake in this lifecycle fix.
        var waiting = ClickSessionMachine()
        _ = waiting.beginConnectedDiscovery()
        _ = waiting.advance(to: .subscribing)
        _ = waiting.advance(to: .initializing)
        _ = waiting.advance(to: .awaitingInput)
        let buttons = try ClickPacketDecoder.decode(frame(pressed: [.minus]))
        check(buttons != .handshake, "button bitmap does not masquerade as RideOn reply")
        check(waiting.phase == .awaitingInput, "decoding alone leaves explicit handshake pending")
        let idle = try ClickPacketDecoder.decode(Data([0x15]))
        check(idle == .idle && waiting.phase == .awaitingInput,
              "idle packet does not mark the controller ready")
        _ = waiting.advance(to: .disconnected)
        check(!waiting.advance(to: .receiving), "late RideOn response after disconnect remains blocked")

        print("ClickDiscoveryLifecycleSelfTest: \(assertions) assertions passed")
    }
}
