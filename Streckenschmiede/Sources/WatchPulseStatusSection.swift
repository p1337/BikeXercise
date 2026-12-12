import SwiftUI

struct WatchPulseStatusSection: View {
    @ObservedObject var monitor: WatchHeartRateMonitor
    var body: some View {
        Section("Apple Watch · direkte Pulsübertragung") {
            Toggle("Watch-Puls empfangen", isOn: Binding(
                get: { monitor.isEnabled }, set: { monitor.setEnabled($0) }
            )).disabled(!monitor.isAvailable)
            Text(monitor.status).font(.subheadline)
            if monitor.isEnabled {
                Text("Öffne die separat installierte BikeXercise-Puls-App auf deiner gekoppelten Watch und tippe dort auf „Puls übertragen“. Eine iPhone-Fahrt startet dadurch nicht automatisch.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Verbindung erneut prüfen") { monitor.reconnect() }
                    .disabled(monitor.stopRequested)
                if monitor.canRequestStop {
                    Button("Watch-Übertragung beenden und verwerfen", role: .destructive) {
                        monitor.requestStopAndDiscard()
                    }
                }
            }
            Text("Nur bis zu fünf Sekunden alte Originalmessungen zählen als live. Nach Verbindungsverlust oder verzögerter Zustellung wird kein alter Puls weiterverwendet. Der Watch-Pulsmodus speichert kein zusätzliches Workout; eigene Watch-Messungen können in Health bleiben.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
