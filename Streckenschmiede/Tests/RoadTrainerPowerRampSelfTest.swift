import Foundation

private var assertions = 0
private func expectRoad(_ condition: @autoclosure () -> Bool, _ message: String) {
    assertions += 1
    guard condition() else {
        FileHandle.standardError.write(Data("Road trainer test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum RoadTrainerPowerRampSelfTest {
    static func main() {
        let standard = FTMSValueRange(minimum: 0, maximum: 1000, increment: 1)
        var ramp = RoadTrainerPowerRamp(range: standard)!
        expectRoad(ramp.next(requestedWatts: 200, at: 1) == nil, "no baseline before ACK")
        expectRoad(ramp.confirm(watts: 0, at: 10), "exact zero baseline")
        expectRoad(ramp.next(requestedWatts: 200, at: 10.249) == nil, "minimum interval")
        expectRoad(ramp.next(requestedWatts: 200, at: 10.25) == 5, "20 watts/second")
        expectRoad(ramp.confirmedWatts == 0, "planning is not confirmation")
        expectRoad(ramp.next(requestedWatts: 200, at: 10.5) == 10, "at most ten watts per command")
        expectRoad(ramp.next(requestedWatts: 200, at: 11.9) == 10, "no delayed catch-up")
        expectRoad(ramp.next(requestedWatts: 200, at: 12.01) == 0, "stale ACK only refreshes baseline")
        expectRoad(ramp.confirm(watts: 10, at: 10.5), "matching success advances baseline")
        expectRoad(ramp.next(requestedWatts: 4.9, at: 10.75) == 4, "lower target floors and reduces")
        expectRoad(ramp.next(requestedWatts: 0, at: 10.75) == 0, "coasting requests true zero")
        expectRoad(ramp.next(requestedWatts: 10, at: 10.75) == nil, "no needless repeated command")
        expectRoad(ramp.next(requestedWatts: 10, at: 11.5) == 10, "periodic ACK refresh")
        expectRoad(ramp.next(requestedWatts: 20, at: 10.4) == nil, "nonmonotonic clock rejected")
        expectRoad(!ramp.confirm(watts: 20, at: 10.4), "nonmonotonic ACK rejected")
        expectRoad(ramp.confirmedWatts == 10, "rejected ACK preserves baseline")
        for watts in [-1.0, .nan, .infinity, -.infinity] {
            expectRoad(ramp.next(requestedWatts: watts, at: 11) == nil, "invalid requested watts")
        }
        expectRoad(!ramp.confirm(watts: -1, at: 11), "negative baseline rejected")
        expectRoad(!ramp.confirm(watts: 601, at: 11), "manufacturer power cap")
        expectRoad(!ramp.confirm(watts: 0, at: .nan), "invalid ACK time")

        var stepped = RoadTrainerPowerRamp(range: .init(minimum: -10, maximum: 603, increment: 5))!
        expectRoad(stepped.confirm(watts: 595, at: 1), "legal nonzero baseline")
        expectRoad(stepped.next(requestedWatts: 999, at: 1.5) == 600, "cap floors to actual grid")
        expectRoad(stepped.next(requestedWatts: 599, at: 1.5) == nil, "no upward rounding of desired watts")
        expectRoad(stepped.next(requestedWatts: 3, at: 1.5) == 0, "sub-grid power never rounds up")
        expectRoad(!stepped.confirm(watts: 598, at: 1.5), "off-grid ACK rejected")
        expectRoad(stepped.next(requestedWatts: 100, at: 8) == 100, "stale baseline may unload")
        for invalid in [
            FTMSValueRange(minimum: 50, maximum: 600, increment: 1),
            .init(minimum: -2, maximum: 600, increment: 5),
            .init(minimum: 0, maximum: 600, increment: 20),
            .init(minimum: 0.5, maximum: 600, increment: 1),
            .init(minimum: 0, maximum: 600, increment: 0.5),
            .init(minimum: .nan, maximum: 600, increment: 1),
            .init(minimum: 0, maximum: .infinity, increment: 1),
            .init(minimum: 0, maximum: 0, increment: 1),
            .init(minimum: 0, maximum: 5, increment: 10)
        ] {
            expectRoad(RoadTrainerPowerRamp(range: invalid) == nil, "unsafe power raster rejected")
        }
        var continuous = RoadTrainerPowerRamp(range: .init(minimum: 0, maximum: 600, increment: 0))!
        expectRoad(continuous.confirm(watts: 0, at: 0), "unspecified increment uses integer wire units")
        expectRoad(continuous.next(requestedWatts: 4.9, at: 0.25) == 4, "integer floor with zero increment")

        // A complete increasing command sequence obeys limits on every ACK.
        var sequence = RoadTrainerPowerRamp(range: standard)!
        expectRoad(sequence.confirm(watts: 0, at: 0), "sequence begins at zero")
        for step in 1...120 {
            let now = Double(step) * 0.25
            let old = sequence.confirmedWatts!
            let target = sequence.next(requestedWatts: 1000, at: now)!
            expectRoad(target - old <= 5 && target <= 600, "every step bounded")
            expectRoad(sequence.confirm(watts: target, at: now), "every wire target valid")
        }
        expectRoad(sequence.confirmedWatts == 600, "reachable physical cap without overshoot")

        expectRoad(RoadTrainerModelEvidence.isD100("VAN RYSEL D100"), "DIS model")
        expectRoad(RoadTrainerModelEvidence.isD100("8883242"), "DIS model product code")
        expectRoad(RoadTrainerModelEvidence.isD100("355194"), "D100 Zwift DIS product-family model")
        expectRoad(!RoadTrainerModelEvidence.isD100("1355194"), "family model is an exact token, not a substring")
        expectRoad(!RoadTrainerModelEvidence.permits(model: "355194 D500", explicitlyConfirmedD100: true), "conflicting concrete model wins over family reference")
        expectRoad(RoadTrainerModelEvidence.isD100("8830223"), "original D100 product code")
        for reference in ["8830224", "8830222", "8735158"] {
            expectRoad(RoadTrainerModelEvidence.isD100(reference), "official regional D100 product code")
        }
        expectRoad(!RoadTrainerModelEvidence.isD100("D1000"), "no substring device match")
        expectRoad(!RoadTrainerModelEvidence.permits(model: nil, explicitlyConfirmedD100: false), "no implicit model from name")
        expectRoad(RoadTrainerModelEvidence.permits(model: nil, explicitlyConfirmedD100: true), "explicit model selection if DIS missing")
        expectRoad(!RoadTrainerModelEvidence.permits(model: "D900", explicitlyConfirmedD100: true), "conflicting DIS cannot be overridden")
        expectRoad(!RoadTrainerModelEvidence.permits(model: "VANRYSEL-HT", explicitlyConfirmedD100: false), "generic family is no automatic model proof")
        expectRoad(RoadTrainerModelEvidence.permits(model: "VANRYSEL-HT", explicitlyConfirmedD100: true), "explicit D100 choice permits generic family descriptor")
        expectRoad(RoadTrainerModelEvidence.permits(model: "Van Rysel HT", explicitlyConfirmedD100: true), "family separators normalized")
        expectRoad(!RoadTrainerModelEvidence.permits(model: "VANRYSEL-HT D500", explicitlyConfirmedD100: true), "concrete different model still wins")
        expectRoad(!RoadTrainerModelEvidence.permits(model: "D1000", explicitlyConfirmedD100: true), "explicit action cannot turn another model into D100")

        // A manufacturer descriptor need not equal a retail model name. The
        // user's D100 choice must work with a suffix or an unknown DIS string,
        // without turning that string into automatic model evidence.
        for descriptor: String? in [nil, "", "  ", "VANRYSEL-HT-A1B2", "Van Rysel HT", "HT", "FTMS", "OEM-REV-A", "01234", "Model unavailable"] {
            expectRoad(!RoadTrainerModelEvidence.isD100(descriptor), "generic descriptor remains unidentified")
            expectRoad(!RoadTrainerModelEvidence.permits(model: descriptor, explicitlyConfirmedD100: false), "no control merely from generic DIS")
            expectRoad(RoadTrainerModelEvidence.permits(model: descriptor, explicitlyConfirmedD100: true), "explicit selected D100 accepts unidentified DIS")
            expectRoad(RoadTrainerModelEvidence.issue(model: descriptor, explicitlyConfirmedD100: true) == nil, "no invented contradiction for unknown DIS")
        }
        for conflicting in ["D500", "Van Rysel D900", "D1000", "VANRYSEL-HT D500", "D100 D900", "D-500", "D 900", "8883242 D500", "Wahoo KICKR CORE", "KICKR", "WFBKTR4", "Tacx NEO 2T", "Tacx FLUX S", "Saris H3", "Saris H4", "D100 / KICKR CORE"] {
            expectRoad(RoadTrainerModelEvidence.hasConflictingModel(conflicting), "concrete model conflict identified")
            expectRoad(!RoadTrainerModelEvidence.isD100(conflicting), "conflict beats D100 token or product reference")
            for confirmed in [false, true] {
                expectRoad(!RoadTrainerModelEvidence.permits(model: conflicting, explicitlyConfirmedD100: confirmed), "model conflict not overridden")
                expectRoad(RoadTrainerModelEvidence.issue(model: conflicting, explicitlyConfirmedD100: confirmed)?.contains(conflicting) == true, "conflict message identifies actual reported model")
            }
        }
        for named in ["D100", "Van Rysel D-100", "van rysel d 100", "8830223", "\u{0}D100\u{0}"] {
            expectRoad(RoadTrainerModelEvidence.isD100(named), "normalised documented D100 model")
            expectRoad(RoadTrainerModelEvidence.permits(model: named, explicitlyConfirmedD100: false), "known model still available")
        }
        for unidentified in ["Wahoo", "Saris", "Tacx", "NEON", "FLUXBOARD", "VANRYSEL-HT-A1B2"] {
            expectRoad(!RoadTrainerModelEvidence.hasConflictingModel(unidentified), "manufacturer/substring is not concrete conflicting model evidence")
        }

        let owner = UUID(), trainer = UUID(), other = UUID()
        var ownership = WorkoutTrainerOwnership()
        expectRoad(ownership.reserve(session: owner, trainer: trainer), "reserve before handshake")
        expectRoad(!ownership.reserve(session: other, trainer: trainer), "exclusive reservation")
        expectRoad(!ownership.permitsTarget(session: other, trainer: trainer,
            target: .init(step: 1, watts: 50)), "workout cannot steal road owner")
        expectRoad(!ownership.cancelReservation(session: other, trainer: trainer), "foreign cancellation rejected")
        expectRoad(ownership.cancelReservation(session: owner, trainer: trainer), "rejected control can cancel before actuation")
        expectRoad(ownership.session == nil, "reservation released without fake stop ACK")
        expectRoad(ownership.reserve(session: owner, trainer: trainer), "reserve again explicitly")
        expectRoad(ownership.requestTerminalStop(session: owner) == trainer, "cancelled handshake requests terminal stop")
        expectRoad(!ownership.cancelReservation(session: owner, trainer: trainer), "terminal stop cannot silently clear")
        expectRoad(!ownership.release(trainer: trainer, stopConfirmed: false), "unconfirmed stop retains owner")
        expectRoad(ownership.release(trainer: trainer, stopConfirmed: true), "confirmed stop releases reservation")
        print("RoadTrainerPowerRampSelfTest: \(assertions) assertions passed")
    }
}
