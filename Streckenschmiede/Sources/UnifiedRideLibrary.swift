import SwiftUI
import CoreLocation
import UniformTypeIdentifiers
import CryptoKit

private struct UnifiedRideItem: Identifiable {
    let record: LibraryRideRecord
    var entry: RideArchiveEntry? = nil
    var clips: [RecordedVideoTrainingSelection] = []
    var id: String { record.id }
}

struct UnifiedRideLibrary: View {
    @ObservedObject var ride: RideTracker
    @ObservedObject var sensors: SensorHub
    let activeRoute: RideRoutePlan?
    @State private var records: [LibraryRideRecord] = []
    @State private var videos: [RealVideoRideGroup] = []
    @State private var message = ""
    @State private var importing = false
    @State private var pendingDelete: UnifiedRideItem?
    @State private var loaded = false
    #if HEALTHKIT_ENABLED
    @StateObject private var health = HealthRouteLibrary()
    #endif

    private var items: [UnifiedRideItem] {
        let local = ride.rideHistory.map { entry in
            let clips = videos.first(where: { $0.id == entry.rideID })?.clips ?? []
            return UnifiedRideItem(record: LibraryRideRecord(
                id: "local-" + entry.rideID.uuidString, source: "BikeXercise",
                title: "Aufgezeichnete Fahrt", date: entry.startedAt,
                distance: entry.distanceMeters, duration: Double(entry.ridingSeconds),
                ascent: entry.ascentMeters, descent: entry.descentMeters,
                maximumSpeed: entry.maximumSpeedKmh, hasRoute: ride.historyGPXURL(for: entry) != nil),
                entry: entry, clips: clips)
        }
        return (local + records.map { UnifiedRideItem(record: $0) })
            .sorted { $0.record.date == $1.record.date ? $0.id < $1.id : $0.record.date > $1.record.date }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                #if HEALTHKIT_ENABLED
                Button {
                    Task { await health.refresh(); reloadStored() }
                } label: {
                    HStack {
                        if health.busy { ProgressView() }
                        Label("Apple Health synchronisieren", systemImage: "heart.text.square")
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(RideGlassButtonStyle()).tint(.orange).disabled(health.busy)
                if !health.message.isEmpty {
                    Text(health.message).font(.caption).foregroundStyle(.secondary)
                }
                #endif
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.orange) }
                HStack {
                    Text("Radfahrten").font(.headline)
                    Spacer()
                    Text("\(items.count) Einträge").font(.caption).foregroundStyle(.secondary)
                }
                if loaded && items.isEmpty {
                    ContentUnavailableView("Noch keine Fahrten", systemImage: "map",
                        description: Text("Fahrten aufzeichnen, Apple Health synchronisieren oder eine GPX-Datei importieren."))
                }
                ForEach(items) { item in
                    UnifiedRideCard(ride: ride, sensors: sensors, item: item,
                        onDelete: { pendingDelete = item })
                }
            }.padding(12)
        }
        .background(Color.black)
        .navigationTitle("Aufgezeichnete Fahrten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { RideStatisticsView(ride: ride) } label: {
                    Image(systemName: "chart.bar.xaxis")
                }.accessibilityLabel("Statistik und Rekorde")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { importing = true } label: { Label("GPX / FIT / TCX / CSV importieren", systemImage: "doc.badge.plus") }
                    NavigationLink { IndoorWorldView(mode: .video, sensors: sensors) } label: {
                        Label("Externe GPX- und Videodatei öffnen", systemImage: "video")
                    }
                    if let activeRoute {
                        Button { savePlan(activeRoute) } label: { Label("Aktuelle Route speichern", systemImage: "map") }
                    }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("Strecke hinzufügen")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.xml, .data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let doc = try RideRouteFileLoader.loadDocument(url)
                try saveDocument(doc, title: doc.primaryName ?? url.deletingPathExtension().lastPathComponent,
                    source: url.pathExtension.uppercased(), date: nil)
                reloadStored()
            } catch { message = error.localizedDescription }
        }
        .task {
            reloadStored()
            if let activeRoute { savePlan(activeRoute) }
            await reloadVideos()
        }
        .refreshable {
            reloadStored()
            await reloadVideos()
        }
        .onReceive(NotificationCenter.default.publisher(for: .bikeXerciseVideoSaved)) { _ in
            Task { await reloadVideos() }
        }
        .confirmationDialog("Fahrt lokal löschen?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete) { item in
                Button("Lokal löschen", role: .destructive) {
                    if let entry = item.entry { ride.deleteHistoryEntry(entry); message = ride.status }
                    else {
                        do { try UnifiedRideStore.delete(id: item.id) }
                        catch { message = error.localizedDescription }
                    }
                    pendingDelete = nil
                    reloadStored()
                }
                Button("Abbrechen", role: .cancel) { pendingDelete = nil }
            } message: { _ in
                Text("Apple Health und die aktive Navigationsroute werden nicht verändert. Fahrten aus diesen Quellen können beim nächsten Laden erneut erscheinen.")
            }
    }

    private func reloadStored() {
        do { records = try UnifiedRideStore.records() }
        catch { message = error.localizedDescription }
        loaded = true
    }

    private func reloadVideos() async {
        ride.refreshRideHistory(includeCurrentDay: true)
        let entries = ride.rideHistory
        let result = await Task.detached(priority: .utility) { RealVideoLibraryLoader.load(entries: entries) }.value
        if !Task.isCancelled {
            videos = result.rides
            if !result.notices.isEmpty { message = result.notices.joined(separator: "\n") }
        }
    }

    private func savePlan(_ plan: RideRoutePlan) {
        do {
            let points = plan.points.map { GPXPoint(latitude: $0.latitude, longitude: $0.longitude) }
            let doc = GPXDocument(version: "1.1", creator: "BikeXercise", waypoints: [],
                routes: [GPXRoute(name: plan.destinationName, detail: nil, points: points)], tracks: [])
            try saveDocument(doc, title: plan.destinationName, source: "Route", date: nil)
            reloadStored()
        } catch { message = error.localizedDescription }
    }

    private func saveDocument(_ doc: GPXDocument, title: String, source: String, date: Date?) throws {
        let data = try GPXCodec.encode(doc)
        let id = "gpx-" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if records.contains(where: { $0.id == id }) { return }
        let series = RideDetailSeriesBuilder.make(from: doc)
        let times = doc.primaryRoutePoints.compactMap(\.timestamp)
        var record = LibraryRideRecord(id: id, source: source.isEmpty ? "GPX" : source,
            title: title, date: times.first ?? date ?? Date(),
            distance: series.totalDistanceMeters,
            duration: times.count >= 2 && series.totalElapsedSeconds > 0 ? series.totalElapsedSeconds : nil,
            hasRoute: true)
        record.maximumSpeed = series.samples.compactMap(\.speedKmh).max()
        try UnifiedRideStore.save(record, gpx: data)
    }
}

private struct UnifiedRideCard: View {
    @ObservedObject var ride: RideTracker
    @ObservedObject var sensors: SensorHub
    let item: UnifiedRideItem
    let onDelete: () -> Void
    @State private var coordinates: [CLLocationCoordinate2D] = []
    @State private var fileURL: URL?
    @State private var routeMessage: String?
    @State private var routeLoaded = false
    private var r: LibraryRideRecord { item.record }
    private var average: Double? {
        guard let distance = r.distance, let duration = r.duration, duration > 0 else { return nil }
        return distance / duration * 3.6
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(r.date, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                    .font(.subheadline.bold()).environment(\.locale, Locale(identifier: "de_DE"))
                Spacer(minLength: 4)
                Label(r.source, systemImage: r.source == "Apple Health" ? "heart.fill" : "map")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                if !item.clips.isEmpty {
                    Image(systemName: "video.fill").foregroundStyle(.orange)
                        .accessibilityLabel("Video vorhanden")
                }
                Menu {
                    if let fileURL { ShareLink(item: fileURL) { Label("GPX teilen", systemImage: "square.and.arrow.up") } }
                    Button(role: .destructive, action: onDelete) { Label("Lokal löschen", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.orange) }
                .accessibilityLabel("Fahrtaktionen")
            }
            Text(r.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .top, spacing: 10) {
                if coordinates.count >= 2 {
                    NavigationLink {
                        ScrollView {
                            RouteMap(coordinates: coordinates, height: 440)
                        }.navigationTitle("Streckenkarte")
                    } label: {
                        RouteMap(coordinates: coordinates, height: 168, isInteractive: false)
                            .allowsHitTesting(false)
                    }.buttonStyle(.plain)
                } else {
                    VStack(spacing: 5) {
                        if !routeLoaded && r.hasRoute { ProgressView() }
                        else { Image(systemName: "map").font(.title2).foregroundStyle(.secondary) }
                        Text(routeMessage ?? (r.hasRoute ? "Karte wird geladen" : "Keine GPS-Strecke"))
                            .font(.caption2).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).frame(height: 168)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                }
                VStack(alignment: .leading, spacing: 8) {
                    metric("point.topleft.down.to.point.bottomright.curvepath", "Distanz", number(r.distance.map { $0 / 1000 }, "%.1f km"))
                    metric("timer", "Dauer", duration(r.duration))
                    metric("speedometer", "Ø Tempo", number(average, "%.1f km/h"))
                    metric("mountain.2", "Aufstieg", number(r.ascent, "%.0f m"))
                    metric("arrow.down.right", "Abstieg", number(r.descent, "%.0f m"))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if r.maximumSpeed != nil || r.calories != nil || r.heartRate != nil || r.cadence != nil || r.power != nil {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    if let v = r.maximumSpeed { metric("gauge.with.dots.needle.100percent", "Maximum", number(v, "%.1f km/h")) }
                    if let v = r.calories { metric("flame.fill", "Energie", number(v, "%.0f kcal")) }
                    if let v = r.heartRate { metric("heart.fill", "Ø Puls", number(v, "%.0f bpm")) }
                    if let v = r.cadence { metric("arrow.triangle.2.circlepath", "Ø Kadenz", number(v, "%.0f rpm")) }
                    if let v = r.power { metric("bolt.fill", "Ø Leistung", number(v, "%.0f W")) }
                }
            }
            if let entry = item.entry {
                NavigationLink { RideDetailView(ride: ride, entry: entry) } label: {
                    Label("Details und Diagramme", systemImage: "chart.xyaxis.line").frame(maxWidth: .infinity, minHeight: 36)
                }.buttonStyle(.plain).foregroundStyle(.orange)
            }
            if let fileURL {
                NavigationLink { IndoorWorldView(mode: .route, sensors: sensors, initialRouteURL: fileURL) } label: {
                    Label("Strecke nachfahren", systemImage: "play.circle").frame(maxWidth: .infinity, minHeight: 42)
                }.buttonStyle(.plain).foregroundStyle(.orange)
            }
            ForEach(Array(item.clips.enumerated()), id: \.element.id) { index, clip in
                NavigationLink { IndoorWorldView(mode: .video, sensors: sensors, recordedVideo: clip) } label: {
                    Label(item.clips.count == 1 ? "Video nachfahren" : "Videoabschnitt \(index + 1)", systemImage: "video.fill")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }.buttonStyle(.plain).foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 24))
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 24)))
        .task(id: item.id + String(r.hasRoute)) { await loadRoute() }
    }

    private func metric(_ symbol: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(.orange).frame(width: 17)
            Text(title).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            Text(value).fontWeight(.semibold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }.font(.caption)
    }

    private func number(_ value: Double?, _ format: String) -> String {
        guard let value, value.isFinite else { return "–" }
        return String(format: format, locale: Locale(identifier: "de_DE"), value)
    }

    private func duration(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value < 315_576_000 else { return "–" }
        let seconds = Int(value)
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    @MainActor private func loadRoute() async {
        defer { routeLoaded = true }
        do {
            let url: URL
            if let entry = item.entry {
                guard let local = ride.historyGPXURL(for: entry) else { return }
                url = local
            } else {
                guard r.hasRoute else { return }
                url = try UnifiedRideStore.playbackURL(id: item.id)
            }
            let points = try await Task.detached(priority: .utility) {
                try GPXParser.load(url)
            }.value
            guard !Task.isCancelled else { return }
            let stride = max(1, Int(ceil(Double(points.count) / 1800)))
            var reduced = Swift.stride(from: 0, to: points.count, by: stride).map { points[$0] }
            if stride > 1, let last = points.last { reduced.append(last) }
            coordinates = reduced
            fileURL = url
        } catch { routeMessage = "Karte nicht verfügbar" }
    }
}
