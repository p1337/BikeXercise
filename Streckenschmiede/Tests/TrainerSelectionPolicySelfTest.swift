import Foundation

@main
enum TrainerSelectionPolicySelfTest {
    static var checks = 0
    static func expect(_ value: @autoclosure () -> Bool, _ message: String) {
        guard value() else { fatalError(message) }
        checks += 1
    }

    static func main() {
        let d100 = UUID()
        let other = UUID()
        func select(_ ready: Set<UUID>, current: UUID? = nil, preferred: UUID? = nil,
                    recovery: UUID? = nil, busy: Bool = false) -> UUID? {
            TrainerSelectionPolicy.candidate(readyDeviceIDs: ready, current: current,
                preferred: preferred, recoveryOwner: recovery, selectionBusy: busy)
        }
        // Regression: a first paired D100 never had a saved trainer preference.
        expect(select([d100]) == d100, "sole subscribed trainer becomes selectable without prior setup")
        expect(select([]) == nil, "a BLE connection without ready FTMS indications is insufficient")
        expect(select([d100, other]) == nil, "ambiguous trainers require a choice")
        expect(TrainerSelectionPolicy.candidate(readyDeviceIDs: [d100], knownTrainerIDs: [d100, other],
            current: nil, preferred: nil, recoveryOwner: nil, selectionBusy: false) == nil,
            "a second assigned trainer still discovering cannot lose an arrival-order race")
        expect(select([d100, other], preferred: d100) == d100, "saved choice is honored")
        expect(select([other], preferred: d100) == nil, "missing preferred trainer never redirects control")
        expect(select([d100], current: d100) == nil, "repeat callbacks do not reset existing authorization")
        expect(select([other], current: d100) == nil, "another discovery cannot switch the active trainer")
        expect(select([d100], busy: true) == nil, "pending commands block selection")
        expect(select([d100, other], preferred: other, recovery: d100) == d100,
               "unresolved stop pins its recovery owner")
        expect(select([other], recovery: d100) == nil, "recovery cannot move to another device")
        for ready: Set<UUID> in [[], [d100], [other], [d100, other]] {
            for preferred in [nil, Optional(d100), Optional(other)] {
                expect(select(ready, current: d100, preferred: preferred) == nil,
                       "current selection is stable for every discovery order")
                expect(select(ready, preferred: preferred, busy: true) == nil,
                       "no selection while a command/owner is active")
            }
        }
        print("\(checks)/\(checks) trainer selection assertions passed")
    }
}
