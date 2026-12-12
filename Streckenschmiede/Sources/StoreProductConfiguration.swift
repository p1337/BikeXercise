import Foundation

enum StoreAccessProductKind: String, Equatable {
    case lifetime, autoRenewable, trial72Hours
}

enum StoreAccessProductType: String, Equatable {
    case nonConsumable, autoRenewable, nonRenewing, consumable, unknown
}

enum StoreAccessEnvironment: String, Hashable {
    case production, sandbox, xcode, unknown
}

struct StoreAccessProductDefinition: Equatable {
    let id: String
    let kind: StoreAccessProductKind
    var subscriptionGroupID: String? = nil

    func accepts(_ type: StoreAccessProductType) -> Bool {
        switch kind {
        case .lifetime, .trial72Hours: return type == .nonConsumable
        case .autoRenewable: return type == .autoRenewable
        }
    }
}

/// A reviewed app-bundle allowlist, never UserDefaults or an entitlement flag.
/// Production IDs must first exist in App Store Connect. An empty catalogue
/// performs no product request, purchase, restore prompt or paid activation.
struct StoreProductConfiguration: Equatable {
    let enabled: Bool
    let bundleID: String
    let products: [StoreAccessProductDefinition]
    let environments: Set<StoreAccessEnvironment>

    static let current = Self(enabled: false, bundleID: "de.p1337.LoRaLab",
                              products: [], environments: [.production])

    var isConfigured: Bool {
        enabled && !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !products.isEmpty && Set(products.map(\.id)).count == products.count &&
            products.allSatisfy {
                !$0.id.isEmpty && $0.id == $0.id.trimmingCharacters(in: .whitespacesAndNewlines) &&
                    !$0.id.contains("\0") &&
                    ($0.subscriptionGroupID.map { !$0.isEmpty && !$0.contains("\0") } ?? true) &&
                    ($0.kind == .autoRenewable || $0.subscriptionGroupID == nil)
            } && !environments.isEmpty && !environments.contains(.unknown)
    }

    func definition(for id: String) -> StoreAccessProductDefinition? {
        guard isConfigured else { return nil }
        return products.first { $0.id == id }
    }

    /// Price is checked only against an actual StoreKit Product. The paid
    /// price remains the store's localized displayPrice; it is not configured.
    func acceptsProduct(id: String, type: StoreAccessProductType, price: Decimal,
                        subscriptionGroupID: String?) -> Bool {
        guard let definition = definition(for: id), definition.accepts(type), price >= 0 else { return false }
        if definition.kind == .trial72Hours && price != 0 { return false }
        if definition.kind == .autoRenewable {
            guard let subscriptionGroupID, !subscriptionGroupID.isEmpty else { return false }
            if let expected = definition.subscriptionGroupID, expected != subscriptionGroupID { return false }
        }
        return true
    }
}
