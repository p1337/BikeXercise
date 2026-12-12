import Foundation

/// Values copied only from Apple's verified transaction boundary. Deliberately
/// not Codable: no local preference/file can create a purchase or receipt.
struct StoreTransactionFacts: Equatable {
    let id: UInt64
    let originalID: UInt64
    let productID: String
    let bundleID: String
    let productType: StoreAccessProductType
    let environment: StoreAccessEnvironment
    let purchaseDate: Date
    let originalPurchaseDate: Date
    let signedDate: Date
    let expirationDate: Date?
    let revocationDate: Date?
    let isUpgraded: Bool
    let subscriptionGroupID: String?
}

enum StoreTransactionVerification: Equatable {
    case verified(StoreTransactionFacts)
    case unverified
}

struct StoreRenewalFacts: Equatable {
    let originalTransactionID: UInt64
    let currentProductID: String
    let signedDate: Date
    let gracePeriodExpirationDate: Date?
}

enum StoreRenewalVerification: Equatable {
    case verified(StoreRenewalFacts)
    case unverified
}

struct StoreSubscriptionStatusFacts: Equatable {
    enum State: Equatable { case subscribed, inGracePeriod, inBillingRetryPeriod, expired, revoked, unknown }
    let state: State
    let transaction: StoreTransactionVerification
    let renewal: StoreRenewalVerification
}

struct StoreAccessGrant: Equatable {
    let productID: String
    let transactionID: UInt64
    let originalTransactionID: UInt64
    let kind: StoreAccessProductKind
    let environment: StoreAccessEnvironment
    let endsAt: Date?
    let isInGracePeriod: Bool

    func isActive(at now: Date) -> Bool {
        guard now.timeIntervalSince1970.isFinite, now.timeIntervalSince1970 >= 0 else { return false }
        return endsAt.map { $0.timeIntervalSince1970.isFinite && now < $0 } ?? (kind == .lifetime)
    }
}

enum StoreEntitlementPolicy {
    static let publicTrialDuration: TimeInterval = 72 * 60 * 60

    private static func valid(_ date: Date) -> Bool {
        date.timeIntervalSince1970.isFinite && date.timeIntervalSince1970 >= 0
    }

    static func isAllowedIdentity(_ transaction: StoreTransactionFacts,
                                  configuration: StoreProductConfiguration) -> Bool {
        guard let definition = configuration.definition(for: transaction.productID),
              transaction.bundleID == configuration.bundleID,
              configuration.environments.contains(transaction.environment),
              definition.accepts(transaction.productType),
              valid(transaction.purchaseDate), valid(transaction.originalPurchaseDate), valid(transaction.signedDate),
              transaction.originalPurchaseDate <= transaction.purchaseDate,
              transaction.purchaseDate <= transaction.signedDate,
              transaction.expirationDate.map(valid) ?? true,
              transaction.revocationDate.map(valid) ?? true else { return false }
        if definition.kind == .autoRenewable {
            guard let actual = transaction.subscriptionGroupID, !actual.isEmpty,
                  definition.subscriptionGroupID.map({ $0 == actual }) ?? true else { return false }
        }
        return true
    }

    /// current must be a complete currentEntitlements enumeration. Trial
    /// history is a complete Transaction.all enumeration, not a local start.
    /// Old revoked trial purchases still establish the earliest claimed start,
    /// but can never themselves grant access. Restore does not restart 72h.
    static func grants(configuration: StoreProductConfiguration,
                       current: [StoreTransactionVerification], currentIsComplete: Bool,
                       trialHistory: [StoreTransactionVerification]?,
                       subscriptionStatuses: [StoreSubscriptionStatusFacts], now: Date) -> [StoreAccessGrant] {
        guard configuration.isConfigured, currentIsComplete, valid(now) else { return [] }
        return current.compactMap { verification in
            guard case .verified(let transaction) = verification,
                  isAllowedIdentity(transaction, configuration: configuration),
                  transaction.revocationDate == nil, !transaction.isUpgraded,
                  transaction.purchaseDate <= now,
                  let definition = configuration.definition(for: transaction.productID) else { return nil }
            var end: Date?
            var grace = false
            switch definition.kind {
            case .lifetime:
                guard transaction.expirationDate == nil else { return nil }
            case .trial72Hours:
                guard transaction.expirationDate == nil, let trialHistory else { return nil }
                // A fully enumerated but partly unverifiable history is not
                // proof that an earlier claim never existed. Keep that
                // uncertainty instead of silently minting a later trial.
                guard trialHistory.allSatisfy({ if case .verified = $0 { return true }; return false }) else { return nil }
                let knownClaims = trialHistory.compactMap { result -> Date? in
                    guard case .verified(let historical) = result,
                          isAllowedIdentity(historical, configuration: configuration),
                          configuration.definition(for: historical.productID)?.kind == .trial72Hours else { return nil }
                    return historical.originalPurchaseDate
                }
                guard let firstClaim = knownClaims.min(), firstClaim <= transaction.originalPurchaseDate else { return nil }
                end = firstClaim.addingTimeInterval(publicTrialDuration)
                guard let end, valid(end), now < end else { return nil }
            case .autoRenewable:
                guard let expiration = transaction.expirationDate, expiration > transaction.purchaseDate else { return nil }
                let matching = subscriptionStatuses.filter { status in
                    guard case .verified(let actual) = status.transaction else { return false }
                    return isAllowedIdentity(actual, configuration: configuration) &&
                        actual.id == transaction.id && actual.originalID == transaction.originalID &&
                        actual.productID == transaction.productID && actual.bundleID == transaction.bundleID &&
                        actual.environment == transaction.environment && actual.productType == transaction.productType &&
                        actual.purchaseDate == transaction.purchaseDate && actual.originalPurchaseDate == transaction.originalPurchaseDate &&
                        actual.expirationDate == transaction.expirationDate && actual.subscriptionGroupID == transaction.subscriptionGroupID
                }
                if matching.contains(where: {
                    if case .verified(let actual) = $0.transaction, actual.revocationDate != nil || actual.isUpgraded { return true }
                    return $0.state == .revoked || $0.state == .expired
                }) { return nil }
                if expiration > now {
                    end = expiration
                } else {
                    let graceDates = matching.compactMap { status -> Date? in
                        guard status.state == .inGracePeriod, case .verified(let renewal) = status.renewal,
                              renewal.originalTransactionID == transaction.originalID,
                              renewal.currentProductID == transaction.productID,
                              valid(renewal.signedDate), renewal.signedDate <= now,
                              let deadline = renewal.gracePeriodExpirationDate,
                              valid(deadline), deadline > expiration, deadline > now else { return nil }
                        return deadline
                    }
                    guard let deadline = graceDates.min() else { return nil }
                    end = deadline; grace = true
                }
            }
            return StoreAccessGrant(productID: transaction.productID, transactionID: transaction.id,
                originalTransactionID: transaction.originalID, kind: definition.kind,
                environment: transaction.environment, endsAt: end, isInGracePeriod: grace)
        }
    }

    static func preferred(_ grants: [StoreAccessGrant], at now: Date) -> StoreAccessGrant? {
        grants.filter { $0.isActive(at: now) }.sorted { a, b in
            if a.kind == .lifetime || b.kind == .lifetime { return a.kind == .lifetime && b.kind != .lifetime }
            if a.kind == .trial72Hours || b.kind == .trial72Hours {
                if a.kind != b.kind { return b.kind == .trial72Hours }
            }
            if a.endsAt != b.endsAt { return (a.endsAt ?? .distantPast) > (b.endsAt ?? .distantPast) }
            return a.transactionID > b.transactionID
        }.first
    }
}

/// Once a verified update revokes/upgrades a specific transaction, a late
/// currentEntitlements snapshot must not regrant that same transaction. The
/// StoreKit database remains authoritative across processes and accounts.
struct StoreEntitlementUpdateGuard {
    private(set) var retiredTransactionIDs = Set<UInt64>()

    mutating func observe(_ update: StoreTransactionVerification, configuration: StoreProductConfiguration) {
        guard case .verified(let transaction) = update,
              StoreEntitlementPolicy.isAllowedIdentity(transaction, configuration: configuration),
              transaction.revocationDate != nil || transaction.isUpgraded else { return }
        retiredTransactionIDs.insert(transaction.id)
    }

    func retainCurrent(_ values: [StoreTransactionVerification]) -> [StoreTransactionVerification] {
        values.filter {
            guard case .verified(let transaction) = $0 else { return true }
            return !retiredTransactionIDs.contains(transaction.id)
        }
    }
}
