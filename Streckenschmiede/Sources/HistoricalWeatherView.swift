import SwiftUI

struct HistoricalWeatherSelection: Sendable {
    let source: SelectedRideReplaySource
    let localURL: URL?
}

struct HistoricalWeatherView: View {
    let selection: HistoricalWeatherSelection
    @State private var request: RideWeatherRequest?
    @State private var service: HistoricalWeatherService?
    @State private var weather: RideHistoricalWeather?
    @State private var loading = true
    @State private var fetching = false
    @State private var message: String?
    @State private var fetchTask: Task<Void, Never>?
    @State private var generation = UUID()

    var body: some View {
        List {
            if loading { Section { ProgressView("Zeitstempel der Fahrt prüfen …") } }
            if let message { Section { Text(message).font(.callout).foregroundStyle(.orange) } }
            if let request {
                Section("Wetter für diese Fahrt") {
                    Text(request.probes.count == 1 ? "Stündliches Wetter nahe dem aufgezeichneten Fahrtstart." : "Stündliches Wetter an bis zu drei tatsächlich aufgezeichneten Zeitpunkten dieser längeren Fahrt.")
                    Text("Beim Laden erhält Meteostat Kennungen nahegelegener Wetterstationen, die benötigten Jahre und technisch deine IP-Adresse. GPS-Koordinaten, genaue Fahrtzeiten, Fahrt-ID und Sensorwerte bleiben auf deinem Gerät.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Die Auswahl gilt nur für diese Fahrt. Das Öffnen dieser Ansicht lädt vorhandene Wetterwerte ausschließlich lokal.")
                        .font(.caption).foregroundStyle(.secondary)
                    if fetching {
                        HStack {
                            ProgressView("Stationsdaten laden …")
                            Spacer()
                            Button("Abbrechen") { cancelFetch() }
                        }
                    } else {
                        Button { fetch(request) } label: {
                            Label(weather == nil ? "Zustimmen und Wetter laden" : "Zustimmen und erneut prüfen",
                                systemImage: "cloud.sun")
                        }.disabled(service == nil)
                    }
                    Text("Die nächste geeignete Station kann bis zu 50 km entfernt liegen. Stationswerte und Modellergänzungen beschreiben das Wetter nicht punktgenau an jeder Stelle der Strecke; aktuelle Daten können erst später verfügbar sein.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let weather {
                ForEach(weather.results) { result in
                    Section(result.label) { resultRows(result) }
                }
                Section("Gespeicherte Auskunft") {
                    Text("Abgerufen: " + utc(weather.retrievedAt)).font(.caption)
                    Text(RideHistoricalWeather.attribution).font(.caption).foregroundStyle(.secondary)
                    Link("Meteostat und Datenanbieter", destination: URL(string: "https://meteostat.net/docs/providers")!)
                    Link("Lizenz CC BY 4.0", destination: RideHistoricalWeather.licenseURL)
                    if let request {
                        Button("Wetterzuordnung dieser Fahrt entfernen", role: .destructive) {
                            Task { await remove(request) }
                        }.disabled(fetching)
                    }
                }
            }
            Section {
                Link("Meteostat: Daten, Nutzungsbedingungen und Verfügbarkeit", destination: RideHistoricalWeather.termsURL)
            }
        }
        .navigationTitle("Historisches Wetter")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: selection.source.recordID) { await loadLocal() }
        .onDisappear { fetchTask?.cancel(); generation = UUID(); fetching = false }
    }

    @ViewBuilder private func resultRows(_ result: HistoricalWeatherResult) -> some View {
        Text("Fahrtzeit: " + utc(result.rideTime)).font(.caption).foregroundStyle(.secondary)
        if let station = result.station {
            Text(station.name).font(.headline)
            if let distance = result.stationDistanceMeters {
                Text(String(format: "Station %.1f km vom GPS-Punkt entfernt", distance / 1000))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if let hour = result.hour {
            Text("Stundenwert: " + utc(hour.time)).font(.caption).foregroundStyle(.secondary)
            reading("Temperatur", symbol: "thermometer.medium", value: hour.temperatureCelsius, format: "%.1f °C")
            reading("Wind", symbol: "wind", value: hour.windKmh, format: "%.1f km/h")
            reading("Windrichtung", symbol: "location.north", value: hour.windDirection, format: "%.0f°")
            reading("Niederschlag der Stunde", symbol: "drop", value: hour.precipitationMM, format: "%.1f mm")
            if let condition = hour.condition, condition.value.isFinite, (1...27).contains(condition.value),
               condition.value.rounded() == condition.value {
                VStack(alignment: .leading, spacing: 3) {
                    Label(conditionTitle(Int(condition.value)), systemImage: "cloud.sun")
                    source(condition)
                }
            } else { Label("Wetterzustand nicht verfügbar", systemImage: "cloud").foregroundStyle(.secondary) }
        }
        if let issue = result.issue { Text(issue).font(.callout).foregroundStyle(.secondary) }
    }

    @ViewBuilder private func reading(_ title: String, symbol: String, value: HistoricalWeatherReading?, format: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text(value.map { String(format: format, locale: Locale(identifier: "de_DE"), $0.value) } ?? "–")
                    .monospacedDigit()
            }
            if let value { source(value) }
        }
    }

    private func source(_ reading: HistoricalWeatherReading) -> some View {
        Text(reading.quality.title + (reading.source.isEmpty ? "" : " · " + reading.source))
            .font(.caption2).foregroundStyle(reading.quality == .model ? Color.orange : Color.secondary)
    }

    private func utc(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "dd.MM.yyyy HH:mm 'UTC'"
        return formatter.string(from: date)
    }

    private func conditionTitle(_ value: Int) -> String {
        let descriptions = ["Klar", "Heiter", "Bewölkt", "Bedeckt", "Nebel", "Gefrierender Nebel",
            "Leichter Regen", "Regen", "Starker Regen", "Gefrierender Regen", "Starker gefrierender Regen",
            "Schneeregen", "Starker Schneeregen", "Leichter Schneefall", "Schneefall", "Starker Schneefall",
            "Regenschauer", "Starke Regenschauer", "Schneeregenschauer", "Starke Schneeregenschauer",
            "Schneeschauer", "Starke Schneeschauer", "Blitze", "Hagel", "Gewitter", "Starkes Gewitter", "Sturm"]
        return (1...descriptions.count).contains(value) ? descriptions[value - 1] : "Wetterzustand nicht verfügbar"
    }

    @MainActor private func loadLocal() async {
        loading = true
        message = nil
        request = nil
        weather = nil
        defer { if !Task.isCancelled { loading = false } }
        let selected = selection
        do {
            let worker = Task.detached(priority: .utility) {
                let snapshot = try LibraryRouteSourceLoader.snapshot(source: selected.source, localURL: selected.localURL)
                return try RideWeatherRequest.make(snapshot: snapshot)
            }
            let candidate = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            request = candidate
            let provider = try HistoricalWeatherService(cache: HistoricalWeatherCache())
            service = provider
            do {
                let cached = try await provider.cached(candidate)
                if !Task.isCancelled { weather = cached }
            } catch { if !Task.isCancelled { message = "Gespeicherte Wetterwerte sind nicht lesbar. Du kannst sie ausdrücklich erneut laden." } }
        } catch {
            guard !Task.isCancelled else { return }
            message = (error as? HistoricalWeatherError)?.localizedDescription ?? "Die ausgewählte GPS-Fahrt ist nicht lesbar."
        }
    }

    @MainActor private func fetch(_ request: RideWeatherRequest) {
        guard let service, !fetching else { return }
        fetchTask?.cancel()
        let ticket = UUID()
        generation = ticket
        fetching = true
        message = nil
        let forceRefresh = weather != nil
        fetchTask = Task {
            defer { if generation == ticket { fetching = false } }
            do {
                let result = try await service.enrich(request, forceRefresh: forceRefresh)
                guard !Task.isCancelled, generation == ticket else { return }
                weather = result.weather
                message = result.cacheNotice
            } catch {
                guard !Task.isCancelled, generation == ticket else { return }
                message = error.localizedDescription
            }
        }
    }

    @MainActor private func cancelFetch() {
        fetchTask?.cancel()
        generation = UUID()
        fetching = false
        message = "Wetterabfrage abgebrochen. Bereits gespeicherte Werte bleiben erhalten."
    }

    @MainActor private func remove(_ request: RideWeatherRequest) async {
        guard let service, !fetching else { return }
        do { try await service.removeCached(request); weather = nil; message = nil }
        catch { message = "Die Wetterzuordnung konnte nicht entfernt werden: " + error.localizedDescription }
    }
}
