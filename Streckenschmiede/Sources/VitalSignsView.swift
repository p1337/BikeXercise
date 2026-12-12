import SwiftUI

/// Health measurements are deliberately outside the live sensor grid: a ring
/// may synchronize an old sample while the app is open.
struct VitalSignsView: View {
    @ObservedObject var sensors: SensorHub
    @ObservedObject private var health: HealthVitalsMonitor

    init(sensors: SensorHub) {
        self.sensors = sensors
        self.health = sensors.healthVitals
    }

    var body: some View {
        List {
            Section("Puls während der Fahrt") {
                Picker("Messquelle", selection: Binding(
                    get: { sensors.heartRateSourceMode },
                    set: { sensors.setHeartRateSourceMode($0) }
                )) {
                    Text("Automatisch").tag(HeartRateSourceMode.automatic)
                    Text("Nur Bluetooth").tag(HeartRateSourceMode.bluetooth)
                    Text("Nur Apple Health").tag(HeartRateSourceMode.health)
                    Text("Nur Apple Watch live").tag(HeartRateSourceMode.watch)
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("Aktueller Puls", value:
                            sensors.recordingSnapshot(at: context.date).heartRateBpm.map { "\($0) bpm" } ?? "–")
                        if let reading = sensors.currentHeartRateReading {
                            Text("\(reading.transport.title) · \(reading.sourceName)")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(reading.endDate, format: .dateTime.hour().minute().second())
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        } else {
                            Text("Keine aktuelle Pulsmessung")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Automatisch bevorzugt frischen Bluetooth-Puls, danach die laufende Watch-Übertragung und zuletzt eine frische Health-Messung. Nach fünf Sekunden ohne neue Messung wird kein aktueller Puls angezeigt oder aufgezeichnet.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Den bevorzugten Bluetooth-Sensor wählst du unter Messquellen → Puls.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            WatchPulseStatusSection(monitor: sensors.watchPulse)

            Section("Apple Health") {
                Text(health.status).font(.subheadline)
                Button {
                    Task { await health.requestAccess() }
                } label: {
                    Label(health.isEnabled ? "Health-Freigaben prüfen" : "Puls und SpO₂ aus Health verbinden", systemImage: "heart.text.square")
                }
                .disabled(!health.isAvailable || health.isRefreshing)
                if health.isEnabled {
                    Button {
                        health.refresh()
                    } label: {
                        Label("Jetzt aktualisieren", systemImage: "arrow.clockwise")
                    }
                    .disabled(health.isRefreshing)
                    Button("Health-Messungen in BikeXercise ausschalten") {
                        health.disable()
                    }
                }
                if health.isRefreshing { ProgressView("Messungen werden gelesen") }
                Text("Nach einmaliger Freigabe aktualisieren sich verfügbare Messungen beim Öffnen und während der App-Nutzung automatisch. Apple Watch und Ring können Daten verzögert synchronisieren.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Letzte Health-Messungen · 24 Stunden") {
                HealthVitalMeasurementRow(title: "Herzfrequenz", reading: health.latestHeartRate, unit: "bpm")
                HealthVitalMeasurementRow(title: "Blutsauerstoff · SpO₂", reading: health.latestOxygenSaturation, unit: "%")
                Text("Diese Werte zeigen die letzte verfügbare Messung mit ihrer ursprünglichen Zeit. Ein älterer Wert ist keine aktuelle Trainingsmessung.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                DisclosureGroup("TCM-Ring oder Apple Watch einrichten") {
                    Text("TCM-Ring: In Oplayer Smart Life mit dem Ring synchronisieren. In Apple Health → Profil → Apps → Oplayer Smart Life die angebotenen Schreibkategorien für Herzfrequenz und Blutsauerstoff einschalten.")
                    Text("Danach hier die Health-Lesefreigabe erteilen. BikeXercise kann nur Messungen verwenden, die die Ring-App tatsächlich an Apple Health überträgt.")
                    Text("Apple Watch: Synchronisierte Herzfrequenzmessungen erscheinen mit ihrer Health-Quelle. Für die direkte Übertragung die separate BikeXercise-Puls-App auf der Watch öffnen und dort „Puls übertragen“ starten. Die Health-Lesefreigabe allein startet diese Sitzung nicht.")
                    Text("Bluetooth-Pulsmesser direkt unter Sensoren verbinden. Für den TCM-Ring ist ein direkter Pulsdienst noch nicht bestätigt; seine Verbindung mit Oplayer allein reicht dafür nicht.")
                }
                .font(.subheadline)
            }
        }
        .navigationTitle("Puls und Blutsauerstoff")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct VitalSignsSummary: View {
    @ObservedObject var sensors: SensorHub
    @ObservedObject private var health: HealthVitalsMonitor

    init(sensors: SensorHub) {
        self.sensors = sensors
        self.health = sensors.healthVitals
    }

    var body: some View {
        NavigationLink {
            VitalSignsView(sensors: sensors)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label("Ring, Apple Watch und Health", systemImage: "heart.text.square")
                if let reading = health.latestOxygenSaturation {
                    Text("Letzter SpO₂-Wert · \(reading.value.formatted(.number.precision(.fractionLength(0...1)))) %")
                        .font(.subheadline.monospacedDigit())
                    Text("\(reading.sourceName) · \(reading.endDate.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(health.isEnabled ? "Noch keine SpO₂-Messung verfügbar" : "Puls und SpO₂ verbinden")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
        }
    }
}

private struct HealthVitalMeasurementRow: View {
    let title: String
    let reading: VitalReading?
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(title, value: reading.map {
                "\($0.value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
            } ?? "–")
            if let reading {
                Text(reading.sourceName).font(.caption).foregroundStyle(.secondary)
                if let deviceName = reading.deviceName, !deviceName.isEmpty, deviceName != reading.sourceName {
                    Text(deviceName).font(.caption).foregroundStyle(.secondary)
                }
                Text(reading.endDate, format: .dateTime.day().month().year().hour().minute().second())
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                (Text("Messung vor ") + Text(reading.endDate, style: .relative))
                    .font(.caption).foregroundStyle(.secondary)
                if reading.isUserEntered {
                    Text("Manuell in Health eingetragen").font(.caption).foregroundStyle(.secondary)
                }
                if reading.isAggregate {
                    Text("Zusammengefasste Messung").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Keine lesbare Messung verfügbar. Datenquelle und Health-Freigabe prüfen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}
