import SwiftUI

struct HealthExportSettingsView: View {
    @ObservedObject private var export = HealthExportController.shared
    var body: some View {
        List {
            Section("Automatisch in Apple Health sichern") {
                Toggle("Abgeschlossene Radfahrten sichern", isOn: Binding(
                    get: { export.enabled },
                    set: { value in
                        if value { Task { await export.enableAndAuthorize() } }
                        else { export.disable() }
                    }))
                    .disabled((!export.supported && !export.enabled) || export.authorizationInProgress)
                if export.busy || export.authorizationInProgress { ProgressView() }
                Text(export.authorizationStatus).font(.footnote)
                Text(export.status).font(.footnote).foregroundStyle(.secondary)
                if export.supported {
                    Button("Health-Schreibfreigaben prüfen") { Task { await export.reviewWriteAuthorization() } }
                        .disabled(export.authorizationInProgress)
                    Button("Gespeicherte Fahrten jetzt prüfen") { export.retryNow() }
                        .disabled(!export.enabled || export.busy)
                }
            }
            Section("Welche Fahrten werden gesichert?") {
                Text("Vor einer echten Outdoor-Radfahrt im Aufzeichnungsmenü „Radfahrt starten“ wählen. Eine bisherige automatische Tagesaufzeichnung wird dabei separat gespeichert. Nach „Stoppen und speichern“ wird die neue Radfahrt geprüft.")
                Text("Übertragen werden nur vollständig gespeicherte Radfahrten mit durchgehend belegter Geschwindigkeit einschließlich Messunsicherheit unter 70 km/h. Unklare GPS-Lücken, erkannte Simulation, eine unterbrochene Wiederherstellung und bekannte Autofahrt schließen den automatischen Export aus.")
                Text("Automatische Tagesaufzeichnungen, ältere Fahrten, importierte Strecken, Indoor-Demos und Testaufzeichnungen werden nicht nachträglich als Outdoor-Radfahrt eingestuft.")
            }
            Section("Tatsächliche Messungen") {
                Text("Gesichert werden Training mit echten Pausen, Radfahrstrecke, unveränderte GPS-Route sowie freigegebene, tatsächlich gemessene Geschwindigkeit, Bluetooth-Puls, Trittfrequenz und Leistung. Aus Apple Health gelesener Puls wird nicht erneut geschrieben. Fehlende Messwerte und Kalorien werden nicht geschätzt.")
                Text("Du entscheidest in der iOS-Freigabe über jeden Datentyp. Ohne GPS-Schreibfreigabe kann das Training bereits gespeichert sein; die Route wartet auf Freigabe.")
            }
            Section("Wiederaufnahme und Datenschutz") {
                Text("Die App prüft nach dem Speichern und beim Öffnen. Wird sie im Hintergrund angehalten oder ist das iPhone gesperrt, erfolgt die nächste Prüfung im Vordergrund. Für eine ungeklärte Übertragung wird zuerst die tatsächliche Health-Quittung gesucht, bevor ein weiterer Schritt erfolgt.")
                Text("Ausschalten verhindert neue Übertragungen. Bereits in Apple Health gespeicherte Daten bleiben erhalten; du kannst sie dort verwalten. Lokales Löschen einer Fahrt löscht ihre private Originalkopie nach bestätigter Archivlöschung, nicht automatisch das Health-Training.")
            }
            .font(.footnote)
        }
        .navigationTitle("Apple Health sichern")
        .navigationBarTitleDisplayMode(.inline)
    }
}
