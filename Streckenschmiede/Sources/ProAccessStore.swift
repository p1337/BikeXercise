import Foundation
import Combine
import Security
#if canImport(UIKit)
import UIKit
#endif

enum ProTrialLoadResult {
    case absent
    case record(ProTrialRecord)
    case claimedWithoutRecord
}

@MainActor
protocol ProTrialPersisting {
    func load() throws -> ProTrialLoadResult
    func save(_ record: ProTrialRecord) throws
}

@MainActor
protocol ProTrialSecureStorage {
    func read() throws -> Data?
    func write(_ data: Data) throws
}

enum ProTrialStorageError: Error {
    case keychain(OSStatus)
    case invalidRecord
}

/// The real implementation is the StoreKit verification boundary. Keeping this
/// contract separate makes existing local Pro tests independent of Store APIs.
@MainActor protocol ProStoreEntitlementProviding: AnyObject {
    var grantPublisher: AnyPublisher<StoreAccessGrant?, Never> { get }
    func refreshAccess() -> StoreAccessGrant?
}

/// App-owned trial metadata; no device identifier, account or payment data.
@MainActor
final class KeychainProTrialStorage: ProTrialSecureStorage {
    private let service: String
    private let account = "initial-pro-trial-v1"

    init(service: String = "de.p1337.LoRaLab.pro-trial") { self.service = service }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ProTrialStorageError.keychain(status) }
        guard let data = result as? Data else { throw ProTrialStorageError.invalidRecord }
        return data
    }

    func write(_ data: Data) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            for (key, value) in attributes { item[key] = value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ProTrialStorageError.keychain(status) }
    }
}

/// Keychain is authoritative. A local mirror can recover the same original
/// period if the keychain item is missing; a claimed but lost/corrupt record
/// never receives a new trial. This is not a server-verified one-person claim.
@MainActor
final class ProTrialJournal: ProTrialPersisting {
    static let mirrorKey = "bikexercise.proTrial.record.v1"
    static let claimedKey = "bikexercise.proTrial.claimed.v1"
    private let defaults: UserDefaults
    private let secure: any ProTrialSecureStorage

    init(defaults: UserDefaults, secure: any ProTrialSecureStorage) {
        self.defaults = defaults
        self.secure = secure
    }

    func load() throws -> ProTrialLoadResult {
        if let data = try secure.read() { return .record(try decode(data)) }
        let wasClaimed = defaults.bool(forKey: Self.claimedKey)
        if let data = defaults.data(forKey: Self.mirrorKey) {
            guard let record = try? decode(data) else { return .claimedWithoutRecord }
            try secure.write(data)
            return .record(record)
        }
        if wasClaimed || defaults.object(forKey: Self.mirrorKey) != nil { return .claimedWithoutRecord }
        return .absent
    }

    func save(_ record: ProTrialRecord) throws {
        guard record.isValid else { throw ProTrialStorageError.invalidRecord }
        let data = try JSONEncoder().encode(record)
        // Never grant a new trial on a successful preferences-only write.
        try secure.write(data)
        defaults.set(data, forKey: Self.mirrorKey)
        defaults.set(true, forKey: Self.claimedKey)
    }

    private func decode(_ data: Data) throws -> ProTrialRecord {
        let record = try JSONDecoder().decode(ProTrialRecord.self, from: data)
        guard record.isValid else { throw ProTrialStorageError.invalidRecord }
        return record
    }
}

/// One observable source for every entry point. Call allows/refresh at each
/// real start, resume, mode switch and reconnect; hasPro alone is for display.
/// Expiry grants no session lease. Callers must use their existing safe stop
/// and recovery path when access changes, and must always allow emergency stop.
@MainActor
final class ProAccessStore: ObservableObject {
    static let shared = ProAccessStore(
        defaults: .standard,
        verifiedAdHocChannel: BetaChannelEvidencePolicy.verifiedCurrentBuild,
        persistence: ProTrialJournal(defaults: .standard, secure: KeychainProTrialStorage()),
        automaticallyRefresh: true
    )
    static let prefersFreeKey = "bikexercise.proAccess.prefersFree.v1"

    @Published private(set) var state: ProAccessState = .free
    @Published private(set) var trialEndsAt: Date?
    @Published private(set) var trialMinutesRemaining = 0
    @Published private(set) var storageNotice: String?
    let eligibleForFreeBeta: Bool

    private let defaults: UserDefaults
    private let beta: BetaAccess
    private let persistence: any ProTrialPersisting
    private let clock: () -> ProAccessClockSample
    private let automaticallyRefresh: Bool
    private var trial: ProTrialRecord?
    private var loaded = false
    private var missingClaimedRecord = false
    private var storageAvailable = false
    private var needsSave = false
    private var lastSavedHighWater: Date?
    private var timer: Timer?
    private var nextRefreshUptime: TimeInterval?
    private var timerGeneration = UUID()
    private var activationObserver: NSObjectProtocol?
    private var storeProvider: (any ProStoreEntitlementProviding)?
    private var storeSubscription: AnyCancellable?
    private var currentStoreGrant: StoreAccessGrant?
    private var refreshInProgress = false
    private var currentDecision: ProAccessState = .free

    init(defaults: UserDefaults, verifiedAdHocChannel: Bool,
         persistence: any ProTrialPersisting,
         clock: @escaping () -> ProAccessClockSample = {
             ProAccessClockSample(wallDate: Date(), uptime: ProcessInfo.processInfo.systemUptime)
         }, automaticallyRefresh: Bool = false) {
        self.defaults = defaults
        self.eligibleForFreeBeta = verifiedAdHocChannel
        self.beta = BetaAccess(defaults: defaults, verifiedAdHocChannel: verifiedAdHocChannel)
        self.persistence = persistence
        self.clock = clock
        self.automaticallyRefresh = automaticallyRefresh
        refresh()
        #if canImport(UIKit)
        if automaticallyRefresh {
            activationObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refresh() }
            }
        }
        #endif
    }

    deinit {
        timer?.invalidate()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    }

    var hasPro: Bool { state.hasPro }
    var accountStatus: String { state.accountStatus }
    var prefersFree: Bool { defaults.bool(forKey: Self.prefersFreeKey) }
    var canResumeTrial: Bool { prefersFree && storageAvailable && trial?.hasEnded == false }
    var trialHasEnded: Bool { trial?.hasEnded == true || missingClaimedRecord }
    var canResumeStoreAccess: Bool { prefersFree && currentStoreGrant != nil }

    func useStoreProvider(_ provider: any ProStoreEntitlementProviding) {
        if storeProvider === provider { refresh(); return }
        storeSubscription?.cancel()
        storeProvider = provider
        currentStoreGrant = provider.refreshAccess()
        storeSubscription = provider.grantPublisher.sink { [weak self] newGrant in
            guard let self else { return }
            // Published emits the new value during willSet. Use that value,
            // without reading the provider's not-yet-assigned property again.
            self.currentStoreGrant = newGrant
            _ = self.resolveAccess(refreshStoreProvider: false)
        }
        refresh()
    }

    var trialRemainingText: String {
        let minutes = trialMinutesRemaining
        if minutes <= 0 { return "Testphase beendet" }
        if minutes >= 24 * 60 {
            return "Noch \(minutes / (24 * 60)) Tage \((minutes / 60) % 24) Std."
        }
        if minutes >= 60 { return "Noch \(minutes / 60) Std. \(minutes % 60) Min." }
        return "Noch \(minutes) Min."
    }

    @discardableResult
    func refresh() -> ProAccessState {
        resolveAccess(refreshStoreProvider: true)
    }

    @discardableResult
    private func resolveAccess(refreshStoreProvider: Bool) -> ProAccessState {
        if refreshInProgress { return currentDecision }
        refreshInProgress = true
        currentDecision = state
        defer { refreshInProgress = false }
        if refreshStoreProvider { currentStoreGrant = storeProvider?.refreshAccess() }
        let sample = clock()
        var notice: String?
        if !eligibleForFreeBeta {
            // Public/TestFlight access requires an actual StoreKit trial or
            // paid entitlement. A local Ad Hoc clock never becomes a public
            // purchase/claim, and its stored period is preserved unchanged.
            storageAvailable = false
        } else if !sample.isValid {
            storageAvailable = false
            notice = "Die Testzeit konnte nicht geprüft werden. Free bleibt verfügbar."
        } else {
            if !loaded {
                do {
                    switch try persistence.load() {
                    case .absent:
                        trial = ProTrialRecord.begin(at: sample)
                        needsSave = true
                    case .record(let record):
                        guard record.isValid else { throw ProTrialStorageError.invalidRecord }
                        trial = record
                        needsSave = true
                    case .claimedWithoutRecord:
                        missingClaimedRecord = true
                    }
                    loaded = true
                } catch {
                    storageAvailable = false
                    notice = "Der Pro-Test konnte nicht sicher geladen werden. Free und deine Daten bleiben verfügbar."
                }
            }
            if var current = trial {
                let wasEnded = current.hasEnded
                let uptimeReset = sample.uptime < current.lastUptime
                if current.advance(to: sample) {
                    trial = current
                    let checkpointDue = !wasEnded &&
                        current.highWaterDate.timeIntervalSince(lastSavedHighWater ?? current.startedAt) >= 60
                    if needsSave || !storageAvailable || checkpointDue || (!wasEnded && uptimeReset) || (!wasEnded && current.hasEnded) {
                        do {
                            try persistence.save(current)
                            storageAvailable = true
                            needsSave = false
                            lastSavedHighWater = current.highWaterDate
                        } catch {
                            storageAvailable = false
                            needsSave = true
                            notice = "Der Testzeitraum konnte nicht sicher gespeichert werden. Free bleibt verfügbar."
                        }
                    }
                } else {
                    storageAvailable = false
                    notice = "Die gespeicherte Testzeit ist ungültig. Free bleibt verfügbar."
                }
            } else if missingClaimedRecord {
                storageAvailable = false
                notice = "Die bereits begonnene Testphase konnte nicht wiederhergestellt werden. Free bleibt verfügbar."
            }
        }
        let next = ProAccessPolicy.resolve(trial: trial, trialStorageAvailable: storageAvailable,
                                           verifiedBetaPro: beta.state == .betaPremium,
                                           prefersFree: prefersFree, currentStoreGrant: currentStoreGrant)
        currentDecision = next
        if trialEndsAt != trial?.endsAt { trialEndsAt = trial?.endsAt }
        let minutes = Int(ceil((trial?.remaining ?? 0) / 60))
        if trialMinutesRemaining != minutes { trialMinutesRemaining = minutes }
        if storageNotice != notice { storageNotice = notice }
        if state != next { state = next }
        if automaticallyRefresh { scheduleRefresh(sample: sample) }
        return state
    }

    func allows(_ feature: ProFeature) -> Bool {
        ProAccessPolicy.allows(feature, state: refresh())
    }

    @discardableResult
    func activateFreeBeta() -> Bool {
        guard beta.activateFreeBeta() else { return false }
        defaults.set(false, forKey: Self.prefersFreeKey)
        return refresh() == .betaPro
    }

    func returnToDemo() {
        beta.returnToDemo()
        defaults.set(true, forKey: Self.prefersFreeKey)
        refresh()
    }

    @discardableResult
    func resumeTrial() -> Bool {
        refresh()
        guard canResumeTrial else { return false }
        defaults.set(false, forKey: Self.prefersFreeKey)
        return refresh().hasPro
    }

    @discardableResult
    func resumeStoreAccess() -> Bool {
        refresh()
        guard currentStoreGrant != nil else { return false }
        defaults.set(false, forKey: Self.prefersFreeKey)
        return refresh().hasPro
    }

    private func scheduleRefresh(sample: ProAccessClockSample) {
        let remaining = trial?.remaining ?? 0
        let delay = remaining > 0 ? min(60, max(0.05, remaining)) : 60
        if let nextRefreshUptime, timer?.isValid == true, sample.isValid,
           nextRefreshUptime >= sample.uptime,
           nextRefreshUptime <= sample.uptime + delay { return }
        timer?.invalidate()
        let generation = UUID()
        timerGeneration = generation
        nextRefreshUptime = sample.isValid ? sample.uptime + delay : nil
        let refreshTimer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.timerGeneration == generation else { return }
                self.timer = nil
                self.nextRefreshUptime = nil
                self.refresh()
            }
        }
        timer = refreshTimer
        RunLoop.main.add(refreshTimer, forMode: .common)
    }
}
