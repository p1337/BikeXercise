import Foundation

@MainActor private final class MemoryStoreClock: StoreAccessClockPersisting {
    var record: StoreAccessClockRecord?
    var failRead = false
    var failWrite = false
    var writes = 0
    func load() throws -> StoreAccessClockRecord? {
        if failRead { throw NSError(domain: "synthetic.clock", code: 1) }
        return record
    }
    func save(_ value: StoreAccessClockRecord) throws {
        if failWrite { throw NSError(domain: "synthetic.clock", code: 2) }
        record = value; writes += 1
    }
}

/// Synthetic policy facts only. These IDs are not in the app configuration and
/// no StoreKit product, purchase, payment, account or receipt is created here.
@main enum StoreEntitlementPolicySelfTest {
    @MainActor static func main() throws {
        var assertions = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); assertions += 1 }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let definitions: [StoreAccessProductDefinition] = [
            .init(id: "synthetic.lifetime", kind: .lifetime),
            .init(id: "synthetic.subscription", kind: .autoRenewable, subscriptionGroupID: "synthetic.group"),
            .init(id: "synthetic.trial", kind: .trial72Hours)
        ]
        let config = StoreProductConfiguration(enabled: true, bundleID: "synthetic.app", products: definitions, environments: [.production])
        func tx(id: UInt64 = 10, originalID: UInt64 = 10, product: String = "synthetic.lifetime",
                type: StoreAccessProductType = .nonConsumable, environment: StoreAccessEnvironment = .production,
                purchase: Date? = nil, original: Date? = nil, signed: Date? = nil, end: Date? = nil,
                revoked: Date? = nil, upgraded: Bool = false, bundle: String = "synthetic.app",
                group: String? = nil) -> StoreTransactionFacts {
            StoreTransactionFacts(id: id, originalID: originalID, productID: product, bundleID: bundle,
                productType: type, environment: environment, purchaseDate: purchase ?? now.addingTimeInterval(-3_600),
                originalPurchaseDate: original ?? now.addingTimeInterval(-3_600), signedDate: signed ?? now,
                expirationDate: end, revocationDate: revoked, isUpgraded: upgraded, subscriptionGroupID: group)
        }
        func grants(_ current: [StoreTransactionVerification], history: [StoreTransactionVerification]? = nil,
                    statuses: [StoreSubscriptionStatusFacts] = [], at date: Date? = nil,
                    complete: Bool = true, configuration: StoreProductConfiguration? = nil) -> [StoreAccessGrant] {
            StoreEntitlementPolicy.grants(configuration: configuration ?? config, current: current,
                currentIsComplete: complete, trialHistory: history, subscriptionStatuses: statuses, now: date ?? now)
        }
        check(!StoreProductConfiguration.current.isConfigured && StoreProductConfiguration.current.products.isEmpty,
              "shipping catalogue is empty and disabled")
        check(grants([.verified(tx())], configuration: .current).isEmpty,
              "no configured product means no store entitlement")
        check(!StoreProductConfiguration(enabled: true, bundleID: "synthetic.app",
            products: [definitions[0], definitions[0]], environments: [.production]).isConfigured,
              "ambiguous duplicate allowlist fails closed")
        check(config.acceptsProduct(id: "synthetic.trial", type: .nonConsumable, price: 0, subscriptionGroupID: nil),
              "free non-consumable metadata can be presented as a trial")
        check(!config.acceptsProduct(id: "synthetic.trial", type: .nonConsumable, price: Decimal(string: "0.01")!, subscriptionGroupID: nil),
              "a priced product cannot be presented or purchased as the free trial")
        check(!config.acceptsProduct(id: "synthetic.subscription", type: .autoRenewable, price: 5, subscriptionGroupID: "other"),
              "wrong subscription group is not sold")
        let lifetime = grants([.verified(tx())])
        check(lifetime.count == 1 && lifetime[0].kind == .lifetime && lifetime[0].endsAt == nil,
              "verified configured non-consumable grants lifetime access")
        check(grants([.unverified]).isEmpty && grants([.verified(tx(product: "unknown"))]).isEmpty,
              "unverified or unknown product cannot grant Pro")
        check(grants([.verified(tx(bundle: "other.app"))]).isEmpty,
              "receipt for another bundle is rejected")
        check(grants([.verified(tx(environment: .sandbox))]).isEmpty && grants([.verified(tx(environment: .xcode))]).isEmpty,
              "test environments do not silently become production rights")
        check(grants([.verified(tx(revoked: now))]).isEmpty && grants([.verified(tx(upgraded: true))]).isEmpty,
              "refund and upgraded-away transaction grant nothing")
        check(grants([.verified(tx(type: .consumable))]).isEmpty && grants([.verified(tx(type: .nonRenewing))]).isEmpty,
              "unsupported product types never inherit permanent access")
        check(grants([.verified(tx())], complete: false).isEmpty,
              "partial/cancelled current enumeration is not a new rights snapshot")
        let activeSubscription = tx(id: 20, originalID: 11, product: "synthetic.subscription", type: .autoRenewable,
            end: now.addingTimeInterval(3_600), group: "synthetic.group")
        let active = grants([.verified(activeSubscription)])
        check(active.count == 1 && active[0].endsAt == now.addingTimeInterval(3_600),
              "current verified subscription uses actual expiration; renewal cancellation does not erase paid remaining time")
        check(!active[0].isActive(at: now.addingTimeInterval(3_600)), "exact expiration is exclusive")
        let expired = tx(id: 20, originalID: 11, product: "synthetic.subscription", type: .autoRenewable,
            purchase: now.addingTimeInterval(-7_200), original: now.addingTimeInterval(-7_200),
            signed: now.addingTimeInterval(-20), end: now.addingTimeInterval(-3_600), group: "synthetic.group")
        check(grants([.verified(expired)]).isEmpty, "expired subscription is not extended by a cached current row")
        let refreshedSignature = tx(id: 20, originalID: 11, product: "synthetic.subscription", type: .autoRenewable,
            purchase: expired.purchaseDate, original: expired.originalPurchaseDate, signed: now.addingTimeInterval(-10),
            end: expired.expirationDate, group: "synthetic.group")
        let renewal = StoreRenewalFacts(originalTransactionID: 11, currentProductID: "synthetic.subscription",
            signedDate: now, gracePeriodExpirationDate: now.addingTimeInterval(600))
        let graceStatus = StoreSubscriptionStatusFacts(state: .inGracePeriod, transaction: .verified(refreshedSignature),
                                                       renewal: .verified(renewal))
        let grace = grants([.verified(expired)], statuses: [graceStatus])
        check(grace.count == 1 && grace[0].isInGracePeriod && grace[0].endsAt == renewal.gracePeriodExpirationDate,
              "actual verified matching renewal allows only Apple's real billing grace period")
        check(grants([.verified(expired)], statuses: [.init(state: .inGracePeriod,
            transaction: .verified(expired), renewal: .unverified)]).isEmpty,
              "unverified renewal cannot extend expired access")
        let wrongRenewal = StoreRenewalFacts(originalTransactionID: 999, currentProductID: "synthetic.subscription",
            signedDate: now, gracePeriodExpirationDate: now.addingTimeInterval(600))
        check(grants([.verified(expired)], statuses: [.init(state: .inGracePeriod,
            transaction: .verified(expired), renewal: .verified(wrongRenewal))]).isEmpty,
              "another original transaction cannot lend grace")
        check(grants([.verified(expired)], statuses: [.init(state: .inBillingRetryPeriod,
            transaction: .verified(expired), renewal: .verified(renewal))]).isEmpty,
              "billing retry alone is not a grace entitlement")
        check(grants([.verified(expired)], statuses: [graceStatus], at: renewal.gracePeriodExpirationDate).isEmpty,
              "grace stops exactly at its verified deadline")
        let first = tx(id: 30, originalID: 30, product: "synthetic.trial",
            purchase: now.addingTimeInterval(-86_400), original: now.addingTimeInterval(-86_400))
        let restored = tx(id: 31, originalID: 30, product: "synthetic.trial",
            purchase: now, original: first.originalPurchaseDate)
        let trial = grants([.verified(restored)], history: [.verified(first), .verified(restored)])
        check(trial.count == 1 && trial[0].endsAt == first.originalPurchaseDate.addingTimeInterval(72 * 3_600),
              "restore uses first verified purchase date, never install or restore time")
        check(grants([.verified(restored)]).isEmpty, "incomplete trial history cannot mint a fresh claim")
        check(grants([.verified(restored)], history: [.verified(restored), .unverified]).isEmpty,
              "unverifiable earlier history cannot be omitted to create a fresh free trial")
        check(grants([.verified(tx())], history: [.unverified]).count == 1,
              "uncertain trial history does not remove a separate verified permanent purchase")
        let previousRefundedClaim = tx(id: 25, originalID: 25, product: "synthetic.trial",
            purchase: now.addingTimeInterval(-4 * 86_400), original: now.addingTimeInterval(-4 * 86_400), revoked: now.addingTimeInterval(-3 * 86_400))
        check(grants([.verified(restored)], history: [.verified(previousRefundedClaim), .verified(restored)]).isEmpty,
              "refunded/reacquired free trial cannot restart the account's earlier claim")
        check(StoreEntitlementPolicy.preferred(lifetime + active + trial, at: now)?.kind == .lifetime,
              "permanent owned rights are not demoted by a shorter trial")

        var updateGuard = StoreEntitlementUpdateGuard()
        updateGuard.observe(.verified(tx(revoked: now)), configuration: config)
        check(updateGuard.retainCurrent([.verified(tx())]).isEmpty,
              "late current snapshot cannot regrant a transaction already revoked by verified update")
        check(updateGuard.retainCurrent([.verified(tx(id: 40, originalID: 40))]).count == 1,
              "a distinct genuine new transaction is evaluated independently")
        updateGuard.observe(.unverified, configuration: config)
        check(updateGuard.retiredTransactionIDs == [10], "unverified payload cannot alter the revocation guard")

        var clock = StoreAccessClockRecord.begin(.init(wallDate: now, uptime: 100))!
        check(clock.advance(.init(wallDate: now.addingTimeInterval(-500), uptime: 160)) &&
              clock.highWaterDate == now.addingTimeInterval(60), "wall rollback cannot extend a running deadline")
        check(clock.advance(.init(wallDate: now.addingTimeInterval(-500), uptime: 2)) &&
              clock.highWaterDate == now.addingTimeInterval(60) && clock.requiresNewerVerifiedTime,
              "reboot plus wall rollback quarantines timed access instead of freezing its deadline")
        check(clock.advance(.init(wallDate: now.addingTimeInterval(-500), uptime: 3), verifiedSigningDate: now) &&
              clock.requiresNewerVerifiedTime, "cached signing time cannot release clock quarantine")
        check(clock.advance(.init(wallDate: now.addingTimeInterval(100), uptime: 4)) &&
              clock.requiresNewerVerifiedTime, "changing the untrusted wall clock back cannot release quarantine")
        clock = try JSONDecoder().decode(StoreAccessClockRecord.self, from: JSONEncoder().encode(clock))
        check(clock.requiresNewerVerifiedTime, "clock quarantine survives durable serialization")
        check(clock.advance(.init(wallDate: now, uptime: 5), verifiedSigningDate: now.addingTimeInterval(500)) &&
              clock.highWaterDate == now.addingTimeInterval(500) && !clock.requiresNewerVerifiedTime,
              "subsequently observed signature beyond the anomaly and monotonic floor restores timed evaluation")
        check(!clock.advance(.init(wallDate: now, uptime: .nan)), "invalid clock cannot open timed rights")
        var ordinaryReboot = StoreAccessClockRecord.begin(.init(wallDate: now, uptime: 1_000))!
        check(ordinaryReboot.advance(.init(wallDate: now.addingTimeInterval(120), uptime: 10)) &&
              !ordinaryReboot.requiresNewerVerifiedTime, "ordinary reboot with advancing wall time does not quarantine access")
        let persistence = MemoryStoreClock()
        var sample = StoreAccessClockRecord.Sample(wallDate: now, uptime: 100)
        let keeper = StoreAccessTimeKeeper(persistence: persistence, sample: { sample })
        persistence.failWrite = true
        check(keeper.now() == nil && persistence.writes == 0, "first secure-clock failure cannot grant timed rights")
        sample = .init(wallDate: now.addingTimeInterval(-5_000), uptime: 160)
        persistence.failWrite = false
        check(keeper.now() == now.addingTimeInterval(60), "retry preserves the original monotonic clock instead of restarting it")
        persistence.failWrite = true
        sample = .init(wallDate: now.addingTimeInterval(-5_000), uptime: 220)
        check(keeper.now() == nil, "failed secure checkpoint closes timed access")
        persistence.failWrite = false
        check(keeper.now() == now.addingTimeInterval(120), "checkpoint recovery retains elapsed time")
        persistence.failRead = true
        let reopened = StoreAccessTimeKeeper(persistence: persistence, sample: { sample })
        let writesBefore = persistence.writes
        check(reopened.now() == nil && persistence.writes == writesBefore,
              "unreadable existing secure clock is not mistaken for first use")
        persistence.failRead = false
        sample = .init(wallDate: now.addingTimeInterval(-5_000), uptime: 1)
        let afterReboot = StoreAccessTimeKeeper(persistence: persistence, sample: { sample })
        let alreadyCachedSignature = now.addingTimeInterval(500)
        check(afterReboot.now(verifiedSigningDate: alreadyCachedSignature) == nil &&
              persistence.record?.requiresNewerVerifiedTime == true,
              "even a newer cached signature present at anomaly detection cannot authorize that reset")
        let afterRelaunch = StoreAccessTimeKeeper(persistence: persistence, sample: { sample })
        check(afterRelaunch.now(verifiedSigningDate: alreadyCachedSignature) == nil,
              "relaunch plus the same cached transaction leaves timed rights closed")
        sample = .init(wallDate: now.addingTimeInterval(-5_000), uptime: 0.1)
        check(afterRelaunch.now(verifiedSigningDate: alreadyCachedSignature) == nil,
              "repeated reboot and rollback cannot repeatedly reopen the remaining subscription or trial")
        sample = .init(wallDate: now.addingTimeInterval(-5_000), uptime: 1.1)
        let laterSignature = now.addingTimeInterval(1_000)
        check(afterRelaunch.now(verifiedSigningDate: laterSignature) == laterSignature &&
              persistence.record?.requiresNewerVerifiedTime == false,
              "a later signature above the continuing floor persists recovery without creating a new trial start")
        print("\(assertions)/\(assertions) Store entitlement and secure-clock policy assertions passed (synthetic facts; no StoreKit calls)")
    }
}
