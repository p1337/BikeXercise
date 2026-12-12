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
    @State private var membershipSnapshot = LibraryRouteMembershipSnapshot.empty
    @State private var trainings: [LibraryTrainingSession] = []
    @State private var indexing = false
    @State private var reindexRequested = false
    @State private var videos: [RealVideoRideGroup] = []
    @State private var message = ""
    @State private var importing = false
    @State private var pendingDelete: UnifiedRideItem?
    @State private var editingRide: LibraryRouteRideSummary?
    @State private var loaded = false
    #if HEALTHKIT_ENABLED
    @ObservedObject private var health = HealthRouteLibrary.shared
    #endif

    private var allItems: [UnifiedRideItem] {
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

    private var memberships: [String: String] { membershipSnapshot.memberships }

    private var rideSummaries: [LibraryRouteRideSummary] {
        allItems.map { LibraryRouteRideSummary(id: $0.id, title: $0.record.title,
            date: $0.record.date, hasRoute: $0.record.hasRoute) }
    }

    private var worldMapSources: [LibraryWorldMapSource] {
        allItems.filter { $0.record.hasRoute }.map { item in
            LibraryWorldMapSource(id: item.id, title: item.record.title,
                sourceLabel: item.record.source, date: item.record.date,
                distance: item.record.distance, localRideID: item.entry?.rideID,
                localURL: item.entry.flatMap { ride.historyGPXURL(for: $0) })
        }
    }

    @ViewBuilder private func mapDetail(_ selectedID: String) -> some View {
        if let item = allItems.first(where: { $0.id == selectedID }) {
            ScrollView {
                UnifiedRideCard(ride: ride, sensors: sensors, item: item,
                    related: allItems.filter { groupID($0.id) == groupID(item.id) },
                    trainings: history(item), onDelete: nil, onManage: nil)
                    .padding(12)
            }.navigationTitle("Ausgewählte Fahrt").navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Fahrt nicht verfügbar", systemImage: "map",
                description: Text("Die ausgewählte Fahrt ist nicht mehr in der Bibliothek vorhanden."))
        }
    }

    private func groupID(_ id: String) -> String { memberships[id] ?? id }

    private var groups: [LibraryRouteDisplayGroup<UnifiedRideItem>] {
        LibraryRouteDisplayPolicy.groups(allItems, memberships: memberships,
            id: { $0.id }, date: { $0.record.date }, hasRoute: { $0.record.hasRoute })
    }

    private func history(_ item: UnifiedRideItem) -> [LibraryTrainingSession] {
        trainings.filter { training in
            training.routeID.map { groupID($0) == groupID(item.id) } ?? false
        }
    }

    private var standaloneTraining: [LibraryTrainingSession] {
        let known = Set(allItems.map { groupID($0.id) })
        return trainings.filter { session in
            guard let route = session.routeID else { return true }
            return !known.contains(groupID(route))
        }
    }

    private var frequentRoutes: [LibraryRouteHighlights.Highlight] {
        var completions: [LibraryRouteHighlights.Completion] = []
        for item in allItems {
            let qualifies: Bool
            if let entry = item.entry {
                let protected = (ride.active || ride.recoveryAvailable || ride.hasArchiveAwaitingSave) && ride.rideID == entry.rideID
                let confirmed = entry.healthActivityOrigin?.permits(rideID: entry.rideID, startedAt: entry.startedAt) == true
                qualifies = LibraryRouteHighlights.localOutdoor(finalized: entry.finalizedAt != nil,
                    confirmedCycling: confirmed, protected: protected, distance: entry.distanceMeters, ridingSeconds: entry.ridingSeconds)
            } else {
                qualifies = LibraryRouteHighlights.importedOutdoor(id: item.id, source: item.record.source,
                    hasRoute: item.record.hasRoute, duration: item.record.duration, distance: item.record.distance)
            }
            if qualifies { completions.append(.init(id: item.id, routeID: item.id, kind: .outdoor, date: item.record.date)) }
        }
        for training in trainings {
            guard let routeID = training.routeID else { continue }
            let measured = training.samples.contains { sample in
                (sample.power.map { $0.isFinite && $0 >= 0 } ?? false) ||
                (sample.cadence.map { $0.isFinite && $0 >= 0 } ?? false) ||
                (sample.heartRate.map { $0.isFinite && $0 > 0 } ?? false)
            }
            if LibraryRouteHighlights.indoor(completed: training.completed, closed: training.closed, mode: training.mode,
                seconds: training.activeSeconds, distance: training.distance, realSensorEvidence: measured) {
                completions.append(.init(id: "training-" + training.id.uuidString, routeID: routeID,
                    kind: .indoor, date: training.startedAt))
            }
        }
        return LibraryRouteHighlights.rank(completions, memberships: memberships, visibleRideIDs: Set(allItems.map(\.id)))
    }

    @ViewBuilder private var frequentRoutesSection: some View {
        let highlights = frequentRoutes
        if !highlights.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Häufig gefahren").font(.headline)
                ForEach(highlights) { highlight in
                    if let group = groups.first(where: { $0.id == highlight.id }) {
                        NavigationLink { mapDetail(group.representative.id) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(group.representative.record.title).font(.subheadline.bold()).lineLimit(1)
                                Text("\(highlight.outdoor) Outdoor · \(highlight.indoor) Indoor · \(highlight.total) Abschlüsse")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(highlight.lastUsedAt, format: .dateTime.day().month().year())
                                    .font(.caption2).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain).foregroundStyle(.orange)
                    }
                }
                Text("Bestätigte Abschlüsse mit getrennten Zählern. Demo und reine Streckenimporte zählen nicht; ältere Fahrten ohne Abschlussnachweis können fehlen.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var libraryList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                #if HEALTHKIT_ENABLED
                if !health.automaticSyncEnabled {
                    Button {
                        Task { await health.refresh(requestAuthorization: true) }
                    } label: {
                        Label("Apple Health verbinden", systemImage: "heart.text.square")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(RideGlassButtonStyle()).tint(.orange).disabled(health.busy)
                } else {
                    HStack {
                        Label("Automatischer Health-Import aktiviert", systemImage: "heart.text.square")
                        Spacer(minLength: 0)
                        if health.busy { ProgressView() }
                        Button("Erneut versuchen") { Task { await health.refresh() } }
                            .font(.caption).disabled(health.busy)
                    }.font(.caption)
                }
                if !health.message.isEmpty {
                    Text(health.message).font(.caption).foregroundStyle(.secondary)
                }
                #endif
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.orange) }
                frequentRoutesSection
                HStack {
                    Text("Radfahrten").font(.headline)
                    Spacer()
                    Text("\(groups.count) Strecken · \(trainings.count) Trainings").font(.caption).foregroundStyle(.secondary)
                }
                if loaded && groups.isEmpty {
                    ContentUnavailableView("Noch keine Fahrten", systemImage: "map",
                        description: Text("Fahrten aufzeichnen, Apple Health einmal verbinden oder eine GPX-Datei importieren."))
                }
                ForEach(groups) { group in
                    let item = group.representative
                    UnifiedRideCard(ride: ride, sensors: sensors, item: item,
                        related: group.members, trainings: history(item),
                        onDelete: { pendingDelete = item },
                        onManage: { id in editingRide = rideSummaries.first { $0.id == id } })
                }
                if !standaloneTraining.isEmpty {
                    Text("Training ohne gespeicherte Route").font(.headline)
                    ForEach(standaloneTraining) { training in
                        TrainingHistoryRow(training: training)
                            .padding(12)
                            .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 20)))
                    }
                }
            }.padding(12)
        }
    }

    private var libraryNavigation: some View {
        libraryList
        .background(Color.black)
        .navigationTitle("Aufgezeichnete Fahrten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    LibraryWorldMapView(sources: worldMapSources, memberships: memberships) { mapDetail($0) }
                } label: { Image(systemName: "map") }
                .accessibilityLabel("Fahrtenweltkarte öffnen")
            }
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
    }

    private var libraryImports: some View {
        libraryNavigation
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
    }

    private var routeItemIDs: [String] {
        allItems.filter { $0.record.hasRoute }.map(\.id)
    }

    private var libraryUpdates: some View {
        libraryImports
        .task {
            reloadStored()
            if let activeRoute { savePlan(activeRoute) }
            await reloadVideos()
            await indexRoutes()
            #if HEALTHKIT_ENABLED
            await health.refresh()
            #endif
        }
        .onAppear { reloadStored() }
        .onChange(of: routeItemIDs) { _, _ in
            Task { await indexRoutes() }
        }
        .refreshable {
            reloadStored()
            await reloadVideos()
            await indexRoutes()
        }
        #if HEALTHKIT_ENABLED
        .onReceive(NotificationCenter.default.publisher(for: .bikeXerciseHealthImported)) { _ in
            reloadStored()
            Task { await indexRoutes() }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .bikeXerciseVideoSaved)) { _ in
            Task { await reloadVideos() }
        }
    }

    var body: some View {
        libraryUpdates
        .sheet(item: $editingRide) { selected in
            LibraryRouteGroupEditor(selectedRideID: selected.id, rides: rideSummaries,
                snapshot: membershipSnapshot) { updated in
                    if updated.revision >= membershipSnapshot.revision { membershipSnapshot = updated }
                }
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
        do {
            records = try UnifiedRideStore.records()
            membershipSnapshot = try UnifiedRideStore.routeMembershipSnapshot()
            trainings = try UnifiedRideStore.trainingSessions()
        }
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

    private func indexRoutes() async {
        if indexing {
            reindexRequested = true
            return
        }
        indexing = true
        defer { indexing = false }
        repeat {
            reindexRequested = false
            await indexRoutePass()
        } while reindexRequested && !Task.isCancelled
    }

    private func indexRoutePass() async {
        let changingRideID: UUID? = ride.active || ride.recoveryAvailable || ride.hasArchiveAwaitingSave ? ride.rideID : nil
        let candidates = allItems.filter { $0.record.hasRoute && ($0.entry == nil || $0.entry?.rideID != changingRideID) }
            .sorted { $0.record.date == $1.record.date ? $0.id < $1.id : $0.record.date < $1.record.date }
            .map { item in
                (id: item.id, localRideID: item.entry?.rideID, url: item.entry.flatMap { ride.historyGPXURL(for: $0) })
            }
        do {
            let worker = Task.detached(priority: .utility) {
                var shapes: [LibraryRouteConsolidation.Candidate] = []
                for candidate in candidates {
                    try Task.checkCancellation()
                    guard let source = SelectedRideReplaySource(recordID: candidate.id, localRideID: candidate.localRideID),
                        let snapshot = try? LibraryRouteSourceLoader.snapshot(source: source, localURL: candidate.url),
                        let shape = LibraryRouteVariantMatcher.shape(segments: LibraryRouteGeometry.coordinates(in: snapshot.document)) else { continue }
                    shapes.append(LibraryRouteConsolidation.Candidate(id: candidate.id, shape: shape))
                }
                for attempt in 0..<2 {
                    try Task.checkCancellation()
                    let current = try UnifiedRideStore.routeMembershipSnapshot()
                    let assignments = try LibraryRouteConsolidation.assignments(candidates: shapes, snapshot: current)
                    do { return try UnifiedRideStore.applyAutomaticRouteAssignments(assignments, expected: current) }
                    catch LibraryRouteMembershipError.changed where attempt == 0 { continue }
                }
                throw LibraryRouteMembershipError.changed
            }
            let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            if !Task.isCancelled, result.revision >= membershipSnapshot.revision { membershipSnapshot = result }
        } catch { if !Task.isCancelled { message = "Streckenzuordnung: " + error.localizedDescription } }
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
    @ObservedObject private var proAccess = ProAccessStore.shared
    let item: UnifiedRideItem
    let related: [UnifiedRideItem]
    let trainings: [LibraryTrainingSession]
    let onDelete: (() -> Void)?
    let onManage: ((String) -> Void)?
    @State private var showHistory = false
    @State private var coordinates: [CLLocationCoordinate2D] = []
    @State private var fileURL: URL?
    @State private var routeMessage: String?
    @State private var routeLoaded = false
    @State private var sharingRoute: LibraryRouteShareRequest?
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
                    if r.hasRoute {
                        Button { shareRoute(item) } label: { Label("Nur Strecke teilen …", systemImage: "map") }
                    }
                    if let fileURL {
                        ShareLink(item: fileURL) { Label("Fahrt sichern (Original-GPX)", systemImage: "square.and.arrow.up") }
                    }
                    if let onManage {
                        Button { onManage(item.id) } label: { Label("Strecke verwalten", systemImage: "rectangle.3.group") }
                    }
                    if let onDelete { Button(role: .destructive, action: onDelete) { Label("Lokal löschen", systemImage: "trash") } }
                } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.orange) }
                .accessibilityLabel("Fahrtaktionen")
            }
            Text(r.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Button { showHistory.toggle() } label: {
                HStack {
                    Label("\(related.filter { $0.entry != nil || $0.record.source == "Apple Health" }.count) Fahrten", systemImage: "bicycle")
                    Spacer()
                    Label("\(trainings.count) Trainings", systemImage: "figure.indoor.cycle")
                    Image(systemName: showHistory ? "chevron.up" : "chevron.down")
                }.font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }.buttonStyle(.plain)
            if showHistory {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(related) { other in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(other.record.date, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                                .font(.subheadline.bold()).environment(\.locale, Locale(identifier: "de_DE"))
                            Text(other.record.source + " · " + number(other.record.distance.map { $0 / 1000 }, "%.1f km") + " · " + duration(other.record.duration))
                                .font(.caption).foregroundStyle(.secondary)
                            if let onManage {
                                Button { onManage(other.id) } label: {
                                    Label("Streckenzuordnung ändern", systemImage: "rectangle.3.group")
                                }.buttonStyle(.plain).foregroundStyle(.orange).font(.caption)
                            }
                            if let entry = other.entry {
                                NavigationLink { RideDetailView(ride: ride, entry: entry) } label: {
                                    Label("Fahrtdaten und Diagramme", systemImage: "chart.xyaxis.line")
                                }.buttonStyle(.plain).foregroundStyle(.orange).font(.caption)
                            }
                            if other.record.hasRoute,
                               let source = SelectedRideReplaySource(recordID: other.id, localRideID: other.entry?.rideID) {
                                NavigationLink {
                                    HistoricalWeatherView(selection: .init(source: source,
                                        localURL: other.entry.flatMap { ride.historyGPXURL(for: $0) }))
                                } label: { Label("Historisches Wetter", systemImage: "cloud.sun") }
                                .buttonStyle(.plain).foregroundStyle(.orange).font(.caption)
                                Button { shareRoute(other) } label: {
                                    Label("Nur diese Strecke teilen …", systemImage: "square.and.arrow.up")
                                }.buttonStyle(.plain).foregroundStyle(.orange).font(.caption)
                                HStack {
                                    NavigationLink {
                                        SelectedRideReplayView(ride: ride, sensors: sensors, source: source)
                                    } label: { Label("Strecke nachfahren", systemImage: "play.circle") }
                                    .buttonStyle(.plain).foregroundStyle(proAccess.hasPro ? Color.orange : Color.green.opacity(0.6))
                                    ProFeatureBadge(feature: .routeReplay)
                                }.font(.caption)
                                NavigationLink {
                                    GhostOutdoorReplayView(ride: ride, sensors: sensors, source: source)
                                } label: {
                                    Label("Draußen nachfahren", systemImage: "bicycle")
                                }.buttonStyle(.plain).foregroundStyle(.orange).font(.caption)
                            }
                            ForEach(other.clips) { clip in
                                HStack {
                                    NavigationLink { IndoorWorldView(mode: .video, sensors: sensors, recordedVideo: clip, libraryRouteID: other.id) } label: {
                                        Label(clip.fileName, systemImage: "video.fill").lineLimit(1)
                                    }.buttonStyle(.plain).foregroundStyle(proAccess.hasPro ? Color.orange : Color.green.opacity(0.6))
                                    ProFeatureBadge(feature: .realVideo)
                                }.font(.caption)
                            }
                        }
                        Divider()
                    }
                    ForEach(trainings) { training in
                        VStack(alignment: .leading, spacing: 5) {
                            TrainingHistoryRow(training: training)
                            if let routeID = training.routeID,
                               let original = related.first(where: { $0.id == routeID && $0.record.hasRoute }),
                               let source = SelectedRideReplaySource(recordID: original.id, localRideID: original.entry?.rideID) {
                                HStack {
                                    NavigationLink {
                                        SelectedRideReplayView(ride: ride, sensors: sensors, source: source, originalTraining: training)
                                    } label: {
                                        Label("Dieses Training nachfahren", systemImage: "play.circle")
                                    }.buttonStyle(.plain).foregroundStyle(proAccess.hasPro ? Color.orange : Color.green.opacity(0.6))
                                    ProFeatureBadge(feature: .routeReplay)
                                }.font(.caption)
                            } else if training.routeID != nil {
                                Text("Die ursprüngliche Strecke dieses Trainings ist nicht verfügbar.")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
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
            if r.hasRoute,
               let source = SelectedRideReplaySource(recordID: item.id, localRideID: item.entry?.rideID) {
                NavigationLink {
                    HistoricalWeatherView(selection: .init(source: source,
                        localURL: item.entry.flatMap { ride.historyGPXURL(for: $0) }))
                } label: { Label("Historisches Wetter", systemImage: "cloud.sun").frame(maxWidth: .infinity, minHeight: 36) }
                .buttonStyle(.plain).foregroundStyle(.orange)
                HStack {
                    NavigationLink {
                        SelectedRideReplayView(ride: ride, sensors: sensors, source: source)
                    } label: {
                        Label("Strecke nachfahren", systemImage: "play.circle").frame(maxWidth: .infinity, minHeight: 42)
                    }.buttonStyle(.plain).foregroundStyle(proAccess.hasPro ? Color.orange : Color.green.opacity(0.6))
                    ProFeatureBadge(feature: .routeReplay)
                }
                NavigationLink {
                    GhostOutdoorReplayView(ride: ride, sensors: sensors, source: source)
                } label: {
                    Label("Draußen nachfahren", systemImage: "bicycle").frame(maxWidth: .infinity, minHeight: 42)
                }.buttonStyle(.plain).foregroundStyle(.orange)
            }
            ForEach(Array(item.clips.enumerated()), id: \.element.id) { index, clip in
                HStack {
                    NavigationLink { IndoorWorldView(mode: .video, sensors: sensors, recordedVideo: clip, libraryRouteID: item.id) } label: {
                        Label(item.clips.count == 1 ? "Video nachfahren" : "Videoabschnitt \(index + 1)", systemImage: "video.fill")
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }.buttonStyle(.plain).foregroundStyle(proAccess.hasPro ? Color.orange : Color.green.opacity(0.6))
                    ProFeatureBadge(feature: .realVideo)
                }
            }
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 24))
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 24)))
        .task(id: item.id + String(r.hasRoute)) { await loadRoute() }
        .sheet(item: $sharingRoute) { request in LibraryRouteShareView(request: request) }
    }

    private func shareRoute(_ selected: UnifiedRideItem) {
        guard let source = SelectedRideReplaySource(recordID: selected.id, localRideID: selected.entry?.rideID) else { return }
        sharingRoute = LibraryRouteShareRequest(source: source,
            localURL: selected.entry.flatMap { ride.historyGPXURL(for: $0) })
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
        guard !Task.isCancelled else { return }
        coordinates = []
        fileURL = nil
        routeMessage = nil
        routeLoaded = false
        defer { if !Task.isCancelled { routeLoaded = true } }
        do {
            let url: URL
            if let entry = item.entry {
                guard let local = ride.historyGPXURL(for: entry) else {
                    if r.hasRoute { routeMessage = "Karte nicht verfügbar" }
                    return
                }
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
        } catch { if !Task.isCancelled { routeMessage = "Karte nicht verfügbar" } }
    }
}


/// Resolve the selected history row again on entry. Never use a group member's
/// cached preview URL as a fallback for a missing original.
private struct SelectedRideReplayView: View {
    @ObservedObject var ride: RideTracker
    @ObservedObject var sensors: SensorHub
    let source: SelectedRideReplaySource
    var originalTraining: LibraryTrainingSession? = nil
    @State private var resolvedSnapshot: SelectedRideReplaySnapshot?
    @State private var unavailableSource: SelectedRideReplaySource?
    @State private var loadGeneration = UUID()

    var body: some View {
        replayContent.task(id: source.recordID) { await resolveRoute() }
    }

    @ViewBuilder private var replayContent: some View {
        if let snapshot = resolvedSnapshot, snapshot.source == source {
            replayDestination(snapshot).id(replayIdentity(snapshot))
        } else if unavailableSource == source {
            unavailableContent
        } else {
            ProgressView("Strecke wird geladen …")
        }
    }

    private func replayDestination(_ snapshot: SelectedRideReplaySnapshot) -> IndoorWorldView {
        IndoorWorldView(mode: IndoorWorldView.Mode.route, sensors: sensors,
                        initialRouteSnapshot: snapshot, originalTraining: originalTraining,
                        libraryRouteID: snapshot.source.recordID)
    }

    private func replayIdentity(_ snapshot: SelectedRideReplaySnapshot) -> String {
        let trainingID: String = originalTraining?.id.uuidString ?? "route"
        let components: [String] = [snapshot.source.recordID, snapshot.revisionSHA256, trainingID]
        return components.joined(separator: ":")
    }

    private var unavailableContent: some View {
        ContentUnavailableView("Strecke nicht verfügbar", systemImage: "map",
            description: Text("Die ausgewählte Fahrt hat keine lesbare GPS-Strecke."))
    }

    @MainActor private func resolveRoute() async {
        guard !Task.isCancelled, resolvedSnapshot?.source != source else { return }
        let generation = UUID()
        loadGeneration = generation
        unavailableSource = nil
        let selected = source
        let localURL = selected.localRideID.flatMap { id in
            ride.rideHistory.first(where: { $0.rideID == id }).flatMap { ride.historyGPXURL(for: $0) }
        }
        do {
            let worker = Task.detached(priority: .utility) {
                try Task.checkCancellation()
                let url = try selected.resolve(local: { _ in localURL },
                                                stored: { try UnifiedRideStore.playbackURL(id: $0) })
                return try SelectedRideReplaySnapshot.load(source: selected, url: url) { data in
                    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                }
            }
            let snapshot = try await withTaskCancellationHandler(operation: {
                try await worker.value
            }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, loadGeneration == generation, snapshot.source == selected else { return }
            resolvedSnapshot = snapshot
        } catch {
            guard !Task.isCancelled, loadGeneration == generation else { return }
            unavailableSource = selected
        }
    }
}

private struct TrainingHistoryRow: View {
    let training: LibraryTrainingSession

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(training.title, systemImage: "figure.indoor.cycle").font(.subheadline.bold())
                Spacer()
                Text(training.completed ? "Abgeschlossen" : training.closed ? "Beendet" : "Zwischenspeicher")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text(training.startedAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                .font(.caption).environment(\.locale, Locale(identifier: "de_DE"))
            Text(String(format: "%.1f km · %.0f min", training.distance / 1000, training.activeSeconds / 60))
                .font(.caption).monospacedDigit()
            HStack(spacing: 12) {
                if let p = training.averagePower { Text(String(format: "Ø %.0f W", p)) }
                if let h = training.averageHeartRate { Text(String(format: "Ø %.0f bpm", h)) }
                if let c = training.averageCadence { Text(String(format: "Ø %.0f rpm", c)) }
            }.font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
