import Foundation

/// Selects a transport, without acquiring FTMS control or starting a trainer.
/// A saved preference or unresolved stop always pins the intended device;
/// automatic first selection is possible only for one actually ready trainer.
enum TrainerSelectionPolicy {
    static func candidate(readyDeviceIDs: Set<UUID>, knownTrainerIDs: Set<UUID> = [], current: UUID?,
                          preferred: UUID?, recoveryOwner: UUID?,
                          selectionBusy: Bool) -> UUID? {
        guard current == nil, !selectionBusy else { return nil }
        if let recoveryOwner {
            return readyDeviceIDs.contains(recoveryOwner) ? recoveryOwner : nil
        }
        if let preferred {
            return readyDeviceIDs.contains(preferred) ? preferred : nil
        }
        guard readyDeviceIDs.count == 1, readyDeviceIDs.union(knownTrainerIDs).count == 1 else { return nil }
        return readyDeviceIDs.first
    }
}
