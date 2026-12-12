import Foundation
import Security

@MainActor protocol StoreAccessClockPersisting {
    func load() throws -> StoreAccessClockRecord?
    func save(_ record: StoreAccessClockRecord) throws
}

/// Stores a time high-water mark only, never a purchase/paid flag or Apple ID.
@MainActor final class KeychainStoreAccessClockJournal: StoreAccessClockPersisting {
    enum Failure: Error { case keychain(OSStatus), corrupt, previouslyClaimed }
    private let defaults: UserDefaults
    private let service: String
    private let mirrorKey = "bikexercise.storeClock.record.v1"
    private let claimedKey = "bikexercise.storeClock.claimed.v1"
    init(defaults: UserDefaults = .standard, service: String = "de.p1337.LoRaLab.store-access-clock") {
        self.defaults = defaults; self.service = service
    }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "evaluation-clock-v1",
         kSecAttrSynchronizable as String: false]
    }
    private func decode(_ data: Data) throws -> StoreAccessClockRecord {
        let value = try JSONDecoder().decode(StoreAccessClockRecord.self, from: data)
        guard value.isValid else { throw Failure.corrupt }
        return value
    }
    func load() throws -> StoreAccessClockRecord? {
        var request = query
        request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecSuccess {
            guard let data = result as? Data else { throw Failure.corrupt }
            return try decode(data)
        }
        guard status == errSecItemNotFound else { throw Failure.keychain(status) }
        if let mirror = defaults.data(forKey: mirrorKey) {
            let existing = try decode(mirror)
            try save(existing)
            return existing
        }
        guard !defaults.bool(forKey: claimedKey), defaults.object(forKey: mirrorKey) == nil else {
            throw Failure.previouslyClaimed
        }
        return nil
    }
    func save(_ record: StoreAccessClockRecord) throws {
        guard record.isValid else { throw Failure.corrupt }
        let data = try JSONEncoder().encode(record)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            for (key, value) in attributes { item[key] = value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        defaults.set(data, forKey: mirrorKey); defaults.set(true, forKey: claimedKey)
    }
}

@MainActor final class StoreAccessTimeKeeper {
    private let persistence: any StoreAccessClockPersisting
    private let sample: () -> StoreAccessClockRecord.Sample
    private var record: StoreAccessClockRecord?
    private var loaded = false
    private var mustSave = false
    private var lastSaved: Date?
    private(set) var notice: String?

    init(persistence: any StoreAccessClockPersisting,
         sample: @escaping () -> StoreAccessClockRecord.Sample = {
             .init(wallDate: Date(), uptime: ProcessInfo.processInfo.systemUptime)
         }) {
        self.persistence = persistence; self.sample = sample
    }

    func now(verifiedSigningDate: Date? = nil) -> Date? {
        let current = sample()
        guard current.isValid else { notice = "Die Gerätezeit kann nicht geprüft werden."; return nil }
        do {
            if !loaded {
                record = try persistence.load() ?? StoreAccessClockRecord.begin(current)
                loaded = true; mustSave = true
            }
            guard var next = record, next.isValid else { throw KeychainStoreAccessClockJournal.Failure.corrupt }
            let reboot = current.uptime < next.lastUptime
            let wasQuarantined = next.requiresNewerVerifiedTime
            let signingAdvances = verifiedSigningDate.map { $0 > next.highWaterDate } ?? false
            guard next.advance(current, verifiedSigningDate: verifiedSigningDate) else {
                throw KeychainStoreAccessClockJournal.Failure.corrupt
            }
            record = next
            if mustSave || reboot || signingAdvances || wasQuarantined != next.requiresNewerVerifiedTime ||
                next.highWaterDate.timeIntervalSince(lastSaved ?? .distantPast) >= 60 {
                mustSave = true
                try persistence.save(next)
                lastSaved = next.highWaterDate; mustSave = false
            }
            guard !next.requiresNewerVerifiedTime else {
                notice = "Nach einem Neustart widerspricht die Gerätezeit dem gespeicherten Stand. Befristete Store-Rechte warten auf einen später signierten, verifizierten Store-Beleg. Einmalkäufe bleiben unabhängig."
                return nil
            }
            notice = nil
            return next.highWaterDate
        } catch {
            notice = "Die Frist verifizierter Store-Rechte konnte nicht sicher geprüft werden. Dauerhafte Käufe und die getrennte Beta bleiben unabhängig."
            return nil
        }
    }
}
