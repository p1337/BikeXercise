import SwiftUI
import StoreKit

/// Local Ad Hoc testing and verified Store rights share the central gate.
/// The real Store section remains absent while its reviewed catalogue is empty.
@MainActor
struct BetaAccessPanel: View {
    @ObservedObject private var access = ProAccessStore.shared
    @ObservedObject private var store = StoreKitProAccessStore.shared
    @State private var showsManageSubscriptions = false

    var body: some View {
        List {
            Section("Zugang") {
                Label(access.accountStatus, systemImage: access.hasPro ? "checkmark.seal.fill" : "bicycle")
                    .font(.headline)
                    .foregroundStyle(access.hasPro ? Color.green : Color.primary)
                switch access.state {
                case .trial(let endsAt):
                    Text(access.trialRemainingText)
                        .font(.subheadline.weight(.semibold))
                    Text("Pro bis \(endsAt.formatted(date: .abbreviated, time: .shortened)). Danach bleibt Free aktiv.")
                    Text("Deine einmaligen 72 Stunden Pro in der bestätigten Beta haben beim ersten App-Start begonnen. Keine Zahlung und keine automatische Verlängerung.")
                    Button("Demo verwenden") { access.returnToDemo() }
                case .free:
                    Text("Indoor bleibt im Demomodus – auch mit verbundenem Trainer. Eigene Daten, Export und Outdoor-Aufzeichnung bleiben erreichbar.")
                    if access.canResumeTrial {
                        Text(access.trialRemainingText)
                        Button("Restlichen Pro-Test nutzen") { _ = access.resumeTrial() }
                    } else if access.trialHasEnded {
                        Text("Deine einmalige Pro-Testphase ist beendet.")
                            .foregroundStyle(.secondary)
                    }
                    if access.canResumeStoreAccess {
                        Button("Vorhandenen Store-Pro-Zugang nutzen") { _ = access.resumeStoreAccess() }
                    } else if store.trialPreviouslyClaimed {
                        Text("Die einmalige Store-Testphase wurde bereits beansprucht. Wiederherstellen beginnt keine neue Testphase.")
                            .foregroundStyle(.secondary)
                    }
                case .betaPro:
                    Text("Kostenloser Pro-Zugang für die bestätigte Beta. Diese Freigabe endet nicht nach 72 Stunden.")
                    Button("Zurück in Demo") { access.returnToDemo() }
                case .store(let grant):
                    storeAccessDescription(grant)
                    if let end = grant.endsAt {
                        Text("Aktuelle Berechtigung bis \(end.formatted(date: .abbreviated, time: .shortened)).")
                    }
                    if grant.isInGracePeriod {
                        Text("Apple bestätigt derzeit eine Zahlungsnachfrist. Pro bleibt bis zu deren bestätigtem Ende verfügbar.")
                    }
                    if grant.environment != .production {
                        Text("Dieser Zugang stammt aus einer StoreKit-Testumgebung.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Demo verwenden") { access.returnToDemo() }
                }
                if let notice = access.storageNotice, showsLocalTrialNotice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                    Button("Status erneut prüfen") { access.refresh() }
                }
            }
            if store.isConfigured && !access.eligibleForFreeBeta {
                StorePurchaseSection(access: access, store: store)
            }
            if access.eligibleForFreeBeta {
                Section("Kostenlose Pro-Beta") {
                    Label("Dieses Gerät wurde als Entwicklergerät für die kostenlose Pro-Beta ausgewählt.",
                          systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("0,00 €").font(.title2.bold())
                    Text("Keine Zahlung. Keine Abbuchung. Keine automatische Verlängerung.")
                    if access.state != .betaPro {
                        Button("Pro kostenlos aktivieren") { _ = access.activateFreeBeta() }
                    }
                }
            }
            Section("Free und Pro") {
                Label("Free: Indoor-Demo, Outdoor und eigene Daten", systemImage: "bicycle")
                ForEach(ProFeature.allCases, id: \.rawValue) { feature in
                    HStack {
                        Text(feature.title)
                            .foregroundStyle(access.hasPro ? Color.primary : Color.green.opacity(0.6))
                        Spacer()
                        ProFeatureBadge(feature: feature)
                    }
                }
                Text("Ein Trainerwechsel oder eine neue Bluetooth-Verbindung schaltet Pro nicht frei. Dein gespeicherter Testbeginn bleibt auch beim Wechsel in die Demo erhalten.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Käufe wiederherstellen") {
                if store.isConfigured {
                    Button("Käufe wiederherstellen") {
                        Task {
                            if await store.restorePurchases() { _ = access.resumeStoreAccess() }
                        }
                    }.disabled(store.isRestoring || store.isPurchasing)
                    if store.configuration.products.contains(where: { $0.kind == .autoRenewable }) {
                        Button("Abonnements im App Store verwalten") { showsManageSubscriptions = true }
                    }
                    if store.isRestoring { ProgressView() }
                    Text(store.status).font(.footnote).foregroundStyle(.secondary)
                    if let notice = store.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                } else {
                    Label("Derzeit nicht verfügbar – keine echten Käufe aktiviert", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            Section("Hinweis") {
                Text("Deine Fahrten, Profile und Videos bleiben auch ohne Pro erhalten.")
                    .foregroundStyle(.secondary)
                if access.eligibleForFreeBeta {
                    Text("Die kostenlose Beta-Testphase wird lokal auf diesem Gerät verwaltet. Die kostenlose Beta bleibt von einem öffentlichen Store-Kauf getrennt.")
                        .foregroundStyle(.secondary)
                } else if store.isConfigured {
                    Text("Store-Zugang wird aus verifizierten App-Store-Berechtigungen geprüft. Ein Restore startet keine neue Testphase. Im Offlinebetrieb können Erstattung und Änderungen erst berücksichtigt werden, wenn StoreKit sie liefert.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Der öffentliche Pro-Kauf und der kostenlose Store-Test sind noch nicht eingerichtet. Free bleibt verfügbar.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Pro Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .manageSubscriptionsSheet(isPresented: $showsManageSubscriptions)
        .onAppear { access.useStoreProvider(store) }
        .task {
            guard store.isConfigured else { return }
            store.start()
            _ = await store.refreshEntitlements()
            await store.loadOffers()
        }
    }

    private var showsLocalTrialNotice: Bool {
        switch access.state {
        case .betaPro, .store: return false
        case .free, .trial: return true
        }
    }

    @ViewBuilder private func storeAccessDescription(_ grant: StoreAccessGrant) -> some View {
        switch grant.kind {
        case .lifetime:
            Text("Dauerhafter Pro-Zugang aus einem verifizierten App-Store-Kauf.")
        case .autoRenewable:
            Text("Pro aus einem verifizierten Abonnement. Nach einer Kündigung bleibt der bestätigte bezahlte Zeitraum verfügbar.")
        case .trial72Hours:
            Text("Einmaliger kostenloser Store-Test für 72 Stunden ab der ersten bestätigten Einlösung. Keine automatische Verlängerung; danach bleibt Free aktiv.")
        }
    }
}

@MainActor private struct StorePurchaseSection: View {
    @ObservedObject var access: ProAccessStore
    @ObservedObject var store: StoreKitProAccessStore
    var body: some View {
        Section("App-Store-Angebote") {
            if store.isLoadingOffers { ProgressView() }
            if store.offers.isEmpty {
                Text(store.status).font(.footnote).foregroundStyle(.secondary)
                Button("Angebote laden") { Task { await store.loadOffers() } }
                    .disabled(store.isLoadingOffers)
            }
            ForEach(store.offers) { offer in
                VStack(alignment: .leading, spacing: 8) {
                    Text(offer.name).font(.headline)
                    Text(offer.detail).font(.footnote).foregroundStyle(.secondary)
                    if offer.kind == .trial72Hours {
                        Text("72 Stunden Pro: echte Indoor-Fahrt mit Trainer, Karte, Strecken, Video und Workouts. Danach Free mit freier Indoor-Demo; Outdoor und eigene Dateien bleiben verfügbar. Keine automatische Zahlung oder Verlängerung.")
                            .font(.footnote)
                    } else if let period = offer.subscriptionPeriod {
                        Text("\(offer.displayPrice) je \(period). Verlängert sich automatisch, bis du im App Store kündigst.")
                            .font(.footnote)
                    } else {
                        Text("Einmaliger Kauf · \(offer.displayPrice)").font(.footnote)
                    }
                    Button(buttonTitle(offer)) {
                        Task {
                            if await store.purchase(offer) { _ = access.resumeStoreAccess() }
                        }
                    }
                    .disabled(!store.canPurchase || store.grant?.productID == offer.id ||
                        (offer.kind == .trial72Hours && (!store.hasVerifiedTrialHistory || store.trialPreviouslyClaimed)))
                }
                .padding(.vertical, 4)
            }
            if store.isPurchasing { ProgressView() }
        }
    }
    private func buttonTitle(_ offer: StoreProductOffer) -> String {
        if store.grant?.productID == offer.id { return "Bereits verfügbar" }
        if offer.kind == .trial72Hours {
            return store.trialPreviouslyClaimed ? "Test bereits beansprucht" : "3 Tage Pro testen · \(offer.displayPrice)"
        }
        return "Im App Store wählen · \(offer.displayPrice)"
    }
}
