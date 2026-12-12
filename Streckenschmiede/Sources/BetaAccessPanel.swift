import SwiftUI

/// The shared local trial and verified-channel beta status. No purchase action.
@MainActor
struct BetaAccessPanel: View {
    @ObservedObject private var access = ProAccessStore.shared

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
                    Text("Deine einmaligen 72 Stunden Pro haben beim ersten App-Start begonnen. Keine Zahlung und keine automatische Verlängerung.")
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
                case .betaPro:
                    Text("Kostenloser Pro-Zugang für die bestätigte Beta. Diese Freigabe endet nicht nach 72 Stunden.")
                    Button("Zurück in Demo") { access.returnToDemo() }
                }
                if let notice = access.storageNotice, access.state != .betaPro {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                    Button("Status erneut prüfen") { access.refresh() }
                }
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
                Label("Derzeit nicht verfügbar – keine echten Käufe aktiviert", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
            Section("Hinweis") {
                Text("Deine Fahrten, Profile und Videos bleiben erhalten. Die reguläre Testphase wird lokal auf diesem Gerät verwaltet; es gibt derzeit kein geräteübergreifendes Pro-Konto und keine Kaufaktion.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Pro Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear { access.refresh() }
    }
}
