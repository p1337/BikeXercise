import SwiftUI

/// No StoreKit or payment interaction. The approved free/premium matrix
/// must be added separately; this panel does not remove existing features.
@MainActor
struct BetaAccessPanel: View {
    @State private var state: BetaAccessState = .demo
    private var eligible: Bool { BetaChannelEvidencePolicy.verifiedCurrentBuild }

    var body: some View {
        List {
            Section("Zugang") {
                if eligible {
                    Label("Dieses Gerät ist für die kostenlose Aktivierung freigeschaltet!",
                          systemImage: "checkmark.seal.fill")
                        .font(.headline)
                        .foregroundStyle(Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("0,00 €").font(.title2.bold())
                    Text("Keine Zahlung. Keine Abbuchung. Keine automatische Verlängerung.")
                    if state == .betaPremium {
                        Label("Beta-Premium aktiv · kostenlos", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.green)
                        Button("Zurück in Demo") {
                            let access = BetaAccess(verifiedAdHocChannel: eligible)
                            access.returnToDemo()
                            state = access.state
                        }
                    } else {
                        Text("Demo aktiv")
                        Button("Premium kostenlos aktivieren") {
                            let access = BetaAccess(verifiedAdHocChannel: eligible)
                            _ = access.activateFreeBeta()
                            state = access.state
                        }
                    }
                } else {
                    Label("Demo aktiv", systemImage: "bicycle")
                    Text("Dieser Build hat keine bestätigte kostenlose Beta-Freigabe.")
                }
            }
            Section("Hinweis") {
                Text("Die Aktivierung ist eine kostenlose Simulation. Der vorhandene Funktionsumfang bleibt bis zur freigegebenen Funktionsmatrix unverändert. Deine Fahrten, Profile und Videos bleiben erhalten.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Premium")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            state = BetaAccess(verifiedAdHocChannel: eligible).state
        }
    }
}
