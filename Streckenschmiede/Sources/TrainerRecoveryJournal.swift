import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A pending physical trainer session, not a stored authorization to restart it.
struct TrainerRecoveryIncident: Codable, Equatable {
    let trainerID: UUID
    let firstCommand: String
    let createdAt: Date

    var isValid: Bool {
        !firstCommand.isEmpty && firstCommand.utf8.count <= 160 &&
            createdAt.timeIntervalSince1970.isFinite
    }
}

protocol TrainerRecoveryPersisting {
    func load() throws -> TrainerRecoveryIncident?
    func save(_ incident: TrainerRecoveryIncident?) throws
}

enum TrainerRecoveryJournalError: Error {
    case invalidRecord, differentTrainer, storageUnavailable
}

/// One small app-private file. Every state change is atomic and synchronized
/// before its caller may send a new start/load command or release a stop latch.
final class FileTrainerRecoveryStorage: TrainerRecoveryPersisting {
    private struct Envelope: Codable {
        let version: Int
        let incident: TrainerRecoveryIncident?
        enum CodingKeys: String, CodingKey { case version, incident }
        init(version: Int, incident: TrainerRecoveryIncident?) {
            self.version = version; self.incident = incident
        }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard values.contains(.incident) else { throw TrainerRecoveryJournalError.invalidRecord }
            version = try values.decode(Int.self, forKey: .version)
            incident = try values.decodeIfPresent(TrainerRecoveryIncident.self, forKey: .incident)
        }
        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(version, forKey: .version)
            if let incident { try values.encode(incident, forKey: .incident) }
            else { try values.encodeNil(forKey: .incident) }
        }
    }
    let url: URL?

    init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .applicationSupportDirectory,
            in: .userDomainMask).first?.appendingPathComponent("BikeXercise", isDirectory: true)
            .appendingPathComponent("trainer-recovery-v1.json")
    }

    func load() throws -> TrainerRecoveryIncident? {
        guard let url else { throw TrainerRecoveryJournalError.storageUnavailable }
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        guard data.count <= 4096 else { throw TrainerRecoveryJournalError.invalidRecord }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard envelope.version == 1, envelope.incident?.isValid != false else {
            throw TrainerRecoveryJournalError.invalidRecord
        }
        return envelope.incident
    }

    func save(_ incident: TrainerRecoveryIncident?) throws {
        guard let url else { throw TrainerRecoveryJournalError.storageUnavailable }
        guard incident?.isValid != false else { throw TrainerRecoveryJournalError.invalidRecord }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Envelope(version: 1, incident: incident))
        try data.write(to: url, options: .atomic)
        let file = try FileHandle(forUpdating: url)
        do { try file.synchronize(); try file.close() }
        catch { try? file.close(); throw error }
        #if canImport(Darwin) || canImport(Glibc)
        let descriptor = open(directory.path, O_RDONLY)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { _ = close(descriptor) }
        guard fsync(descriptor) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        #endif
    }
}

/// Serially used by SensorHub on the main queue. A storage error never means
/// that a prior incident vanished. Reconnection/selection cannot change owner.
final class TrainerRecoveryJournal {
    private let storage: any TrainerRecoveryPersisting
    private(set) var incident: TrainerRecoveryIncident?
    private(set) var storageUnavailable = false
    private var needsSynchronization = false

    init(storage: any TrainerRecoveryPersisting) {
        self.storage = storage
        reload()
    }

    @discardableResult
    func reload() -> Bool {
        do {
            let loaded = try storage.load()
            // A failed save may have reached disk before its sync failed. Keep
            // either known pending owner until an explicit matching clear.
            if let current = incident, let loaded, current.trainerID != loaded.trainerID {
                throw TrainerRecoveryJournalError.differentTrainer
            }
            if let loaded { incident = loaded }
            storageUnavailable = false
            return true
        } catch { storageUnavailable = true; return false }
    }

    func arm(trainerID: UUID, command: String, now: Date = Date()) throws {
        if storageUnavailable { guard reload() else { throw TrainerRecoveryJournalError.storageUnavailable } }
        if let incident {
            guard incident.trainerID == trainerID else { throw TrainerRecoveryJournalError.differentTrainer }
            if needsSynchronization {
                do { try storage.save(incident); needsSynchronization = false; storageUnavailable = false }
                catch { storageUnavailable = true; throw error }
            }
            return
        }
        let candidate = TrainerRecoveryIncident(trainerID: trainerID, firstCommand: command, createdAt: now)
        // Keep ownership even when an atomic write succeeded but sync failed.
        incident = candidate
        do { try storage.save(candidate); storageUnavailable = false; needsSynchronization = false }
        catch { storageUnavailable = true; needsSynchronization = true; throw error }
    }

    func clear(matching trainerID: UUID) throws {
        if storageUnavailable { guard reload() else { throw TrainerRecoveryJournalError.storageUnavailable } }
        guard incident == nil || incident?.trainerID == trainerID else {
            throw TrainerRecoveryJournalError.differentTrainer
        }
        do {
            try storage.save(nil)
            incident = nil
            storageUnavailable = false
            needsSynchronization = false
        } catch { storageUnavailable = true; throw error }
    }
}
