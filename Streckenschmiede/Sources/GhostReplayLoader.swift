import Foundation
import CryptoKit

/// Local files and local SQLite only. A selected immutable snapshot is never
/// substituted with a representative ride, a network route or a total duration.
enum GhostReplayLoader {
    static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func source(recordID: String) -> SelectedRideReplaySource? {
        let local = recordID.hasPrefix("local-") ? UUID(uuidString: String(recordID.dropFirst(6))) : nil
        return SelectedRideReplaySource(recordID: recordID, localRideID: local)
    }

    static func snapshot(source: SelectedRideReplaySource) throws -> SelectedRideReplaySnapshot {
        let archives = source.localRideID == nil ? [] : try RideArchiveStore.load()
        return try snapshot(source: source, archives: archives)
    }

    static func fileSnapshot(url: URL, source: SelectedRideReplaySource? = nil) throws -> SelectedRideReplaySnapshot {
        // A private identity for an explicitly imported file. No library row
        // is created, and no other stored ride is substituted for these bytes.
        let selected = source ?? .stored("file-" + fingerprint(Data(url.standardizedFileURL.path.utf8)))
        return try SelectedRideReplaySnapshot.load(source: selected, url: url,
            decode: { try RideFileImporter.decode($0, fileExtension: url.pathExtension) }, fingerprint: fingerprint)
    }

    private static func snapshot(source: SelectedRideReplaySource,
                                 archives: [RideArchiveEntry]) throws -> SelectedRideReplaySnapshot {
        try Task.checkCancellation()
        let url = try source.resolve(local: { id in
            archives.first(where: { $0.rideID == id }).flatMap { RideArchiveStore.gpxURL(for: $0) }
        }, stored: { try UnifiedRideStore.playbackURL(id: $0) })
        return try SelectedRideReplaySnapshot.load(source: source, url: url, fingerprint: fingerprint)
    }

    /// GPX segment boundaries are evidence of discontinuity, not permission
    /// to add a straight connector. Ordinary single-segment pauses are handled
    /// from exact local pause evidence, when that evidence is available.
    static func continuousPoints(_ document: GPXDocument) throws -> [GPXPoint] {
        try GhostGPXAdapter.continuousPoints(document)
    }

    private static func pauses(source: SelectedRideReplaySource,
                               archives: [RideArchiveEntry]) -> [GhostPause]? {
        guard let id = source.localRideID,
              let entry = archives.first(where: { $0.rideID == id }),
              let end = entry.finalizedAt, let timeline = entry.healthPauseTimeline,
              let exact = timeline.exactPauses(start: entry.startedAt, end: end) else { return nil }
        return exact.map { .init(start: $0.start.timeIntervalSince1970, end: $0.end.timeIntervalSince1970) }
    }

    private static func reference(snapshot: SelectedRideReplaySnapshot,
                                   archives: [RideArchiveEntry], basis: GhostTimeBasis,
                                   route: GhostRouteGeometry) throws -> GhostReference {
        try GhostGPXAdapter.reference(document: snapshot.document, id: snapshot.source.recordID,
            revision: snapshot.revisionSHA256, basis: basis,
            exactPauses: pauses(source: snapshot.source, archives: archives), route: route)
    }

    static func trainingRevision(_ training: LibraryTrainingSession) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return fingerprint(try encoder.encode(training))
    }

    private static func trainingReference(_ training: LibraryTrainingSession,
                                          expectedRoute: GhostTrainingRoute,
                                          canonicalLength: Double) throws -> GhostReference {
        guard training.closed, training.completed, training.routeID == expectedRoute.recordID,
              let capture = training.ghostCapture else { throw GhostReferenceError.incompatible }
        let measured = try capture.reference(id: "training-" + training.id.uuidString,
            title: training.title, expectedRoute: expectedRoute)
        let knots = measured.knots.map { GhostReference.Knot(seconds: $0.seconds,
            meters: $0.meters / expectedRoute.length * canonicalLength) }
        return try GhostReference.makeMeasured(id: measured.id, revision: trainingRevision(training),
            title: measured.title, basis: .active, knots: knots, requiredDistance: canonicalLength)
    }

    static func load(snapshot: SelectedRideReplaySnapshot,
                     originalTraining: LibraryTrainingSession? = nil) throws -> GhostReferenceSet {
        try Task.checkCancellation()
        let points = try continuousPoints(snapshot.document)
        let route = try GhostRouteGeometry(points: points.map { .init(latitude: $0.latitude, longitude: $0.longitude) })
        var notices: [String] = []
        let archives: [RideArchiveEntry]
        do { archives = try RideArchiveStore.load() }
        catch {
            archives = []
            notices.append("Pausenarchiv nicht lesbar; Vergleich nur nach GPS-Gesamtzeit.")
        }
        let originalRoute = GhostTrainingRoute(recordID: snapshot.source.recordID,
            revision: snapshot.revisionSHA256, length: route.length)
        let basis: GhostTimeBasis = originalTraining != nil || pauses(source: snapshot.source, archives: archives) != nil ? .active : .elapsed
        let original: GhostReference?
        do {
            if let originalTraining {
                original = try trainingReference(originalTraining, expectedRoute: originalRoute, canonicalLength: route.length)
            } else {
                original = try reference(snapshot: snapshot, archives: archives, basis: basis, route: route)
            }
        }
        catch {
            original = nil
            notices.append("Original: " + error.localizedDescription)
        }
        var candidates = original.map { [$0] } ?? []
        if originalTraining != nil,
           let selectedRide = try? reference(snapshot: snapshot, archives: archives, basis: basis, route: route) {
            candidates.append(selectedRide)
        }
        var rejected = 0
        var complete = true
        var trainingRoutes = [snapshot.source.recordID: originalRoute]
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        do {
            let membership = try UnifiedRideStore.routeMembershipSnapshot()
            let ids = membership.members(containing: snapshot.source.recordID)
            for id in ids where id != snapshot.source.recordID {
                try Task.checkCancellation()
                guard ProcessInfo.processInfo.systemUptime <= deadline else { complete = false; break }
                guard let selected = source(recordID: id) else { rejected += 1; continue }
                do {
                    let candidate = try self.snapshot(source: selected, archives: archives)
                    let geometry = try GhostRouteGeometry(points: continuousPoints(candidate.document).map {
                        .init(latitude: $0.latitude, longitude: $0.longitude)
                    })
                    guard route.isEquivalent(to: geometry) else { rejected += 1; continue }
                    trainingRoutes[id] = .init(recordID: id, revision: candidate.revisionSHA256, length: geometry.length)
                    candidates.append(try reference(snapshot: candidate, archives: archives, basis: basis, route: route))
                } catch is CancellationError { throw CancellationError() }
                catch { rejected += 1 }
            }
            if basis == .active {
                for training in try UnifiedRideStore.trainingSessions() {
                    try Task.checkCancellation()
                    guard ProcessInfo.processInfo.systemUptime <= deadline else { complete = false; break }
                    guard training.id != originalTraining?.id, let id = training.routeID,
                          let expected = trainingRoutes[id] else { continue }
                    if let reference = try? trainingReference(training, expectedRoute: expected, canonicalLength: route.length) {
                        candidates.append(reference)
                    }
                }
            }
            // A concurrent manual split/merge invalidates the candidate set.
            if try UnifiedRideStore.routeMembershipSnapshot() != membership { complete = false }
        } catch is CancellationError { throw CancellationError() }
        catch { complete = false }
        if !complete {
            candidates = []
            notices.append("Bestzeit noch nicht vollständig prüfbar. Die Originalfahrt bleibt verfügbar.")
        } else if rejected > 0 {
            notices.append("\(rejected) Fahrt(en) ohne passende vollständige Strecke und Zeitbasis ausgeschlossen.")
        }
        if basis == .elapsed {
            notices.append("Gesamtzeitvergleich: Pausen zählen mit. Es wird keine unbekannte Pausenzeit abgezogen.")
        }
        return GhostReferenceSet(route: route, basis: basis, original: original,
                                 candidates: candidates, notices: notices)
    }
}
