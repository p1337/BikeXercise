import Foundation

private final class FailingStorage: TrainerRecoveryPersisting {
    var incident: TrainerRecoveryIncident?
    var failWrite = false
    var writes = 0
    func load() throws -> TrainerRecoveryIncident? { incident }
    func save(_ value: TrainerRecoveryIncident?) throws {
        writes += 1
        if failWrite { throw TrainerRecoveryJournalError.storageUnavailable }
        incident = value
    }
}

@main
private enum TrainerRecoveryJournalSelfTest {
    static var assertions = 0
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        guard condition() else { fatalError("TrainerRecoveryJournal: " + message) }
    }
    static func mustThrow(_ message: String, _ operation: () throws -> Void) {
        do { try operation(); fatalError("Expected failure: " + message) }
        catch { assertions += 1 }
    }
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("trainer-journal-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("journal.json")
        let storage = FileTrainerRecoveryStorage(url: url)
        let first = TrainerRecoveryJournal(storage: storage)
        check(first.incident == nil && !first.storageUnavailable, "new installation has no incident")
        let owner = UUID()
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        try first.arm(trainerID: owner, command: "Start", now: when)
        let restarted = TrainerRecoveryJournal(storage: FileTrainerRecoveryStorage(url: url))
        check(restarted.incident?.trainerID == owner, "real file survives a fresh store and journal")
        check(restarted.incident?.createdAt == when, "original start evidence survives")
        try restarted.arm(trainerID: owner, command: "Power", now: when.addingTimeInterval(10))
        check(restarted.incident?.firstCommand == "Start", "target updates preserve the first unresolved incident")
        mustThrow("foreign trainer arm") { try restarted.arm(trainerID: UUID(), command: "Start") }
        mustThrow("foreign trainer clear") { try restarted.clear(matching: UUID()) }
        let persisted = try storage.load()
        check(persisted?.trainerID == owner, "foreign operations leave the disk owner unchanged")
        try restarted.clear(matching: owner)
        check(TrainerRecoveryJournal(storage: FileTrainerRecoveryStorage(url: url)).incident == nil,
              "explicit clear survives process reconstruction")
        let clearData = try Data(contentsOf: url)
        check(String(decoding: clearData, as: UTF8.self).contains("\"incident\":null"), "clear is an explicit tombstone")

        for invalid in ["{", "{}", "{\"version\":1}", "{\"version\":99,\"incident\":null}", String(repeating: " ", count: 4097)] {
            try Data(invalid.utf8).write(to: url, options: .atomic)
            let broken = TrainerRecoveryJournal(storage: FileTrainerRecoveryStorage(url: url))
            check(broken.storageUnavailable, "malformed/incomplete state fails closed")
            mustThrow("corrupt state cannot be overwritten by a new start") { try broken.arm(trainerID: owner, command: "Start") }
            let unchanged = try Data(contentsOf: url)
            check(unchanged == Data(invalid.utf8), "failed read does not destroy original bytes")
        }

        let fake = FailingStorage()
        let memory = TrainerRecoveryJournal(storage: fake)
        fake.failWrite = true
        mustThrow("initial save fails") { try memory.arm(trainerID: owner, command: "Start") }
        check(memory.storageUnavailable && memory.incident?.trainerID == owner, "write failure retains owner")
        fake.failWrite = false
        try memory.arm(trainerID: owner, command: "Power")
        check(fake.writes == 2 && fake.incident?.trainerID == owner,
              "retry must synchronize again even if a failed previous write can be read")
        fake.failWrite = true
        mustThrow("clear fails") { try memory.clear(matching: owner) }
        check(memory.incident?.trainerID == owner, "failed clear cannot release ownership")
        fake.failWrite = false
        try memory.clear(matching: owner)
        check(memory.incident == nil && fake.incident == nil, "same-owner clear can be retried")

        let blockedParent = directory.appendingPathComponent("not-a-directory")
        try Data("file".utf8).write(to: blockedParent)
        let unwritable = TrainerRecoveryJournal(storage: FileTrainerRecoveryStorage(url: blockedParent.appendingPathComponent("journal.json")))
        mustThrow("invalid storage directory") { try unwritable.arm(trainerID: owner, command: "Start") }
        check(unwritable.storageUnavailable, "path failure never grants a safe storage state")
        print("TrainerRecoveryJournalSelfTest: \(assertions) assertions passed")
    }
}
