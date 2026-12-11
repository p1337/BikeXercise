import Foundation

@main
enum ClickReceptionPolicySelfTest {
    static var assertions = 0
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        guard condition() else { fatalError(message) }
    }

    static func frame(pressed: Set<ClickButton>) -> Data {
        var bitmap = UInt32.max
        for button in pressed { bitmap &= ~button.rawValue }
        var bytes: [UInt8] = [0x23, 0x08]
        repeat {
            var byte = UInt8(bitmap & 0x7F)
            bitmap >>= 7
            if bitmap > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while bitmap > 0
        return Data(bytes)
    }

    static func main() throws {
        let neutral = try ClickPacketDecoder.decode(frame(pressed: []))
        let malformed = Data([0x23, 0x08])
        let trainerInput = try ClickPacketIngress.decode(malformed, isClick: true, isTrainer: true)
        expect(trainerInput == nil, "FTMS role blocks shared-characteristic parsing even after stale Click classification")
        let otherInput = try ClickPacketIngress.decode(malformed, isClick: false, isTrainer: false)
        expect(otherInput == nil, "unclassified devices cannot create a Click parser error")
        let clickInput = try ClickPacketIngress.decode(frame(pressed: []), isClick: true, isTrainer: false)
        expect(clickInput == neutral, "real Click keeps strict decoder output")
        do {
            _ = try ClickPacketIngress.decode(malformed, isClick: true, isTrainer: false)
            fatalError("malformed Click input must still fail validation")
        } catch is ClickPacketError { assertions += 1 }

        let left = UUID(), right = UUID()
        let sameDeviceNameMessage = "Click-Paket von Zwift Click war ungültig"
        let issue = ClickPacketRecoveryPolicy.deviceIssue
        var policy = ClickPacketRecoveryPolicy()
        policy.reject(deviceID: left, message: sameDeviceNameMessage)
        let recovered = policy.recover(deviceID: left, packet: neutral, deviceIssue: issue,
                                       globalStatus: sameDeviceNameMessage)
        expect(recovered.clearDeviceIssue, "valid neutral bitmap clears packet error without requiring a new key event")
        expect(recovered.clearGlobalStatus, "the exact controller clears its own still-current global error")
        let duplicate = policy.recover(deviceID: left, packet: neutral, deviceIssue: issue,
                                       globalStatus: sameDeviceNameMessage)
        expect(!duplicate.clearDeviceIssue && !duplicate.clearGlobalStatus, "no invented recovery without an outstanding packet error")

        policy.reject(deviceID: left, message: sameDeviceNameMessage)
        policy.reject(deviceID: right, message: sameDeviceNameMessage)
        let wrongOwner = policy.recover(deviceID: left, packet: neutral, deviceIssue: issue,
                                        globalStatus: sameDeviceNameMessage)
        expect(wrongOwner.clearDeviceIssue, "left controller can recover its own device row")
        expect(!wrongOwner.clearGlobalStatus, "identically named left controller cannot clear the right controller error")
        let rightOwner = policy.recover(deviceID: right, packet: .handshake, deviceIssue: issue,
                                        globalStatus: sameDeviceNameMessage)
        expect(rightOwner.clearDeviceIssue && rightOwner.clearGlobalStatus, "matching valid handshake recovers the actual owner")

        policy.reject(deviceID: left, message: sameDeviceNameMessage)
        let newerError = policy.recover(deviceID: left, packet: neutral,
            deviceIssue: "Click-Steuerung wurde übernommen", globalStatus: "Stopp des Trainers unbestätigt")
        expect(!newerError.clearDeviceIssue, "other device-local issues are preserved")
        expect(!newerError.clearGlobalStatus, "newer trainer or sensor errors must remain visible")

        let nonInputPackets: [ClickPacket] = [.idle, .battery(90), .unknown(0x10, Data()),
                                             .stopped, .lostControl, .encryptionRequired]
        for packet in nonInputPackets {
            policy.reject(deviceID: left, message: sameDeviceNameMessage)
            let ignored = policy.recover(deviceID: left, packet: packet, deviceIssue: issue,
                                          globalStatus: sameDeviceNameMessage)
            expect(!ignored.clearDeviceIssue && !ignored.clearGlobalStatus, "non-input packet does not establish recovered buttons")
            let valid = policy.recover(deviceID: left, packet: neutral, deviceIssue: issue,
                                        globalStatus: sameDeviceNameMessage)
            expect(valid.clearDeviceIssue && valid.clearGlobalStatus, "later valid input can still clear the tracked error")
        }

        // Exercise the existing decoder, tracker and gear controller together.
        // The adapter invalidates held inputs on decode failure and deliberately
        // does not reset the tracker, avoiding a synthetic new press afterward.
        var tracker = ClickButtonTracker()
        var gears = try IndoorGearControl(ratios: [0.8, 1, 1.5, 2, 3], selectedGear: 3)
        guard case let .buttons(pressed, _) = try ClickPacketDecoder.decode(frame(pressed: [.plus])) else {
            fatalError("plus bitmap")
        }
        let down = tracker.update(pressed, at: 100)
        expect(down.count == 1 && down[0].phase == .down, "one real initial edge")
        _ = gears.handle(source: "old-session", direction: .up, at: 100)
        expect(gears.selectedGear == 4, "initial press selects one gear")
        do {
            _ = try ClickPacketIngress.decode(malformed, isClick: true, isTrainer: false)
            fatalError("invalid release was accepted")
        } catch is ClickPacketError { gears.cancelAll(); assertions += 1 }
        expect(gears.poll(at: 100.8) == nil && gears.selectedGear == 4, "lost release no longer drives held repetition")
        expect(tracker.update(pressed, at: 100.9).isEmpty, "still-held valid packet cannot manufacture a new down edge")
        expect(gears.poll(at: 101) == nil, "no delayed repeat after recovered still-held packet")
        let release = tracker.update([], at: 101.2)
        expect(release.contains(where: { $0.phase == .up }), "real release remains observable")
        for event in release where event.phase == .up {
            _ = gears.handle(source: "new-session", direction: nil, at: 101.2)
        }
        let newPress = tracker.update(pressed, at: 101.4)
        expect(newPress.filter { $0.phase == .down }.count == 1, "fresh press after release produces exactly one edge")
        for event in newPress where event.phase == .down {
            _ = gears.handle(source: "new-session", direction: .up, at: 101.4)
        }
        expect(gears.selectedGear == 5, "only the new physical press selects the next gear")

        let trainerServices = ClickServicePresentationPolicy.names(
            ["Click V2", "FTMS", "Geräteinfo", "Leistung"], isTrainer: true)
        expect(!trainerServices.contains("Click V2") && trainerServices.contains("Zwift-Dienst"),
               "shared Zwift service is not labelled as a Click controller on the trainer")
        expect(trainerServices.contains("FTMS") && trainerServices.contains("Leistung"),
               "trainer control and measurement capabilities remain intact")
        expect(ClickServicePresentationPolicy.names(trainerServices + ["Click V2"], isTrainer: true) == trainerServices,
               "later FC82 advertisements do not reintroduce the misleading label")
        expect(ClickServicePresentationPolicy.names(["Click V2", "Batterie"], isTrainer: false).contains("Click V2"),
               "real controller retains its descriptive label")
        try checkReceptionEvidence()
        checkSubscriptionLoss()
        try checkHeldKeyAfterSubscriptionLoss()
        print("ClickReceptionPolicySelfTest: \(assertions) assertions passed")
    }

    static func checkReceptionEvidence() throws {
        var left = ClickReceptionDiagnostics()
        var right = ClickReceptionDiagnostics()
        expect(left.packetCount == 0 && !left.hasAcceptedButton, "new connection starts without packet or button evidence")
        expect(!left.readyLabel.contains("bestätigt"), "an empty connection never claims a confirmed key")
        left.observe(.handshake)
        right.observe(.handshake)
        expect(left.packetCount == 1 && left.buttonPacketCount == 0, "RideOn is a packet but not a button packet")
        expect(!left.hasAcceptedButton, "successful handshake alone does not establish left button reception")
        for packet in [ClickPacket.idle, .battery(80), .unknown(0x37, Data([1, 2, 3]))] {
            left.observe(packet)
            expect(!left.hasAcceptedButton, "idle/battery/unknown messages cannot prove a physical key")
        }
        expect(left.unknownPacketCount == 1, "unrecognized opcode is visible rather than silently pretending to receive keys")
        expect(left.lastPacket.contains("0x37") && left.lastPacket.contains("4 Byte"), "unknown packet diagnosis includes only type and bounded size metadata")
        expect(!left.summary.contains("010203"), "diagnosis does not retain or print raw payload")

        let neutral = try ClickPacketDecoder.decode(frame(pressed: []))
        let minus = try ClickPacketDecoder.decode(frame(pressed: [.minus]))
        let plus = try ClickPacketDecoder.decode(frame(pressed: [.plus]))
        left.observe(neutral, acceptedButtons: [])
        expect(left.buttonPacketCount == 1 && !left.hasAcceptedButton, "neutral bitmap proves packet reception but not a pressed key")
        left.observe(minus)
        expect(!left.hasAcceptedButton && left.lastPacket.contains("vor Steuerbereitschaft"), "button arriving before handshake gate is diagnosed but not accepted")
        left.observe(minus, acceptedButtons: [])
        expect(left.filteredPacketCount == 1 && !left.hasAcceptedButton, "wrong saved side explains filtered physical keys without claiming acceptance")
        expect(left.lastPacket.contains("Seitenzuordnung"), "side-filter diagnosis is actionable")
        right.observe(plus, acceptedButtons: [.plus])
        expect(right.hasAcceptedButton && !left.hasAcceptedButton, "right controller input cannot mark the left controller as receiving")
        expect(right.buttonPacketCount == 1 && right.filteredPacketCount == 0, "right controller counters are independent")
        left.observeMalformed()
        expect(left.malformedPacketCount == 1 && !left.hasAcceptedButton, "malformed left input adds evidence without manufacturing a key")
        left.observe(minus, acceptedButtons: [.minus])
        expect(left.hasAcceptedButton, "only an accepted physical key establishes confirmed button input")
        expect(left.readyLabel == "Tasteneingabe bestätigt", "status describes historical confirmation, not perpetual live reception")
        left.observe(neutral, acceptedButtons: [])
        expect(left.hasAcceptedButton && left.lastPacket.contains("keine Taste"), "release keeps past confirmation and accurately describes neutral last packet")
        left = ClickReceptionDiagnostics()
        expect(!left.hasAcceptedButton && left.packetCount == 0 && left.filteredPacketCount == 0,
               "reconnection discards previous connection evidence and side-filter counters")
        expect(right.hasAcceptedButton, "resetting left does not clear unrelated right evidence")

        // All counters saturate: even a noisy unsupported device cannot grow
        // retained state. This is metadata only, never a packet history.
        for _ in 0..<(ClickReceptionDiagnostics.maximumCount + 3) {
            left.observe(.unknown(0x37, Data()))
            left.observeMalformed()
            left.observe(minus, acceptedButtons: [])
        }
        expect(left.packetCount == ClickReceptionDiagnostics.maximumCount, "total packet counter saturates")
        expect(left.buttonPacketCount == ClickReceptionDiagnostics.maximumCount, "button packet counter saturates")
        expect(left.filteredPacketCount == ClickReceptionDiagnostics.maximumCount, "side-filter counter saturates")
        expect(left.unknownPacketCount == ClickReceptionDiagnostics.maximumCount, "unknown packet counter saturates")
        expect(left.malformedPacketCount == ClickReceptionDiagnostics.maximumCount, "malformed packet counter saturates")
        expect(left.summary.count < 300 && !left.hasAcceptedButton, "bounded diagnosis still never fabricates button evidence")
    }

    static func checkSubscriptionLoss() {
        let phases: [ClickSessionPhase] = [.discovered, .connecting, .discovering, .subscribing,
            .initializing, .awaitingInput, .receiving, .attention, .disconnected]
        for phase in phases {
            expect(!ClickSubscriptionPolicy.lostRequiredSubscription(isNotifying: true, phase: phase),
                   "successful subscription is not a disconnect request in any lifecycle phase")
        }
        for phase in [ClickSessionPhase.subscribing, .initializing, .awaitingInput, .receiving] {
            expect(ClickSubscriptionPolicy.lostRequiredSubscription(isNotifying: false, phase: phase),
                   "required subscription becoming false cannot leave an active session ready")
        }
        for phase in [ClickSessionPhase.discovered, .connecting, .discovering, .attention, .disconnected] {
            expect(!ClickSubscriptionPolicy.lostRequiredSubscription(isNotifying: false, phase: phase),
                   "early/stale terminal callbacks cannot start repeated disconnects")
        }
        var session = ClickSessionMachine()
        expect(session.beginConnectedDiscovery(), "subscription-loss replay starts with current connected discovery")
        for phase in [ClickSessionPhase.subscribing, .initializing, .awaitingInput, .receiving] {
            expect(session.advance(to: phase), "normal handshake reaches protocol ready")
        }
        if ClickSubscriptionPolicy.lostRequiredSubscription(isNotifying: false, phase: session.phase) {
            session.fail("subscription lost")
        }
        expect(session.phase == .attention, "notification loss immediately invalidates the previously receiving session")
        expect(!session.advance(to: .receiving), "late button/handshake cannot revive the failed connection")
        expect(!ClickSubscriptionPolicy.lostRequiredSubscription(isNotifying: false, phase: session.phase),
               "duplicate inactive callback cannot initiate an unbounded retry cycle")
        expect(session.advance(to: .disconnected) && session.beginConnectedDiscovery(),
               "existing disconnect/reconnect path can establish a new session")
        expect(session.phase == .discovering, "reconnect still requires fresh subscriptions and handshake")
    }

    static func checkHeldKeyAfterSubscriptionLoss() throws {
        var left = ClickReconnectInputGate()
        var right = ClickReconnectInputGate()
        var tracker = ClickButtonTracker()
        var gears = try IndoorGearControl(ratios: [1, 1.5, 2, 2.5, 3], selectedGear: 3)
        let first = right.accept([.plus])
        expect(first == [.plus], "fresh controller accepts the first physical press without a neutral-first requirement")
        let firstEvents = tracker.update(first, at: 100)
        expect(firstEvents.count == 1 && firstEvents[0].phase == .down, "initial press produces a real edge")
        _ = gears.handle(source: "right-old", direction: .up, at: 100)
        expect(gears.selectedGear == 4, "initial physical press changes one gear")

        right.suspend(tracker.pressedButtons)
        gears.cancelAll() // Existing failClick invalidation cancels repetition.
        tracker.reset() // Existing actual disconnect/new discovery resets state.
        expect(gears.poll(at: 101) == nil, "notification loss terminates prior held repetition")
        let stillHeld = right.accept([.plus])
        expect(stillHeld.isEmpty && right.waitingForRelease == [.plus], "reconnection cannot reinterpret a known held key as a new press")
        expect(tracker.update(stillHeld, at: 102).isEmpty, "reset tracker receives no synthetic down edge")
        expect(gears.poll(at: 103) == nil && gears.selectedGear == 4, "held reconnect packet cannot restart gear changes")
        expect(left.accept([.minus]) == [.minus], "right reconnect suppression cannot block the other controller")
        expect(right.accept([.plus, .a]) == [.a], "a newly pressed different key is not blanket-blocked")
        right.suspend([])
        expect(right.accept([.plus]).isEmpty, "a repeated reconnect with no new tracker state retains the original held suppression")
        expect(right.accept([]).isEmpty && right.waitingForRelease.isEmpty, "valid release clears only the observed held-key suppression")
        let freshPress = right.accept([.plus])
        let events = tracker.update(freshPress, at: 104)
        expect(events.count == 1 && events[0].phase == .down, "new press following actual release is accepted once")
        for event in events where event.phase == .down {
            _ = gears.handle(source: "right-new", direction: .up, at: 104)
        }
        expect(gears.selectedGear == 5, "only the new post-release press changes another gear")
        var diagnostic = ClickReceptionDiagnostics()
        let packet = try ClickPacketDecoder.decode(frame(pressed: [.plus]))
        diagnostic.observe(packet, acceptedButtons: [.plus], suppressedAfterReconnect: true)
        expect(diagnostic.hasAcceptedButton && diagnostic.lastPacket.contains("zuerst loslassen"),
               "real received key and deliberate held-key suppression remain distinguishable")
    }
}
