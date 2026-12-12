import Foundation
import Combine
import StoreKit
#if canImport(UIKit)
import UIKit
#endif

/// Display values originate only from a successfully loaded StoreKit Product.
struct StoreProductOffer: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let displayPrice: String
    let kind: StoreAccessProductKind
    let subscriptionPeriod: String?
}

/// Prepared StoreKit 2 boundary. The shipping configuration is empty/disabled.
/// No stored paid flag, fake receipt, local purchase or automatic restore call.
@MainActor
final class StoreKitProAccessStore: ObservableObject, ProStoreEntitlementProviding {
    static let shared = StoreKitProAccessStore(automaticallyStart: true)
    @Published private(set) var grant: StoreAccessGrant?
    @Published private(set) var offers: [StoreProductOffer] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoadingOffers = false
    @Published private(set) var isPurchasing = false
    @Published private(set) var isRestoring = false
    @Published private(set) var status = "Store-Käufe sind noch nicht eingerichtet."
    @Published private(set) var notice: String?
    @Published private(set) var trialPreviouslyClaimed = false
    @Published private(set) var publicTrialEndsAt: Date?
    @Published private(set) var minutesRemaining = 0

    let configuration: StoreProductConfiguration
    private let timeKeeper: StoreAccessTimeKeeper
    private var products: [String: Product] = [:]
    private var current: [StoreTransactionVerification] = []
    private var trialHistory: [StoreTransactionVerification]?
    private var statuses: [StoreSubscriptionStatusFacts] = []
    private var currentIsComplete = false
    private var latestSigningDate: Date?
    private var evaluatedGrants: [StoreAccessGrant] = []
    private var entitlementReadNotice: String?
    private var updateGuard = StoreEntitlementUpdateGuard()
    private var isEvaluatingAccess = false
    private var currentEvaluation: StoreAccessGrant?
    private var started = false
    private var listener: Task<Void, Never>?
    private var refreshTask: Task<Bool, Never>?
    private var refreshRequested = false
    private var generation: UInt64 = 0
    private var timer: Timer?
    private var timerGeneration = UUID()
    private var nextRefreshUptime: TimeInterval?
    private var activationObserver: NSObjectProtocol?

    init(configuration: StoreProductConfiguration = .current,
         timeKeeper: StoreAccessTimeKeeper? = nil, automaticallyStart: Bool = false) {
        self.configuration = configuration
        self.timeKeeper = timeKeeper ?? StoreAccessTimeKeeper(persistence: KeychainStoreAccessClockJournal())
        if automaticallyStart { start() }
    }

    deinit {
        listener?.cancel(); refreshTask?.cancel(); timer?.invalidate()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    }

    var isConfigured: Bool {
        configuration.isConfigured && Bundle.main.bundleIdentifier == configuration.bundleID
    }
    var canPurchase: Bool { isConfigured && AppStore.canMakePayments && !isPurchasing && !isRestoring }
    var grantPublisher: AnyPublisher<StoreAccessGrant?, Never> { $grant.eraseToAnyPublisher() }
    var hasReadCurrentRights: Bool { currentIsComplete }
    var hasVerifiedTrialHistory: Bool {
        guard currentIsComplete, let trialHistory else { return false }
        return trialHistory.allSatisfy { if case .verified = $0 { return true }; return false }
    }

    func start() {
        guard !started, isConfigured else { return }
        started = true
        // Start listening before the first currentEntitlements enumeration.
        listener = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self, !Task.isCancelled else { return }
                self.consumeUpdate(result)
            }
        }
        #if canImport(UIKit)
        activationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in _ = await self?.refreshEntitlements() }
        }
        #endif
        Task { [weak self] in _ = await self?.refreshEntitlements() }
    }

    /// Synchronous runtime gate used by the central Pro store at every start.
    /// Timed rights use the persisted high-water/uptime clock; an unavailable
    /// clock cannot extend a trial or subscription. Lifetime remains separate.
    @discardableResult
    func refreshAccess() -> StoreAccessGrant? {
        // Published emits during willSet. A central entitlement observer may
        // synchronously re-enter this gate; return this already computed new
        // decision rather than publishing recursively from the old value.
        if isEvaluatingAccess { return currentEvaluation }
        isEvaluatingAccess = true
        defer { isEvaluatingAccess = false }
        guard isConfigured, currentIsComplete else {
            currentEvaluation = nil
            if grant != nil { grant = nil }
            return nil
        }
        let safeNow = timeKeeper.now(verifiedSigningDate: latestSigningDate)
        let evaluationDate = safeNow ?? latestSigningDate ?? Date()
        var candidates = StoreEntitlementPolicy.grants(configuration: configuration, current: current,
            currentIsComplete: currentIsComplete, trialHistory: trialHistory,
            subscriptionStatuses: statuses, now: evaluationDate)
        if safeNow == nil { candidates.removeAll { $0.kind != .lifetime } }
        evaluatedGrants = candidates
        let next = StoreEntitlementPolicy.preferred(candidates, at: evaluationDate)
        currentEvaluation = next
        let minutes = next?.endsAt.map { Int(ceil(max(0, $0.timeIntervalSince(evaluationDate)) / 60)) } ?? 0
        if minutesRemaining != minutes { minutesRemaining = minutes }
        if next != grant { grant = next }
        notice = timeKeeper.notice ?? entitlementReadNotice
        scheduleExpiryCheck(at: evaluationDate)
        return next
    }

    /// Read-only rights refresh; never calls AppStore.sync or purchase().
    @discardableResult
    func refreshEntitlements() async -> Bool {
        guard isConfigured else { return false }
        refreshRequested = true
        generation &+= 1
        if let refreshTask { return await refreshTask.value }
        isRefreshing = true
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            defer { self.refreshTask = nil; self.isRefreshing = false }
            var completed = false
            while self.refreshRequested && !Task.isCancelled {
                self.refreshRequested = false
                let revision = self.generation
                completed = await self.readCurrent(revision: revision)
                if revision != self.generation { self.refreshRequested = true }
            }
            return completed
        }
        refreshTask = task
        return await task.value
    }

    func loadOffers() async {
        guard isConfigured, !isLoadingOffers else { return }
        isLoadingOffers = true
        defer { isLoadingOffers = false }
        do {
            let actual = try await Product.products(for: configuration.products.map(\.id))
            guard !Task.isCancelled else { return }
            guard Set(actual.map(\.id)).count == actual.count else { throw StoreAccessAdapterFailure.ambiguousProducts }
            var accepted: [String: Product] = [:]
            var displayed: [StoreProductOffer] = []
            for product in actual {
                guard configuration.acceptsProduct(id: product.id, type: Self.productType(product.type),
                    price: product.price, subscriptionGroupID: product.subscription?.subscriptionGroupID),
                    let definition = configuration.definition(for: product.id) else { continue }
                accepted[product.id] = product
                displayed.append(StoreProductOffer(id: product.id, name: product.displayName,
                    detail: product.description, displayPrice: product.displayPrice,
                    kind: definition.kind, subscriptionPeriod: product.subscription.map { Self.period($0.subscriptionPeriod) }))
            }
            products = accepted
            offers = displayed.sorted { a, b in
                let order: [StoreAccessProductKind] = [.trial72Hours, .lifetime, .autoRenewable]
                return (order.firstIndex(of: a.kind) ?? 3, a.id) < (order.firstIndex(of: b.kind) ?? 3, b.id)
            }
            status = offers.isEmpty ? "Die konfigurierten Produkte sind im App Store derzeit nicht verfügbar." : "Preise und Laufzeiten direkt aus dem App Store."
        } catch { status = "Store-Angebote konnten nicht geladen werden: " + error.localizedDescription }
    }

    /// Call only from an explicit tap on this exact displayed offer. A changed
    /// price/catalogue requires a new selection; Apple's sheet confirms price.
    @discardableResult
    func purchase(_ displayed: StoreProductOffer) async -> Bool {
        guard canPurchase, offers.contains(displayed), let product = products[displayed.id],
              product.displayPrice == displayed.displayPrice,
              configuration.acceptsProduct(id: product.id, type: Self.productType(product.type),
                price: product.price, subscriptionGroupID: product.subscription?.subscriptionGroupID) else {
            status = "Das Angebot ist nicht verfügbar oder wurde geändert. Bitte erneut auswählen."
            return false
        }
        if displayed.kind == .trial72Hours, !hasVerifiedTrialHistory || trialPreviouslyClaimed {
            status = trialPreviouslyClaimed ? "Diese Store-Testphase wurde bereits beansprucht und beginnt nicht erneut." :
                "Vor dem Testbeginn müssen die bisherigen Store-Rechte vollständig geprüft sein."
            return false
        }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result,
                      transaction.productID == displayed.id,
                      StoreEntitlementPolicy.isAllowedIdentity(Self.facts(transaction), configuration: configuration) else {
                    status = "Der Kaufbeleg konnte nicht verifiziert werden. Es wurde kein Pro-Recht daraus vergeben."
                    _ = await refreshEntitlements()
                    return false
                }
                let refreshed = await refreshEntitlements()
                if refreshed, processed(transaction) { await transaction.finish() }
                let provisioned = refreshed && evaluatedGrants.contains { $0.transactionID == transaction.id && $0.productID == transaction.productID }
                status = provisioned ? "Verifizierter Store-Zugang ist verfügbar." :
                    "Der Store-Beleg wird weiter geprüft; derzeit ist daraus kein aktiver Pro-Zugang bestätigt."
                return provisioned
            case .pending:
                status = "Der Kauf wartet auf Bestätigung. Nach Freigabe wird der Store-Zugang automatisch geprüft."
                return false
            case .userCancelled:
                status = "Kauf abgebrochen."
                return false
            @unknown default:
                status = "Der App Store hat noch keinen eindeutigen Kaufabschluss gemeldet."
                return false
            }
        } catch { status = "Kauf konnte nicht abgeschlossen werden: " + error.localizedDescription; return false }
    }

    /// Explicit Restore button only. Apple may display its authentication UI.
    @discardableResult
    func restorePurchases() async -> Bool {
        guard isConfigured, !isRestoring, !isPurchasing else { return false }
        isRestoring = true
        defer { isRestoring = false }
        do {
            try await AppStore.sync()
            let complete = await refreshEntitlements()
            status = complete && grant != nil ? "Verifizierter Store-Zugang wiederhergestellt." :
                "Keine aktuell gültige, konfigurierte Pro-Berechtigung bestätigt."
            return complete && grant != nil
        } catch { status = "Wiederherstellung nicht abgeschlossen: " + error.localizedDescription; return false }
    }

    private func consumeUpdate(_ result: VerificationResult<Transaction>) {
        guard isConfigured else { return }
        guard case .verified(let transaction) = result,
              StoreEntitlementPolicy.isAllowedIdentity(Self.facts(transaction), configuration: configuration) else {
            // An unverified callback grants nothing. Re-read authoritative
            // current rights instead of promoting its untrusted payload.
            Task { [weak self] in _ = await self?.refreshEntitlements() }
            return
        }
        if transaction.revocationDate != nil || transaction.isUpgraded {
            updateGuard.observe(.verified(Self.facts(transaction)), configuration: configuration)
            current = updateGuard.retainCurrent(current)
            refreshAccess()
        }
        // Keep consuming updates while a network-backed subscription status
        // query is pending; a later refund must invalidate access immediately.
        Task { [weak self] in
            guard let self else { return }
            if await self.refreshEntitlements(), self.processed(transaction) { await transaction.finish() }
        }
    }

    private func processed(_ transaction: Transaction) -> Bool {
        guard currentIsComplete else { return false }
        if transaction.revocationDate != nil || transaction.isUpgraded { return true }
        // A successful refresh by itself is not evidence that the newly
        // purchased transaction has appeared and its access was provisioned.
        return evaluatedGrants.contains { $0.transactionID == transaction.id && $0.productID == transaction.productID }
    }

    private func readCurrent(revision: UInt64) async -> Bool {
        var seen: [StoreTransactionVerification] = []
        for await result in Transaction.currentEntitlements {
            guard !Task.isCancelled, revision == generation else { return false }
            seen.append(Self.verification(result))
        }
        guard !Task.isCancelled, revision == generation else { return false }
        var history: [StoreTransactionVerification]?
        var readNotice: String?
        if configuration.products.contains(where: { $0.kind == .trial72Hours }) {
            var all: [StoreTransactionVerification] = []
            for await result in Transaction.all {
                guard !Task.isCancelled, revision == generation else { return false }
                switch result {
                case .verified(let transaction):
                    if configuration.definition(for: transaction.productID)?.kind == .trial72Hours {
                        all.append(.verified(Self.facts(transaction)))
                    }
                case .unverified:
                    // Its product/date cannot be trusted to exclude an older
                    // free claim. Paid verified rights are evaluated separately.
                    all.append(.unverified)
                    readNotice = "Der frühere Store-Verlauf ist nicht vollständig verifizierbar. Ein neuer Gratis-Test bleibt gesperrt, bis der Verlauf geprüft werden kann."
                }
            }
            history = all
        }
        let allowed = seen.compactMap { result -> StoreTransactionFacts? in
            guard case .verified(let facts) = result,
                  StoreEntitlementPolicy.isAllowedIdentity(facts, configuration: configuration) else { return nil }
            return facts
        }
        let groups = Set(allowed.compactMap { $0.productType == .autoRenewable ? $0.subscriptionGroupID : nil })
        var subscription: [StoreSubscriptionStatusFacts] = []
        for group in groups {
            do {
                let actual = try await Product.SubscriptionInfo.status(for: group)
                guard !Task.isCancelled, revision == generation else { return false }
                subscription += actual.map { Self.subscriptionFacts($0) }
            } catch {
                if readNotice == nil {
                    readNotice = "Die aktuelle Abo-Verlängerung ist nicht lesbar. Eine Verlängerung wird erst aus einem verifizierten Beleg übernommen."
                }
            }
        }
        guard !Task.isCancelled, revision == generation else { return false }
        for result in seen { updateGuard.observe(result, configuration: configuration) }
        current = updateGuard.retainCurrent(seen)
        currentIsComplete = true; trialHistory = history; statuses = subscription
        let firstTrial = history?.compactMap { result -> Date? in
            guard case .verified(let transaction) = result,
                  StoreEntitlementPolicy.isAllowedIdentity(transaction, configuration: configuration),
                  configuration.definition(for: transaction.productID)?.kind == .trial72Hours else { return nil }
            return transaction.originalPurchaseDate
        }.min()
        trialPreviouslyClaimed = firstTrial != nil
        publicTrialEndsAt = firstTrial.map { $0.addingTimeInterval(StoreEntitlementPolicy.publicTrialDuration) }
        let renewalSigningDates = subscription.compactMap { state -> Date? in
            guard case .verified(let transaction) = state.transaction,
                  StoreEntitlementPolicy.isAllowedIdentity(transaction, configuration: configuration),
                  case .verified(let renewal) = state.renewal,
                  renewal.originalTransactionID == transaction.originalID,
                  renewal.currentProductID == transaction.productID else { return nil }
            return renewal.signedDate
        }
        latestSigningDate = (allowed.map(\.signedDate) + renewalSigningDates).max()
        entitlementReadNotice = readNotice
        refreshAccess()
        return true
    }

    private func scheduleExpiryCheck(at now: Date) {
        guard started, isConfigured else { return }
        let remaining = grant?.endsAt.map { max(0.05, $0.timeIntervalSince(now)) } ?? 60
        let delay = min(60, remaining)
        let uptime = ProcessInfo.processInfo.systemUptime
        if let nextRefreshUptime, timer?.isValid == true,
           nextRefreshUptime >= uptime, nextRefreshUptime <= uptime + delay { return }
        timer?.invalidate()
        let token = UUID(); timerGeneration = token; nextRefreshUptime = uptime + delay
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.timerGeneration == token else { return }
                self.timer = nil; self.nextRefreshUptime = nil
                self.refreshAccess()
                _ = await self.refreshEntitlements()
            }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private static func verification(_ result: VerificationResult<Transaction>) -> StoreTransactionVerification {
        guard case .verified(let transaction) = result else { return .unverified }
        return .verified(facts(transaction))
    }
    private static func facts(_ transaction: Transaction) -> StoreTransactionFacts {
        StoreTransactionFacts(id: transaction.id, originalID: transaction.originalID,
            productID: transaction.productID, bundleID: transaction.appBundleID,
            productType: productType(transaction.productType), environment: environment(transaction.environment),
            purchaseDate: transaction.purchaseDate, originalPurchaseDate: transaction.originalPurchaseDate,
            signedDate: transaction.signedDate, expirationDate: transaction.expirationDate,
            revocationDate: transaction.revocationDate, isUpgraded: transaction.isUpgraded,
            subscriptionGroupID: transaction.subscriptionGroupID)
    }
    private static func subscriptionFacts(_ status: Product.SubscriptionInfo.Status) -> StoreSubscriptionStatusFacts {
        let state: StoreSubscriptionStatusFacts.State
        switch status.state {
        case .subscribed: state = .subscribed
        case .inGracePeriod: state = .inGracePeriod
        case .inBillingRetryPeriod: state = .inBillingRetryPeriod
        case .expired: state = .expired
        case .revoked: state = .revoked
        default: state = .unknown
        }
        let renewal: StoreRenewalVerification
        if case .verified(let value) = status.renewalInfo {
            renewal = .verified(.init(originalTransactionID: value.originalTransactionID,
                currentProductID: value.currentProductID, signedDate: value.signedDate,
                gracePeriodExpirationDate: value.gracePeriodExpirationDate))
        } else { renewal = .unverified }
        return .init(state: state, transaction: verification(status.transaction), renewal: renewal)
    }
    private static func productType(_ type: Product.ProductType) -> StoreAccessProductType {
        switch type {
        case .nonConsumable: return .nonConsumable
        case .autoRenewable: return .autoRenewable
        case .nonRenewable: return .nonRenewing
        case .consumable: return .consumable
        default: return .unknown
        }
    }
    private static func environment(_ value: AppStore.Environment) -> StoreAccessEnvironment {
        switch value {
        case .production: return .production
        case .sandbox: return .sandbox
        case .xcode: return .xcode
        default: return .unknown
        }
    }
    private static func period(_ period: Product.SubscriptionPeriod) -> String {
        let unit: String
        switch period.unit {
        case .day: unit = period.value == 1 ? "Tag" : "Tage"
        case .week: unit = period.value == 1 ? "Woche" : "Wochen"
        case .month: unit = period.value == 1 ? "Monat" : "Monate"
        case .year: unit = period.value == 1 ? "Jahr" : "Jahre"
        @unknown default: return "Laufzeit laut App Store"
        }
        return "\(period.value) \(unit)"
    }
}

private enum StoreAccessAdapterFailure: Error { case ambiguousProducts }
