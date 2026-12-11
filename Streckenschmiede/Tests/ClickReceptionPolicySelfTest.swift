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
        print("ClickReceptionPolicySelfTest: \(assertions) assertions passed")
    }
}
