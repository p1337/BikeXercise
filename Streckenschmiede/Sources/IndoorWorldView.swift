import SwiftUI
import MapKit
import CoreLocation
import UniformTypeIdentifiers
import AVKit
import UIKit

struct IndoorWorldView: View {
    enum Mode: String { case route = "GPX-Streckenfahrt", free = "Freie Welt", video = "Real Video" }
    let mode: Mode
    @ObservedObject var sensors: SensorHub
    @ObservedObject private var proAccess = ProAccessStore.shared
    @Environment(\.scenePhase) private var scenePhase
    var initialRouteURL: URL? = nil
    var initialRouteSnapshot: SelectedRideReplaySnapshot? = nil
    var originalTraining: LibraryTrainingSession? = nil
    var recordedVideo: RecordedVideoTrainingSelection? = nil
    var libraryRouteID: String? = nil
    @State private var libraryTraining = LibraryTrainingRecorder()
    @State private var trainingLastTick: Double = 0
    @State private var trainingDistanceOrigin: Double = 0
    @State private var initialRouteLoaded = false
    @State private var activeReplaySnapshot: SelectedRideReplaySnapshot?
    @StateObject private var ghost = GhostReplayController()
    @State private var ghostLoadTask: Task<Void, Never>?

    private var activeLibraryRouteID: String? {
        // A newly imported route must not inherit the historical source identity.
        initialRouteSnapshot == nil ? libraryRouteID : activeReplaySnapshot?.source.recordID
    }
    @State private var realVideoCourse: RealVideoDistanceCourse?
    @State private var holdsVideoAccess = false
    @State private var videoSeekInFlight = false
    @State private var videoSeekGeneration = UUID()
    @State private var lastVideoSync = Date.distantPast
    enum VisualMode: String, CaseIterable { case automatic = "Automatisch", aerial3D = "3D-Luftbild", panorama = "Look Around" }
    @State private var visualMode: VisualMode = .aerial3D
    @State private var points: [CLLocationCoordinate2D] = []
    @State private var flightRoute: IndoorFlightRoute?
    @State private var flightCamera: IndoorFlightPose?
    @AppStorage("indoorFlatStreetView") private var flatStreetView = false
    @State private var roadRecoveryPending = false
    @State private var lastRoadPlacementCheck = Date.distantPast
    @State private var offRoadSince: Date?
    @State private var smoothedCameraCenter: CLLocationCoordinate2D?
    @State private var scene: MKLookAroundScene?
    @State private var index = 0
    @State private var message = ""
    @State private var importer = false
    @State private var videoImporter = false
    @State private var player: AVPlayer?
    @State private var videoURL: URL?
    @State private var query = ""
    @State private var destinationQuery = ""
    @State private var routeQueryDebounce: Task<Void, Never>?
    @StateObject private var startSearch = IndoorAddressSearch()
    @StateObject private var endSearch = IndoorAddressSearch()
    @State private var addressFocus: AddressField?
    private enum AddressField: Hashable { case start, end }
    @State private var selectedStart: MKLocalSearchCompletion?
    @State private var selectedEnd: MKLocalSearchCompletion?
    @StateObject private var positionPicker = CurrentPositionPicker()
    @State private var startPreparation = IndoorStartPreparationPolicy()
    @State private var startPreparationTask: Task<Void, Never>?
    @State private var startPreparationTimeout: Task<Void, Never>?
    @State private var freeStartAwaitingRoad: IndoorStartPreparationPolicy.Ticket?
    @State private var selectedStartCoordinate: CLLocationCoordinate2D?
    @State private var selectedEndCoordinate: CLLocationCoordinate2D?
    private let currentPositionLabel = "Aktuelle Position"
    @State private var previewCamera: MapCameraPosition = .automatic
    @State private var routeReady = false
    @State private var routeError = false
    @State private var guided = false
    @State private var guidedDestination: CLLocationCoordinate2D?
    @State private var lastTurnRequest: Date = .distantPast
    @State private var routing = false
    @State private var routeTask: Task<Void, Never>?
    @State private var roadOptions: [[CLLocationCoordinate2D]] = []
    @State private var localRoadNetwork: IndoorRoadNetwork?
    @State private var roadNetworkTask: Task<Void, Never>?
    @State private var roadNetworkGeneration = UUID()
    @State private var lastRoadNetworkRequest = Date.distantPast
    @State private var roadNetworkError: String?
    @State private var showOSMDiagnostics = false
    @State private var roadNetworkFailures = 0
    @State private var minimapRoads: [[CLLocationCoordinate2D]] = []
    @State private var minimapLastPosition: CLLocationCoordinate2D?
    @State private var lastMinimapRefresh = Date.distantPast
    @State private var lastJunctionCheck = Date.distantPast
    @State private var lastPassedJunction: Int64?
    @State private var activeTurnJunction: Int64?
    @State private var activeTurnDistance: Double?
    @State private var activeRoundabout = false
    @State private var waitingRoundaboutID: Int64?
    @State private var waitingOrdinaryJunctionID: Int64?
    @State private var silentVerifiedStraight = false
    private var roundaboutLocked: Bool {
        activeRoundabout && activeTurnDistance.map { flightRouteAlong >= $0 } == true
    }
    private struct PreparedJunctionBranch {
        let coordinates: [CLLocationCoordinate2D]
        let reachesDestination: Bool
    }
    @State private var preparedJunctionID: Int64?
    @State private var preparedJunctionHeading: Double?
    @State private var preparedJunctionBranches: [IndoorTurnDirection: PreparedJunctionBranch] = [:]
    @State private var junctionPreloadTask: Task<Void, Never>?
    @State private var junctionPreloadGeneration = UUID()
    @State private var junctionWarning = false
    @State private var signalPaths: [[CLLocationCoordinate2D]] = []
    @State private var turnCompletionDistance: Double?
    @State private var turnHoldDistance: Double?
    @State private var turnFallbackTask: Task<Void, Never>?
    @State private var turnFallbackGeneration = UUID()
    @State private var lastTurnFallback = Date.distantPast
    @State private var freeRouteGeneration = UUID()
    @State private var lastFreeRouteAttempt = Date.distantPast
    @State private var wantsWideTurn = false
    @State private var continuationTask: Task<Void, Never>?
    @State private var continuationGeneration = UUID()
    @State private var continuationPending = false
    @State private var continuationDestination: CLLocationCoordinate2D?
    @State private var continuationSide = 0.0
    @State private var continuationWide = false
    @State private var lastContinuationAttempt = Date.distantPast
    @State private var continuationFailure: String?
    @State private var continuationFailures = 0
    @State private var reversalReturnPath: [CLLocationCoordinate2D] = []
    @State private var automaticDeadEnds: [CLLocationCoordinate2D] = []
    @State private var lastAutomaticReversalUptime = -Double.infinity
    @State private var lastAutomaticReversalDistance = -Double.infinity
    @State private var goalBufferEndpoints: [CLLocationCoordinate2D] = []
    private struct TurnOption: Identifiable {
        let junction: IndoorRoadNetwork.Junction
        let branch: IndoorRoadNetwork.Branch
        var id: IndoorTurnChoiceID {
            IndoorTurnChoiceID(junction: junction.id, entry: branch.entryNodeID ?? 0,
                               exitRingNode: branch.roundabout?.exitRingNodeID)
        }
    }
    private struct BranchRecovery {
        let junctionIndex: Int
        let junction: CLLocationCoordinate2D
        let first: CLLocationCoordinate2D
        let onward: [CLLocationCoordinate2D]
        let junctionID: Int64?
        let onwardReachesGoal: Bool
    }
    private struct RejectedBranch {
        let junction: CLLocationCoordinate2D
        let first: CLLocationCoordinate2D
    }
    @State private var nearbyTurns: [TurnOption] = []
    @State private var selectedTurnID: IndoorTurnChoiceID?
    @State private var straightRequested = false
    @State private var branchRecovery: BranchRecovery?
    @State private var rejectedBranches: [RejectedBranch] = []
    @State private var recoveryUntil: Double?
    @State private var recoveryJunctionID: Int64?
    @State private var lastRecoveryAttempt = Date.distantPast
    @State private var traveledRoadHistory: [CLLocationCoordinate2D] = []
    @AppStorage("valhallaEndpoint") private var localValhallaEndpoint = ValhallaEndpointPolicy.publicTestEndpoint
    @AppStorage("rideRoutingProfile") private var localRoutingProfile = BicycleRoutingProfile.preferCycleways.rawValue
    @State private var selectedRoad: [CLLocationCoordinate2D] = []
    @State private var running = false
    @State private var demo = true
    @State private var showingProHint = false
    @AppStorage("indoorDemoWatts") private var demoWatts = 150.0
    @AppStorage("indoorHUDDistance") private var showHUDDistance = true
    @AppStorage("indoorHUDPower") private var showHUDPower = true
    @AppStorage("indoorHUDGrade") private var showHUDGrade = true
    @AppStorage("indoorHUDElevationProfile") private var showHUDElevationProfile = false
    @AppStorage("indoorHUDPulse") private var showHUDPulse = false
    @AppStorage("indoorHUDCadence") private var showHUDCadence = false
    @AppStorage("indoorHUDTrainerGrade") private var showHUDTrainerGrade = false
    @AppStorage("indoorHUDTrainerStatus") private var showHUDTrainerStatus = false
    @AppStorage("indoorDemoMaximumModelCadenceRPM") private var demoMaximumModelCadenceRPM = 160.0
    @AppStorage("indoorDemoStallTorqueNm") private var demoStallTorqueNm = 100.0
    @AppStorage("indoorPhysicsMassKg") private var physicsMassKg = 90.0
    @State private var rideProfileMassKg: Double?
    @State private var rideProfileMassNote = ""
    @AppStorage("indoorPhysicsCrr") private var physicsCrr = 0.006
    @AppStorage("indoorPhysicsCdA") private var physicsCdA = 0.40
    @AppStorage("indoorPhysicsEfficiency") private var physicsEfficiency = IndoorEfficiencySetting.defaultValue
    @State private var powerPhysics = IndoorPowerPhysics()
    @State private var currentPowerWatts: Double? = nil
    @State private var routeGrade: Double? = nil
    @State private var physicsElevations: [String: Double] = [:]
    @State private var roadElevation = RoadElevationWindowState()
    @State private var roadElevationPolicy = RoadElevationProviderPolicy()
    @State private var roadElevationSelectedEndpoint: String?
    @State private var roadElevationTask: Task<Void, Never>?
    @State private var roadElevationTaskID: UUID?
    @State private var lastPowerSample = Date.distantPast
    @State private var speedDragOrigin: Double?
    @State private var speedDragMoved = false
    @State private var speedDragOffset: CGFloat = 0
    @State private var speedDragHapticValue: Int?
    @State private var powerHUDWatts: Int? = nil
    @State private var powerHUDRevision = 0
    @State private var gearControl: IndoorGearControl?
    @State private var rideGearRatios: [Double] = []
    @State private var rideWheelCircumferenceMeters: Double?
    @State private var roadTrainerSession: UUID?
    @State private var roadTrainerStartIntent = IndoorTrainerStartIntent()
    @State private var roadTrainerLastMotionUptime: TimeInterval?
    @State private var roadTrainerLimitNote = ""
    @State private var gearHUD: String?
    @State private var gearHUDRevision = 0
    @State private var gearDragOffset: CGFloat = 0
    @State private var gearDragDirection: ClickShiftDirection?
    @GestureState private var gearDragActive = false
    @State private var chaseDistance = 28.0
    @State private var cameraHeading: Double?
    @State private var cameraAngularVelocity = 0.0
    @State private var cameraLastUpdate: Date?
    @State private var smoothedZoom = 112.0
    @State private var lastTickUptime: TimeInterval?
    @State private var cameraResumeRevision = 0
    @State private var traveledLine: [CLLocationCoordinate2D] = []
    @State private var lastLineIndex = -1
    private enum DemoKey: Hashable { case left, right, straight, uTurn, minus, plus, zoomIn, zoomOut }
    @State private var controlFlashes: [DemoKey: Date] = [:]
    @State private var completedControlFlashes: [DemoKey: Bool] = [:]
    @State private var fullscreen = false
    @State private var flightSurfaceFrame = CGRect.zero
    @State private var flightControlsFrame = CGRect.zero
    @State private var flightMinimapFrame = CGRect.zero
    @State private var flightRightControlsFrame = CGRect.zero
    @State private var pendingTurn: Double?
    @State private var originalGuidedPath: [CLLocationCoordinate2D] = []
    @State private var originalProgressIndex = 0
    @State private var detourHistory: [CLLocationCoordinate2D] = []
    private struct DetourChoice { let path: [CLLocationCoordinate2D]; let turn: CLLocationCoordinate2D; let rejoin: Int; let extra: Double }
    @State private var detourChoices: [DetourChoice] = []
    @State private var detourSelection = 0
    @State private var detourSide: Double?
    @State private var detourScale = 1.0
    @State private var detourLoading = false
    @State private var detourTask: Task<Void, Never>?
    @State private var detourGeneration = UUID()
    @State private var turnCompletionIndex: Int?
    @State private var turnReferenceHeading: Double?
    @State private var panoramaTask: Task<Void, Never>?
    @State private var preloadTask: Task<Void, Never>?
    @State private var panoramaGeneration = UUID()
    @State private var panoramaCache: [Int: UIImage] = [:]
    @State private var unavailableSlots: Set<Int> = []
    @State private var currentSlot = 0
    @State private var routeBaseMeters = 0.0
    @State private var routeDistances: [Double] = []
    @State private var lastPresentedSlot: Int?
    private let panoramaSpacing = 30.0
    private let panoramaHorizon = 10
    @State private var miniCamera: MapCameraPosition = .automatic
    @State private var panoramaImage: UIImage?
    @State private var previousPanorama: UIImage?
    @State private var panoramaBlend = 1.0
    @State private var panoramaZoom = 1.0
    @State private var riderPosition: CLLocationCoordinate2D?
    @State private var blinkUntil = Date.distantPast
    @State private var blinkDirection = 0.0
    @State private var accumulated = 0.0
    @State private var lastPanoramaIndex = -100
    @State private var heading = 0.0
    @State private var freeCoordinate: CLLocationCoordinate2D?
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()
    private var speed: Double { powerPhysics.kmh }

    private func elevationKey(latitude: Double, longitude: Double) -> String {
        String(Int((latitude * 1_000_000).rounded())) + ":" + String(Int((longitude * 1_000_000).rounded()))
    }

    private func installPhysicsElevations(_ samples: [GPXPoint]) {
        var values: [String: Double] = [:]
        var ambiguous: Set<String> = []
        for point in samples {
            guard point.latitude.isFinite, point.longitude.isFinite,
                  (-90...90).contains(point.latitude), (-180...180).contains(point.longitude) else { continue }
            let key = elevationKey(latitude: point.latitude, longitude: point.longitude)
            guard !ambiguous.contains(key) else { continue }
            guard let elevation = point.elevationMeters, elevation.isFinite,
                  (-1000...10000).contains(elevation),
                  values[key].map({ $0 == elevation }) ?? true else {
                ambiguous.insert(key)
                values.removeValue(forKey: key)
                continue
            }
            values[key] = elevation
        }
        physicsElevations = values
        routeGrade = nil
    }

    private func selectRoadElevationProvider(restart: Bool = false) {
        let endpoint = localValhallaEndpoint
        guard restart || roadElevationSelectedEndpoint != endpoint else { return }
        roadElevationSelectedEndpoint = endpoint
        let key = (try? ValhallaEndpointPolicy.routeURL(from: endpoint))
            .flatMap { RoadElevationEndpoint.url(from: $0) }
            .flatMap { RoadElevationProviderKey(heightURL: $0) }
        roadElevationPolicy.select(key, at: ProcessInfo.processInfo.systemUptime, restart: restart)
    }

    private func cancelRoadElevationTask() {
        roadElevationTaskID = nil
        roadElevationTask?.cancel()
        roadElevationTask = nil
        roadElevation.cancelPending()
        roadElevationPolicy.cancelPending()
    }

    private func syncRoadElevationGeometry() {
        guard mode == .free else { return }
        let previous = roadElevation.revision
        roadElevation.replace(points: points.map {
            .init(lat: $0.latitude, lon: $0.longitude)
        }, distances: routeDistances)
        if previous != roadElevation.revision {
            cancelRoadElevationTask()
            routeGrade = nil
        }
    }

    private func resetRoadElevation() {
        cancelRoadElevationTask()
        roadElevation = RoadElevationWindowState()
        if mode == .free { routeGrade = nil }
    }

    /// Only the selected virtual route is sent, while actively riding in
    /// the foreground. Never send GPX/Health/video data or speculative exits.
    private func refreshRoadElevation() {
        guard mode == .free, fullscreen, running, scenePhase == .active,
              !routing, !roadRecoveryPending, roadElevationTask == nil else { return }
        selectRoadElevationProvider()
        let uptime = ProcessInfo.processInfo.systemUptime
        let position = flightRouteAlong
        guard roadElevationPolicy.canRequest(at: uptime),
              roadElevation.needsCoverage(at: position, uptime: uptime),
              let window = roadElevation.nextWindow(at: position, uptime: uptime) else { return }
        guard let reservation = roadElevationPolicy.reserve(at: uptime) else {
            roadElevation.fail(window)
            return
        }
        let endpoint = localValhallaEndpoint
        roadElevationTaskID = window.id
        roadElevationTask = Task { @MainActor in
            defer {
                if roadElevationTaskID == window.id {
                    roadElevation.fail(window)
                    roadElevationPolicy.cancelPending()
                    roadElevationTaskID = nil
                    roadElevationTask = nil
                }
            }
            do {
                let provider = try ValhallaRouteProvider(endpointString: endpoint)
                let data = try await provider.elevationData(for: window)
                guard !Task.isCancelled, roadElevationTaskID == window.id,
                      fullscreen, running, scenePhase == .active,
                      endpoint == localValhallaEndpoint,
                      roadElevationPolicy.isCurrent(reservation) else { return }
                let receivedAt = ProcessInfo.processInfo.systemUptime
                let outcome: RoadElevationProviderPolicy.Outcome
                switch roadElevation.installOutcome(data, for: window, uptime: receivedAt) {
                case .installed: outcome = .installed
                case .noCoverage: outcome = .noCoverage
                case .retryDeferred: outcome = .retryDeferred
                case .rejected: outcome = .failed(status: nil, retryAfter: nil)
                }
                roadElevationPolicy.finish(reservation, outcome: outcome, at: receivedAt)
            } catch {
                guard !Task.isCancelled, roadElevationTaskID == window.id,
                      endpoint == localValhallaEndpoint,
                      roadElevationPolicy.isCurrent(reservation) else { return }
                let failure = error as NSError
                let status = failure.domain == "BikeXercise.ElevationHTTP" ? failure.code : nil
                let retry = failure.userInfo["retryAfter"] as? Double
                roadElevationPolicy.finish(reservation, outcome: .failed(status: status, retryAfter: retry),
                                           at: ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    private func measuredGrade() -> Double? {
        guard points.indices.contains(index), routeDistances.count == points.count else { return nil }
        let center = flightRouteAlong
        if mode == .free {
            return IndoorGradeProfile.grade(at: center, observations: roadElevation.observations(at: center).map {
                .init(meters: $0.meters, elevation: $0.elevation)
            })
        }
        guard !physicsElevations.isEmpty else { return nil }
        // Search the local geometry instead of scanning the entire GPX.
        // Include enough support for interpolation at the 60 m window edges.
        var left = index
        var right = index
        while left > 0 && routeDistances[left] > center - 90 { left -= 1 }
        while right + 1 < points.count && routeDistances[right] < center + 90 { right += 1 }
        let observations = (left...right).map { i -> IndoorGradeProfile.Observation in
            let point = points[i]
            let elevation = physicsElevations[elevationKey(latitude: point.latitude, longitude: point.longitude)]
            return .init(meters: routeDistances[i], elevation: elevation)
        }
        return IndoorGradeProfile.grade(at: center, observations: observations)
    }

    private var indoorElevationSnapshot: IndoorElevationProfile.Snapshot? {
        let position = flightRouteAlong
        guard let total = routeDistances.last,
              let range = IndoorElevationProfile.visibleRange(position: position, total: total) else { return nil }
        let observations: [IndoorElevationProfile.Observation]
        if mode == .free {
            observations = roadElevation.observations(from: range.lowerBound, to: range.upperBound).map {
                .init(meters: $0.meters, elevation: $0.elevation)
            }
        } else {
            guard points.count == routeDistances.count, !points.isEmpty else { return nil }
            func lowerBound(_ value: Double) -> Int {
                var lower = 0, upper = routeDistances.count
                while lower < upper {
                    let middle = lower + (upper - lower) / 2
                    if routeDistances[middle] < value { lower = middle + 1 } else { upper = middle }
                }
                return lower
            }
            let first = max(0, lowerBound(range.lowerBound) - 1)
            let last = min(points.count - 1, lowerBound(range.upperBound) + 1)
            guard last >= first, last - first + 1 <= IndoorElevationProfile.maximumObservations else { return nil }
            observations = (first...last).map { i in
                let p = points[i]
                return .init(meters: routeDistances[i],
                    elevation: physicsElevations[elevationKey(latitude: p.latitude, longitude: p.longitude)])
            }
        }
        return IndoorElevationProfile.make(position: position, total: total, observations: observations)
    }

    private var indoorElevationPanel: some View {
        IndoorElevationProfileView(snapshot: indoorElevationSnapshot, source: mode == .free ? "DEM" : "Track")
    }

    private var activeDemoDrivetrain: IndoorDemoDrivetrain? {
        guard demo, let gearControl, let wheel = rideWheelCircumferenceMeters,
              wheel.isFinite, wheel > 0, gearControl.ratio.isFinite, gearControl.ratio > 0,
              (100...220).contains(demoMaximumModelCadenceRPM),
              (20...180).contains(demoStallTorqueNm) else { return nil }
        return IndoorDemoDrivetrain(wheelCircumferenceMeters: wheel, ratio: gearControl.ratio,
            stallTorqueNm: demoStallTorqueNm, maximumModelCadenceRPM: demoMaximumModelCadenceRPM)
    }

    private func advancePowerPhysics(now: Date, dt: Double) -> (meters: Double, grade: Double?) {
        guard fullscreen, running, scenePhase == .active else { return (0, nil) }
        guard !routing, !roadRecoveryPending else {
            suspendRoadTrainerLoad("Strecke wird geprüft")
            return (0, nil)
        }
        if mode == .free && !guided && points.count < 2 {
            suspendRoadTrainerLoad("Strecke wird geladen")
            powerPhysics.reset()
            return (0, nil)
        }
        if now.timeIntervalSince(lastPowerSample) >= 0.20 || lastPowerSample > now {
            lastPowerSample = now
            currentPowerWatts = demo ? demoWatts : sensors.recordingSnapshot(at: now).powerWatts.map(Double.init)
            refreshRoadElevation()
            routeGrade = measuredGrade()
        }
        powerPhysics.massKg = rideProfileMassKg ?? physicsMassKg
        powerPhysics.rollingCoefficient = physicsCrr
        powerPhysics.dragArea = physicsCdA
        // An unavailable power sensor is shown as missing, not as measured 0 W.
        // The bike safely coasts without applied power until a fresh sample arrives.
        let gradeUsed = routeGrade
        powerPhysics.step(watts: demo ? demoWatts : (currentPowerWatts ?? 0),
                          grade: gradeUsed ?? 0, seconds: dt, demoDrivetrain: activeDemoDrivetrain)
        // Only a usable motion frame renews the trainer target. Buffering,
        // seeks and route recovery cannot keep an old hill command alive.
        roadTrainerLastMotionUptime = ProcessInfo.processInfo.systemUptime
        updateRoadTrainerLoad()
        return (powerPhysics.lastTravelMeters, gradeUsed)
    }
    private var canStartRide: Bool {
        current != nil && !routing && !positionPicker.isLocating &&
            (mode != .video || player != nil) && (mode != .free || routeReady)
    }

    private var turnConfirmed: Bool {
        IndoorRouteCommitPolicy.isTurnConfirmed(hasRequest: pendingTurn != nil,
            completionDistance: turnCompletionDistance, completionIndex: turnCompletionIndex)
    }

    private var turnChoiceLabel: String? {
        guard pendingTurn != nil else { return nil }
        if turnConfirmed {
            if let distance = activeTurnDistance {
                return "OSM bestätigt · \(Int(max(0, distance - flightRouteAlong).rounded())) m"
            }
            return "OSM bestätigt"
        }
        if let selectedTurnID,
           let selected = nearbyTurns.first(where: { $0.id == selectedTurnID }) {
            return "OSM-Abbiegung wird übernommen · \(Int(max(0, selected.branch.distanceAhead).rounded())) m"
        }
        return "OSM-Abbiegung wird gesucht"
    }

    var body: some View {
        GeometryReader { viewport in
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                if mode == .free { addressSetup }
                if points.count > 1 || (mode == .free && freeCoordinate != nil) { routePreview }
                if mode != .video, let p = riderPosition ?? current {
                    roadNetworkStatus(at: p, showCounts: false)
                }
                if let recordedVideo {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Deine aufgezeichnete Fahrt", systemImage: "video.fill")
                            .font(.headline).foregroundStyle(.orange)
                        Text(recordedVideo.entry.startedAt, format: .dateTime.day().month(.wide).year())
                        if let course = realVideoCourse {
                            Text(String(format: "%.2f km gefilmte Strecke", course.distanceMeters / 1000))
                                .font(.headline.monospacedDigit())
                            Text("Videotempo folgt deinem gefahrenen Tempo.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if routeError && !routing {
                            Button("Erneut laden") { Task { await loadRecordedVideo(recordedVideo) } }
                                .buttonStyle(RideGlassButtonStyle())
                        }
                    }
                } else if mode != .free {
                    Button { importer = true } label: { Label("GPX auswählen", systemImage: "doc.badge.plus") }
                    if mode == .video { Button { videoImporter = true } label: { Label("Video auswählen", systemImage: "film") } }
                }
                if mode != .free, ghost.snapshot != nil {
                    GhostComparisonPanel(controller: ghost)
                }
                if mode != .video {
                    Picker("Darstellung", selection: $visualMode) {
                        ForEach(VisualMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu)
                }
                HStack {
                    Text("Indoor-Fahrt")
                    Spacer()
                    ProFeatureBadge(feature: indoorProFeature)
                }
                Toggle("Demomodus (ohne Trainer)", isOn: Binding(
                    get: { demo }, set: { requestIndoorDemo($0) }
                ))
                if !proAccess.hasPro {
                    Text(mode == .free
                        ? "Free · Freie Indoor-Demo aktiv. Echte Sensorfahrt und Trainersteuerung sind Pro-Funktionen."
                        : "Free · Diese Indoor-Nachfahrt ist nur für Pro. Die freie Demo findest du unter Freie Fahrt.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if trainerConnectedForRide {
                    Text("Trainer verbunden · Demo aus")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if demo {
                    HStack {
                        Button { changeRidePower(by: -25) } label: { Image(systemName: "minus.circle").font(.title2) }
                        Spacer()
                        Text("\(Int(demoWatts.rounded())) W").font(.headline.monospacedDigit())
                        Spacer()
                        Button { changeRidePower(by: 25) } label: { Image(systemName: "plus.circle").font(.title2) }
                    }.buttonStyle(.plain)
                    Slider(value: $demoWatts, in: 0...1000, step: 25)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Leistung und Messwerte kommen von deinen Sensoren.")
                        Text(sensors.trainerDeviceID == nil
                             ? "Trainer noch nicht für die Steuerung verbunden. Beim Start wird auf die Verbindung gewartet."
                             : "Trainer: " + (sensors.trainerName ?? "FTMS-Trainer"))
                        Text("Fehlende Messwerte werden als fehlend angezeigt. Das Tempo auf der Karte wird aus deiner gemessenen Leistung berechnet.")
                    }.font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup("Fahrphysik") {
                    VStack(alignment: .leading) {
                        if let mass = rideProfileMassKg {
                            Text(String(format: "Gesamtgewicht aus deinen Profilen: %.1f kg", mass))
                            Text(rideProfileMassNote).font(.caption)
                        } else {
                            Text("Fahrergewicht im Profil nicht verfügbar.")
                            Text(String(format: "Virtuelle Fahrphysik: %.0f kg Modellgewicht, kein gemessener Körperwert.", physicsMassKg))
                                .font(.caption).foregroundStyle(.secondary)
                            if demo { Slider(value: $physicsMassKg, in: 35...250, step: 1) }
                        }
                        Text(String(format: "Rollwiderstand im Fahrmodell: %.3f", physicsCrr))
                        Slider(value: $physicsCrr, in: 0.002...0.020, step: 0.001)
                        Text(String(format: "Luftwiderstandsfläche im Fahrmodell: %.2f m²", physicsCdA))
                        Slider(value: $physicsCdA, in: 0.20...0.80, step: 0.01)
                        Text(String(format: "Antriebswirkungsgrad im Fahrmodell: %.0f %%",
                                           IndoorEfficiencySetting.resolved(physicsEfficiency) * 100))
                        Slider(value: Binding(
                            get: { IndoorEfficiencySetting.resolved(physicsEfficiency) },
                            set: { physicsEfficiency = IndoorEfficiencySetting.resolved($0) }
                        ), in: IndoorEfficiencySetting.range, step: 0.01)
                            .disabled(running)
                        Text("Modellannahme: standardmäßig 96 %. Der Faktor beschreibt Antriebsverluste und gilt ab dem nächsten Fahrtstart für die virtuelle Bewegung und die berechnete Trainerlast. Die gemessenen Watt bleiben unverändert.")
                            .font(.caption).foregroundStyle(.secondary)
                        if !IndoorEfficiencySetting.isValid(physicsEfficiency) {
                            Text("Der gespeicherte Wirkungsgrad ist ungültig. Beim Start werden 96 % übernommen.")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if demo {
                            Text("Demo-Antrieb (Modell, keine Messung)").font(.subheadline.bold())
                            Text(String(format: "Maximale Modellkadenz: %.0f rpm", demoMaximumModelCadenceRPM))
                            Slider(value: $demoMaximumModelCadenceRPM, in: 100...220, step: 5)
                                .disabled(running)
                            Text(String(format: "Modell-Anfahrmoment: %.0f Nm", demoStallTorqueNm))
                            Slider(value: $demoStallTorqueNm, in: 20...180, step: 5)
                                .disabled(running)
                            Text("Nur im Demomodus. Anfahrmoment und lineare Kadenzgrenze sind veränderbare Modellannahmen, keine gemessenen Leistungsgrenzen. Die Wattvorgabe bestimmt auch das Anfahrmoment. Unterhalb 60 rpm (bzw. der halben Modell-Maximalkadenz, falls kleiner) ist die Leistung anfahrbedingt reduziert. Die Modellleistung kann geringer als die Wattvorgabe sein. Im Freilauf bleibt die Geschwindigkeit dynamisch. Ohne bekannten Radumfang bleibt das Basismodell aktiv.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Die virtuelle Fahrbewegung nutzt ein Fahrmodell. Ohne Höhenprofil wird die Ebene simuliert.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if routing {
                    HStack { ProgressView(); Text(message.isEmpty ? "Route wird berechnet …" : message) }
                        .font(.subheadline)
                } else if !message.isEmpty {
                    Label(message, systemImage: routeError ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(routeError ? Color.orange : Color.secondary)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                if mode == .free {
                    Text("Streckenhöhen: Geländemodell des gewählten OSM-Routingservers, nur für die aktive virtuelle Strecke.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Button {
                    let requestedRealRide = !demo
                    reconcileIndoorAccess()
                    guard ProAccessPolicy.canRunIndoor(freeRide: mode == .free, demo: demo,
                        state: proAccess.refresh()) else {
                        showingProHint = true
                        return
                    }
                    if requestedRealRide && demo {
                        showingProHint = true
                        return
                    }
                    addressFocus = nil
                    cancelStartPreparation()
                    if mode == .free {
                        cancelRoadElevationTask()
                        selectRoadElevationProvider(restart: true)
                        syncRoadElevationGeometry()
                    }
                    if let course = realVideoCourse { prepareRealVideoStart(course) }
                    ghost.startIndoor(restart: accumulated < 1)
                    let rider = try? RiderProfileStore.load()
                    let bike = try? BikeProfileStore.load()
                    configureGearSelection(bike?.activeProfile?.effectiveGearing ?? .standard)
                    rideWheelCircumferenceMeters = bike?.activeProfile?.wheelCircumferenceMeters
                    updateRideProfileMass(rider: rider, bike: bike)
                    physicsEfficiency = powerPhysics.configureEfficiency(physicsEfficiency)
                    powerPhysics.reset()
                    lastPowerSample = .distantPast
                    currentPowerWatts = sensors.recordingSnapshot(at: Date()).powerWatts.map(Double.init)
                    // A late first BLE packet must not turn a deliberately
                    // selected sensor ride into a permanent demo session.
                    if !demo { beginRealLibraryTrainingIfNeeded() }
                    running = true
                    fullscreen = true
                    updateGhostComparison()
                    libraryTraining.recordGhost(ghost.trainingObservation)
                    if !demo {
                        // The explicit ride action also covers initial trainer
                        // selection and late telemetry. Stop/disconnect still
                        // cancel this one-shot request permanently.
                        roadTrainerStartIntent.request(selectedTrainer: sensors.trainerDeviceID)
                    }
                    if let p = riderPosition ?? current {
                        refreshRoadNetwork(at: p)
                        if mode == .free && !guided && points.isEmpty {
                            if !placeOnInitialRoad(at: p) { extendRoad(from: p) }
                        } else { requestPanorama(p) }
                    }
                } label: {
                    Label(replayLocked ? (mode == .video ? "Video nachfahren" : "Strecke nachfahren") :
                          (!demo ? "Fahrt mit Trainer starten" : "Demofahrt starten"),
                          systemImage: "play.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(replayLocked ? Color.green.opacity(0.55) : Color.primary)
                }.buttonStyle(RideGlassButtonStyle())
                    .overlay(alignment: .trailing) {
                        if replayLocked { ProFeatureBadge(feature: indoorProFeature).padding(.trailing, 10) }
                    }
                    .overlay { RideStartBorderPulse(active: canStartRide && !fullscreen && !replayLocked) }
                    .disabled(!canStartRide)
            }
            .frame(width: max(0, viewport.size.width - 32), alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }.scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(mode.rawValue)
        .fullScreenCover(isPresented: $fullscreen, onDismiss: {
            endRoadTrainerControl("Fahrtansicht geschlossen")
            cancelGearInputs()
            gearHUD = nil
            cancelRoadElevationTask()
            running = false
            powerHUDWatts = nil
            // A late seek callback from the dismissed ride must not update
            // the next ride or its completion message.
            videoSeekGeneration = UUID()
            videoSeekInFlight = false
            player?.currentItem?.cancelPendingSeeks()
            player?.pause()
            finishLibraryTraining()
        }) {
            fullscreenRide.popover(isPresented: $showingProHint) { indoorProHint }
        }
        .popover(isPresented: Binding(
            get: { showingProHint && !fullscreen },
            set: { showingProHint = $0 }
        )) { indoorProHint }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.xml, .data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                try loadIndoorRoute(url)
            } catch { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $videoImporter, allowedContentTypes: [.movie]) { result in
            do {
                let url = try result.get()
                releaseVideoAccess()
                let access = url.startAccessingSecurityScopedResource()
                guard access || FileManager.default.isReadableFile(atPath: url.path) else {
                    throw RideVideoPlaybackControllerError.fileAccessDenied
                }
                holdsVideoAccess = access
                videoURL = url
                player = AVPlayer(url: url)
                message = "Video geladen. Vorläufige Wiedergabe mit Referenztempo 20 km/h."
            } catch { message = error.localizedDescription }
        }
        .onAppear {
            reconcileIndoorAccess()
            if !fullscreen, !running { refreshRideProfileMass() }
            if !initialRouteLoaded, let snapshot = initialRouteSnapshot {
                initialRouteLoaded = true
                activeReplaySnapshot = snapshot
                installIndoorRoute(snapshot.document)
                prepareGhost(snapshot)
            } else if let initialRouteURL, !initialRouteLoaded {
                initialRouteLoaded = true
                do { try loadIndoorRoute(initialRouteURL, source: libraryRouteID.flatMap { GhostReplayLoader.source(recordID: $0) }) }
                catch { message = error.localizedDescription; routeError = true }
            }
            prepareAutomaticFreeStart()
        }
        .task {
            if let recordedVideo, player == nil && !routing {
                await loadRecordedVideo(recordedVideo)
            }
        }
        .onReceive(tick) { _ in
            let now = Date()
            if fullscreen, running, scenePhase == .active,
               let step = gearControl?.poll(at: ProcessInfo.processInfo.systemUptime) {
                showGearFeedback(step)
            }
            advance(now: now)
            updateGhostComparison(now: now)
            consumeRoadTrainerStartIntent()
            recordLibraryTraining(now: now)
        }
        .onChange(of: localValhallaEndpoint) { _, _ in
            resetRoadElevation()
            selectRoadElevationProvider(restart: true)
            syncRoadElevationGeometry()
        }
        .onChange(of: scenePhase) { _, phase in
            updateGhostComparison()
            guard phase == .active else {
                if phase == .background { cancelStartPreparation() }
                endRoadTrainerControl("App nicht im Vordergrund")
                cancelRoadElevationTask()
                cancelGearInputs()
                return
            }
            reconcileIndoorAccess()
            // A scene transition resets presentation, never the active ride.
            if !fullscreen, !running { refreshRideProfileMass() }
            prepareAutomaticFreeStart()
            lastTickUptime = ProcessInfo.processInfo.systemUptime
            if fullscreen, mode != .video {
                cameraHeading = nil
                cameraAngularVelocity = 0
                cameraLastUpdate = nil
                smoothedCameraCenter = nil
                smoothedZoom = IndoorResumePolicy.cameraDistance(chaseDistance * 4)
                if let p = riderPosition ?? current { updateCamera(p) }
                cameraResumeRevision &+= 1
            }
        }
        .onReceive(sensors.indoorClickInputs) { input in
            handleIndoorClick(input)
        }
        .onReceive(sensors.indoorClickInvalidations) { _ in cancelGearInputs() }
        .onChange(of: sensors.trainerDeviceID) { previous, current in
            reconcileIndoorAccess()
            // The explicit start action may already have read the initial
            // selection before SwiftUI delivers this callback. Do not stop
            // the very session that the hub has just accepted for that ID.
            if previous == nil, current != nil, sensors.trainerDeviceID == current,
               let session = roadTrainerSession, sensors.roadTrainerSession == session {
                return
            }
            if roadTrainerSession == nil,
               roadTrainerStartIntent.preserveOnTrainerChange(from: previous, to: current) {
                return
            }
            endRoadTrainerControl("Trainer gewechselt oder getrennt")
            cancelGearInputs()
        }
        .onChange(of: sensors.trainerTransportReady) { wasReady, isReady in
            reconcileIndoorAccess()
            if wasReady, !isReady {
                endRoadTrainerControl("Trainerverbindung unterbrochen")
                cancelGearInputs()
            }
        }
        .onChange(of: trainerConnectedForRide) { _, _ in reconcileIndoorAccess() }
        .onChange(of: proAccess.state) { _, _ in reconcileIndoorAccess() }
        .onChange(of: sensors.roadTrainerSession) { _, session in
            if roadTrainerSession != nil && session != roadTrainerSession {
                roadTrainerSession = nil
                roadTrainerLastMotionUptime = nil
            }
        }
        .onChange(of: running) { _, active in
            updateGhostComparison()
            if !active {
                endRoadTrainerControl("Fahrt pausiert oder beendet")
                cancelGearInputs()
            }
        }
        .onChange(of: demo) { _, _ in
            endRoadTrainerControl("Fahrtmodus gewechselt")
            cancelGearInputs()
            powerHUDWatts = nil
            gearHUD = nil
        }
        .onChange(of: gearDragActive) { _, active in
            if !active { releaseGearDrag() }
        }
        .onChange(of: visualMode) { _, _ in
            resetPanoramaBuffer()
            if let p = riderPosition ?? current { updateCamera(p); requestPanorama(p) }
        }
        .onDisappear {
            cancelStartPreparation()
            routeQueryDebounce?.cancel()
            if !fullscreen {
                ghostLoadTask?.cancel(); ghostLoadTask = nil
                ghost.cancelLoading()
                updateGhostComparison()
                endRoadTrainerControl("Fahrt verlassen")
                cancelGearInputs()
                finishLibraryTraining()
                stopLocalRoadTasks()
                running = false
                resetPanoramaBuffer()
                releaseVideoAccess()
            }
        }
    }

    private var indoorProFeature: ProFeature {
        mode == .video ? .realVideo : (mode == .route ? .routeReplay : .indoorTraining)
    }

    private var replayLocked: Bool { mode != .free && !proAccess.hasPro }

    private var trainerConnectedForRide: Bool {
        guard let id = sensors.trainerDeviceID else { return false }
        return sensors.devices.contains { $0.id == id && $0.isConnected }
    }

    private var indoorProHint: some View {
        Text("Diese Funktion ist nur für Pro.")
            .font(.callout).padding()
            .presentationCompactAdaptation(.popover)
    }

    private func requestIndoorDemo(_ requestedDemo: Bool) {
        let state = proAccess.refresh()
        if !requestedDemo && !state.hasPro { showingProHint = true }
        let resolved = ProAccessPolicy.usesIndoorDemo(requestedDemo: requestedDemo,
            state: state, trainerConnected: trainerConnectedForRide)
        if !ProAccessPolicy.canRunIndoor(freeRide: mode == .free, demo: resolved, state: state) {
            showingProHint = true
        }
        applyIndoorDemo(resolved)
    }

    private func reconcileIndoorAccess() {
        let state = proAccess.refresh()
        let resolved = ProAccessPolicy.usesIndoorDemo(requestedDemo: demo,
            state: state, trainerConnected: trainerConnectedForRide)
        if !ProAccessPolicy.canRunIndoor(freeRide: mode == .free, demo: resolved, state: state) {
            if running || libraryTraining.session != nil || roadTrainerStartIntent.isPending || roadTrainerSession != nil {
                endRoadTrainerControl("Pro-Zugang für Nachfahrt beendet")
                cancelGearInputs()
                finishLibraryTraining()
                running = false
                player?.pause()
                powerPhysics.reset()
                currentPowerWatts = nil
                lastPowerSample = .distantPast
                powerHUDWatts = nil
                showingProHint = true
                message = "Diese Nachfahrt ist nur für Pro. Die freie Indoor-Demo bleibt verfügbar."
            }
            applyIndoorDemo(resolved)
            return
        }
        if resolved && !demo {
            showingProHint = true
            message = "Pro-Zugang beendet. Echte Fahrt angehalten; Indoor-Demo bleibt verfügbar."
        }
        applyIndoorDemo(resolved)
    }

    private func applyIndoorDemo(_ value: Bool) {
        guard value != demo else { return }
        // A mode change ends the preceding real recording before changing its
        // meaning. It never silently relabels measured history as a demo.
        endRoadTrainerControl("Fahrtmodus gewechselt")
        cancelGearInputs()
        finishLibraryTraining()
        running = false
        player?.pause()
        powerPhysics.reset()
        currentPowerWatts = nil
        lastPowerSample = .distantPast
        powerHUDWatts = nil
        demo = value
    }

    private func beginRealLibraryTrainingIfNeeded() {
        guard !demo, proAccess.allows(indoorProFeature), libraryTraining.session == nil else { return }
        trainingDistanceOrigin = accumulated
        trainingLastTick = ProcessInfo.processInfo.systemUptime
        libraryTraining.begin(routeID: activeLibraryRouteID ?? recordedVideo.map { "local-" + $0.entry.rideID.uuidString },
            title: mode.rawValue, mode: mode == .video ? "Video" : "Indoor",
            ghostRoute: accumulated < 1 ? ghost.trainingRoute : nil)
    }

    private func recordLibraryTraining(now: Date) {
        guard fullscreen, libraryTraining.session != nil else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard uptime - trainingLastTick >= 1 else { return }
        trainingLastTick = uptime
        if demo || !proAccess.allows(indoorProFeature) {
            finishLibraryTraining()
            return
        }
        do {
            let sample = sensors.recordingSnapshot(at: now)
            libraryTraining.recordGhost(ghost.trainingObservation)
            try libraryTraining.tick(active: running && !routing,
                distance: max(0, accumulated - trainingDistanceOrigin), speed: speed,
                heartRate: sample.heartRateBpm.map(Double.init),
                cadence: sample.cadenceRpm.map(Double.init), power: sample.powerWatts.map(Double.init), now: now)
        } catch { message = "Training konnte nicht gespeichert werden: " + error.localizedDescription }
    }

    private func finishLibraryTraining() {
        updateGhostComparison()
        libraryTraining.recordGhost(ghost.trainingObservation)
        let finished = message == "Ziel erreicht" || message == "Streckenende" ||
            (mode == .video && accumulated >= (realVideoCourse?.distanceMeters ?? .infinity))
        do {
            try libraryTraining.finish(distance: max(0, accumulated - trainingDistanceOrigin), completed: finished)
        } catch { message = "Training konnte nicht gespeichert werden: " + error.localizedDescription }
    }

    private func releaseVideoAccess() {
        videoSeekGeneration = UUID()
        videoSeekInFlight = false
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if holdsVideoAccess, let videoURL { videoURL.stopAccessingSecurityScopedResource() }
        holdsVideoAccess = false
        videoURL = nil
    }

    /// The stored ride ID, GPX timestamps and video alignment are the
    /// authoritative pairing. Never ask the user to select those files again.
    @MainActor private func loadRecordedVideo(_ selection: RecordedVideoTrainingSelection) async {
        guard !routing else { return }
        routing = true
        routeError = false
        message = "Gespeicherte Videofahrt wird geladen …"
        defer { routing = false }
        releaseVideoAccess()
        realVideoCourse = nil
        points = []
        do {
            guard let gpx = RideArchiveStore.gpxURL(for: selection.entry),
                  FileManager.default.isReadableFile(atPath: gpx.path) else {
                throw RideVideoPlaybackControllerError.missingFile
            }
            let url = try selection.resolveVideoURL()
            let access = url.startAccessingSecurityScopedResource()
            guard access || FileManager.default.isReadableFile(atPath: url.path) else {
                throw RideVideoPlaybackControllerError.fileAccessDenied
            }
            holdsVideoAccess = access
            videoURL = url
            if (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            }
            let asset = AVURLAsset(url: url)
            let duration = CMTimeGetSeconds(try await asset.load(.duration))
            guard !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                throw CameraVideoInspectorError.noVideoTrack
            }
            let start = selection.entry.startedAt
            let snapshot = try await Task.detached(priority: .utility) {
                try GhostReplayLoader.fileSnapshot(url: gpx, source: .local(selection.entry.rideID))
            }.value
            let document = snapshot.document
            installPhysicsElevations(document.primaryRoutePoints)
            let timeline = try await Task.detached(priority: .utility) {
                try RideVideoPlaybackTimeline.make(from: document, rideStartedAt: start)
            }.value
            try Task.checkCancellation()
            let course = try RealVideoDistanceCourse(timeline: timeline, scale: selection.scale,
                offset: selection.offset, duration: duration)
            stopLocalRoadTasks()
            resetPanoramaBuffer()
            points = course.knots.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            routeDistances = course.knots.map(\.meters)
            realVideoCourse = course
            originalGuidedPath = points
            originalProgressIndex = 0
            index = 0; carry = 0; accumulated = 0; running = false
            traveledLine = []; lastLineIndex = -1; riderPosition = points.first
            if points.count > 1 { heading = bearing(points[0], points[1]) }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            fitPreview()
            activeReplaySnapshot = snapshot
            prepareGhost(snapshot)
            message = course.hasGPSGaps ?
                "Video und GPX verbunden. GPS-Zeitlücken werden näherungsweise interpoliert." :
                "Video und GPS-Strecke automatisch geladen."
        } catch {
            releaseVideoAccess()
            realVideoCourse = nil; points = []; routeDistances = []; riderPosition = nil
            routeError = true
            message = "Videofahrt konnte nicht geladen werden: " + error.localizedDescription
        }
    }

    private func prepareRealVideoStart(_ course: RealVideoDistanceCourse) {
        accumulated = 0; index = 0; carry = 0
        traveledLine = []; lastLineIndex = -1
        riderPosition = points.first
        if points.count > 1 { heading = bearing(points[0], points[1]) }
        routeError = false
        lastTickUptime = nil
        lastVideoSync = .distantPast
        seekRealVideo(to: course.position(atMeters: 0).videoSeconds)
    }

    private func seekRealVideo(to seconds: Double, terminal: Bool = false) {
        guard let player, seconds.isFinite, seconds >= 0 else { return }
        suspendRoadTrainerLoad("Videoposition wird abgeglichen")
        let generation = UUID()
        videoSeekGeneration = generation
        videoSeekInFlight = true
        player.pause()
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            DispatchQueue.main.async {
                guard videoSeekGeneration == generation else { return }
                videoSeekInFlight = false
                lastTickUptime = ProcessInfo.processInfo.systemUptime
                if !finished {
                    running = false
                    routeError = true
                    message = terminal ? "Streckenende erreicht – Zielbild nicht verfügbar." : "Videoposition nicht verfügbar. Fahrt erneut starten."
                }
            }
        }
    }

    /// Both video paths must validate playback before advancing virtual physics.
    /// A pure buffer wait must be allowed to resolve without pausing the player.
    private func canAdvanceVideo(_ player: AVPlayer) -> Bool {
        if player.currentItem?.status == .failed {
            running = false
            powerPhysics.reset()
            player.pause()
            routeError = true
            message = player.currentItem?.error?.localizedDescription ?? "Video konnte nicht abgespielt werden."
            return false
        }
        let active = fullscreen && running && !routing && !roadRecoveryPending
        let ready = player.currentItem?.status == .readyToPlay
        let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        guard IndoorVideoMotionPolicy.canIntegrate(active: active, ready: ready,
                seeking: videoSeekInFlight, waiting: waiting) else {
            suspendRoadTrainerLoad("Videowiedergabe wartet")
            if !active || !ready || videoSeekInFlight {
                if player.rate != 0 { player.pause() }
            }
            return false
        }
        return true
    }

    /// The trainer drives distance; a bounded playback rate and occasional
    /// correction drive the video to the time recorded for that distance.
    /// The caller has already checked playback readiness and buffering.
    private func advanceRealVideo(course: RealVideoDistanceCourse, now: Date, dt: Double) {
        guard fullscreen, let player else { return }
        let travel = advancePowerPhysics(now: now, dt: dt)
        guard travel.meters > 0 else {
            if speed <= 0, player.rate != 0 { player.pause() }
            return
        }
        guard let distance = IndoorVideoMotionPolicy.nextDistance(current: accumulated,
                integratedMeters: travel.meters, courseEnd: course.distanceMeters) else {
            running = false
            powerPhysics.reset()
            player.pause()
            routeError = true
            message = "Videostrecke nicht verfügbar."
            return
        }
        let position = course.position(atMeters: distance)
        let target = position.videoSeconds
        accumulated = distance
        index = position.index
        carry = max(0, distance - course.knots[index].meters)
        if index+1 < points.count {
            let a = points[index], b = points[index+1]
            let f = position.fraction
            riderPosition = CLLocationCoordinate2D(latitude: a.latitude+(b.latitude-a.latitude)*f,
                longitude: a.longitude+(b.longitude-a.longitude)*f)
            if meterDistance(a,b) > 0.5 { heading = bearing(a,b) }
        } else { riderPosition = points.last }
        if index != lastLineIndex {
            traveledLine = Array(points.prefix(index+1).suffix(250))
            lastLineIndex = index
        }
        if distance >= course.distanceMeters {
            running = false
            powerPhysics.reset()
            player.pause()
            message = "Gefilmtes Streckenende erreicht"
            // The final course position is authoritative even when playback
            // was within the ordinary drift tolerance on the preceding tick.
            if let endpoint = IndoorVideoMotionPolicy.terminalSeekTarget(
                    courseSeconds: target, mediaDuration: player.currentItem?.duration.seconds ?? .nan) {
                seekRealVideo(to: endpoint, terminal: true)
            } else {
                routeError = true
                message = "Streckenende erreicht – Zielbild nicht verfügbar."
            }
            return
        }
        // Keep the last positive braking distance even when the final speed is zero.
        guard speed > 0 else { player.pause(); return }
        guard now.timeIntervalSince(lastVideoSync) >= 0.20 || player.rate == 0 else { return }
        lastVideoSync = now
        let actual = player.currentTime().seconds
        if actual.isFinite, abs(target-actual) > 1.0 {
            seekRealVideo(to: target)
            return
        }
        let rate = RealVideoDistanceCourse.playbackRate(trainerMetersPerSecond: speed / 3.6,
            referenceMetersPerSecond: position.referenceMetersPerSecond)
        let error = actual.isFinite ? target-actual : 0
        let adjusted = min(4, max(0.05, rate + error * 0.25))
        if abs(Double(player.rate)-adjusted) > 0.025 { player.rate = Float(adjusted) }
    }

    private func loadIndoorRoute(_ url: URL, source: SelectedRideReplaySource? = nil) throws {
        let snapshot = try GhostReplayLoader.fileSnapshot(url: url, source: source)
        activeReplaySnapshot = nil
        installIndoorRoute(snapshot.document)
        prepareGhost(snapshot)
    }

    private func installIndoorRoute(_ doc: GPXDocument) {
        installPhysicsElevations(doc.primaryRoutePoints)
        stopLocalRoadTasks()
        points = doc.primaryRoutePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        originalGuidedPath = points; originalProgressIndex = 0; detourHistory = []
        traveledRoadHistory = []
        index = 0; carry = 0; accumulated = 0; running = false; lastPanoramaIndex = -100; message = ""; routeError = false; riderPosition = nil
        resetRoutePanoramas(base: 0)
        cameraHeading = nil; cameraAngularVelocity = 0; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil; traveledLine = []; lastLineIndex = -1
        if points.count > 1 { heading = bearing(points[0], points[1]) }
        if let p = current { updateCamera(p); fitPreview(); requestPanorama(p); refreshRoadNetwork(at: p, allowBeforeStart: true) }
    }

    private func prepareGhost(_ snapshot: SelectedRideReplaySnapshot) {
        ghostLoadTask?.cancel()
        let training = initialRouteSnapshot?.source == snapshot.source &&
            initialRouteSnapshot?.revisionSHA256 == snapshot.revisionSHA256 ? originalTraining : nil
        ghostLoadTask = Task { @MainActor in
            await ghost.load(snapshot: snapshot, originalTraining: training)
            guard !Task.isCancelled else { return }
            if mode == .video, let course = realVideoCourse {
                ghost.validateVideoCoverage(start: points.first, end: points.last, distance: course.distanceMeters)
            }
        }
    }

    private func updateGhostComparison(now: Date = Date()) {
        guard mode != .free else { return }
        guard ProAccessPolicy.canRunIndoor(freeRide: false, demo: demo, state: proAccess.state) else {
            ghost.suspendIndoor(reason: "Indoor-Nachfahrt ist nur für Pro.")
            return
        }
        let finished = mode == .video
            ? accumulated >= (realVideoCourse?.distanceMeters ?? .infinity)
            : (!running && (message == "Ziel erreicht" || message == "Streckenende"))
        let videoReady = mode != .video || (player?.currentItem?.status == .readyToPlay &&
            player?.timeControlStatus != .waitingToPlayAtSpecifiedRate && !videoSeekInFlight)
        ghost.updateIndoor(coordinate: riderPosition ?? current, heading: heading,
            running: fullscreen && running && scenePhase == .active && !routing && videoReady,
            finished: finished, now: now)
    }
    private var addressSetup: some View {
        VStack(alignment: .leading, spacing: 12) {
            addressEntry(.start)
            Toggle("Zielfahrt", isOn: $guided)
                .onChange(of: guided) { _, _ in
                    if !startPreparation.ownsInput(startPreparationInput) {
                        cancelStartPreparation(); invalidateRoute()
                    }
                }
            if guided { addressEntry(.end) }
            Button {
                routeQueryDebounce?.cancel()
                _ = splitRouteQuery(query)
                addressFocus = nil
                prepareStartRoute()
            } label: {
                HStack {
                    if routing || freeStartAwaitingRoad != nil { ProgressView().tint(.black) }
                    else { Image(systemName: guided ? "point.topleft.down.to.point.bottomright.curvepath" : "location.magnifyingglass") }
                    Text(routing || freeStartAwaitingRoad != nil ? "Wird berechnet …" :
                        (guided ? "Route berechnen" : "Streckenstart vorbereiten"))
                }.font(.headline).frame(maxWidth: .infinity, minHeight: 46)
            }.buttonStyle(RideGlassButtonStyle())
                .disabled(routing || freeStartAwaitingRoad != nil || positionPicker.isLocating || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          (guided && destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }.disabled(routing)
    }
    private func addressEntry(_ field: AddressField) -> some View {
        let start = field == .start
        let text = start ? $query : $destinationQuery
        let search = start ? startSearch : endSearch
        return VStack(alignment: .leading, spacing: 6) {
            Label(start ? "Start" : "Ziel", systemImage: start ? "circle.fill" : "flag.checkered")
                .font(.caption.bold()).foregroundStyle(start ? Color.green : Color.orange)
            HStack(spacing: 8) {
                SelectAllAddressField(
                text: text,
                placeholder: start ? "Ort, Straße, Hausnummer" : "Zieladresse",
                focused: Binding(
                    get: { addressFocus == field },
                    set: { value in
                        if value { addressFocus = field }
                        else if addressFocus == field { addressFocus = nil }
                    }
                ),
                returnKey: start && guided ? .next : .search,
                onSubmit: {
                    if start {
                        routeQueryDebounce?.cancel()
                        if splitRouteQuery(query) { prepareStartRoute(); return }
                    }
                    if start && guided { addressFocus = .end }
                    else { addressFocus = nil; prepareStartRoute() }
                }
            )
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 40)
                .clipped()
                .padding(.horizontal, 10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                Button {
                    pickCurrentPosition(for: field)
                } label: {
                    if positionPicker.isLocating {
                        ProgressView().frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "scope")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.blue)
                            .frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(RideHapticPlainButtonStyle())
                .disabled(positionPicker.isLocating || routing)
                .accessibilityLabel(start ? "Aktuelle GPS-Position als Start übernehmen" : "Aktuelle GPS-Position als Ziel übernehmen")
            }
                .onChange(of: text.wrappedValue) { _, value in
                    // A final dictation/UITextField callback can arrive while
                    // routing is disabled. Only our exact input snapshot may
                    // bypass invalidation; genuine edits cancel the old work.
                    if startPreparation.ownsInput(startPreparationInput) { return }
                    let coordinate = start ? selectedStartCoordinate : selectedEndCoordinate
                    if coordinate != nil && value == currentPositionLabel { return }
                    cancelStartPreparation()
                    if start { selectedStartCoordinate = nil } else { selectedEndCoordinate = nil }
                    let chosen = start ? selectedStart : selectedEnd
                    if let chosen, value == IndoorAddressSearch.label(chosen) { return }
                    if start {
                        routeQueryDebounce?.cancel()
                        if routeQueryParts(value) != nil {
                            startSearch.clear()
                            selectedStart = nil
                            invalidateRoute()
                            routeQueryDebounce = Task { @MainActor in
                                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                                catch { return }
                                guard !Task.isCancelled, query == value, addressFocus == .start else { return }
                                if splitRouteQuery(value) { prepareStartRoute() }
                            }
                            return
                        }
                        // A separator without a destination is still unfinished dictation.
                        if value.range(of: #"\s+nach\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                            startSearch.clear()
                            selectedStart = nil
                            invalidateRoute()
                            return
                        }
                    }
                    if start { selectedStart = nil } else { selectedEnd = nil }
                    invalidateRoute()
                    if addressFocus == field { search.update(value) }
                }
            if addressFocus == field {
                if search.loading {
                    HStack { ProgressView(); Text("Adressen werden gesucht …") }.font(.caption)
                }
                ForEach(Array(search.results.prefix(5).enumerated()), id: \.offset) { _, suggestion in
                    Button {
                        cancelStartPreparation()
                        invalidateRoute()
                        if start {
                            selectedStartCoordinate = nil
                            selectedStart = suggestion
                        } else {
                            selectedEndCoordinate = nil
                            selectedEnd = suggestion
                        }
                        text.wrappedValue = IndoorAddressSearch.label(suggestion)
                        search.clear()
                        addressFocus = start && guided ? .end : nil
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "mappin.circle.fill").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(suggestion.title).font(.subheadline.bold()).foregroundStyle(.primary)
                                if !suggestion.subtitle.isEmpty {
                                    Text(suggestion.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(RideHapticPlainButtonStyle())
                }
                if let error = search.error { Text(error).font(.caption).foregroundStyle(.orange) }
            }
        }
    }
    private func pickCurrentPosition(for field: AddressField) {
        guard mode == .free, !running, !fullscreen else { return }
        cancelStartPreparation()
        guard let ticket = startPreparation.begin(input: startPreparationInput,
            freeMode: mode == .free, rideActive: running || fullscreen) else { return }
        requestStartPosition(for: field, ticket: ticket)
    }

    private var startPreparationInput: IndoorStartPreparationPolicy.Input {
        .init(start: query, destination: destinationQuery, guided: guided,
            startLatitude: selectedStartCoordinate?.latitude,
            startLongitude: selectedStartCoordinate?.longitude,
            destinationLatitude: selectedEndCoordinate?.latitude,
            destinationLongitude: selectedEndCoordinate?.longitude)
    }

    private func preparationIsCurrent(_ ticket: IndoorStartPreparationPolicy.Ticket) -> Bool {
        mode == .free && startPreparation.accepts(ticket, input: startPreparationInput,
                                                 rideActive: running || fullscreen)
    }

    private func prepareAutomaticFreeStart() {
        guard scenePhase != .background else { return }
        let hasRoute = !points.isEmpty || freeCoordinate != nil || routeReady ||
            initialRouteURL != nil || initialRouteSnapshot != nil || recordedVideo != nil
        guard let ticket = startPreparation.beginAutomatic(input: startPreparationInput,
            freeMode: mode == .free, hasRoute: hasRoute, rideActive: running || fullscreen) else { return }
        requestStartPosition(for: .start, ticket: ticket)
    }

    private func cancelStartPreparation() {
        startPreparation.cancel()
        startPreparationTask?.cancel(); startPreparationTask = nil
        startPreparationTimeout?.cancel(); startPreparationTimeout = nil
        freeStartAwaitingRoad = nil
        positionPicker.cancel()
        if mode == .free { routing = false }
    }

    private func finishStartPreparation(_ ticket: IndoorStartPreparationPolicy.Ticket) {
        guard preparationIsCurrent(ticket) else { return }
        startPreparation.finish(ticket)
        startPreparationTask = nil
        startPreparationTimeout?.cancel(); startPreparationTimeout = nil
        freeStartAwaitingRoad = nil
        routing = false
    }

    private func requestStartPosition(for field: AddressField,
                                      ticket: IndoorStartPreparationPolicy.Ticket) {
        routeQueryDebounce?.cancel()
        addressFocus = nil
        routeError = false
        message = "Aktuelle GPS-Position wird gesucht …"
        positionPicker.request { result in
            guard preparationIsCurrent(ticket) else { return }
            switch result {
            case .success(let coordinate):
                invalidateRoute()
                if field == .start {
                    selectedStart = nil
                    selectedStartCoordinate = coordinate
                    query = currentPositionLabel
                    startSearch.clear()
                } else {
                    selectedEnd = nil
                    selectedEndCoordinate = coordinate
                    destinationQuery = currentPositionLabel
                    endSearch.clear()
                }
                // Updating the selected coordinate intentionally changes the
                // editor snapshot. Start a new owner for its route calculation.
                if startPreparationInput.canCalculate { prepareStartRoute() }
                else {
                    cancelStartPreparation()
                    message = field == .start
                        ? "Standort gesetzt. Gib das Ziel ein."
                        : "Standort als Ziel gesetzt. Gib den Start ein."
                }
            case .failure(let error):
                finishStartPreparation(ticket)
                routeError = true
                message = error.localizedDescription
            }
        }
    }

    private func prepareStartRoute() {
        guard mode == .free, !running, !fullscreen,
              startPreparationInput.canCalculate else { return }
        cancelStartPreparation()
        guard let ticket = startPreparation.begin(input: startPreparationInput,
            freeMode: true, rideActive: false) else { return }
        let startCoordinate = selectedStartCoordinate
        let endCoordinate = selectedEndCoordinate
        let startCompletion = selectedStart
        let endCompletion = selectedEnd
        invalidateRoute()
        routing = true
        message = "Streckenstart wird vorbereitet …"
        startPreparationTimeout = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
            guard preparationIsCurrent(ticket) else { return }
            startPreparationTask?.cancel()
            stopLocalRoadTasks()
            finishStartPreparation(ticket)
            routeReady = false
            routeError = true
            message = "Streckenstart konnte noch nicht vorbereitet werden. Bitte erneut versuchen."
        }
        startPreparationTask = Task { @MainActor in
            await findStart(ticket: ticket, startCoordinate: startCoordinate,
                            endCoordinate: endCoordinate,
                            startCompletion: startCompletion, endCompletion: endCompletion)
        }
    }

    private func routeQueryParts(_ value: String) -> (origin: String, destination: String)? {
        guard let separator = value.range(of: #"\s+nach\s+"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let origin = String(value[..<separator.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = String(value[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !origin.isEmpty, !destination.isEmpty else { return nil }
        return (origin, destination)
    }

    // Keep the entire dictated phrase in the first field until it settles.
    @discardableResult
    private func splitRouteQuery(_ value: String) -> Bool {
        guard let parts = routeQueryParts(value) else { return false }
        cancelStartPreparation()
        routeQueryDebounce?.cancel()
        routeQueryDebounce = nil
        addressFocus = nil
        selectedStart = nil
        selectedEnd = nil
        selectedStartCoordinate = nil
        selectedEndCoordinate = nil
        invalidateRoute()
        guided = true
        query = parts.origin
        destinationQuery = parts.destination
        startSearch.clear()
        endSearch.clear()
        return true
    }

    private func invalidateRoute() {
        guard mode == .free else { return }
        if !fullscreen { stopLocalRoadTasks() }
        physicsElevations = [:]
        resetRoadElevation()
        routeGrade = nil
        routeReady = false
        traveledRoadHistory = []
        originalGuidedPath = []
        originalProgressIndex = 0
        detourHistory = []
        points = []
        flightRoute = nil
        freeCoordinate = nil
        guidedDestination = nil
        riderPosition = nil
        message = ""
        routeError = false
        resetPanoramaBuffer()
    }
    private var routePreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Map(position: $previewCamera, interactionModes: [.pan, .zoom]) {
                if points.count > 1 { MapPolyline(coordinates: points).stroke(.blue, lineWidth: 5) }
                if let start = points.first ?? freeCoordinate { Marker("Start", systemImage: "circle.fill", coordinate: start).tint(.green) }
                if let finish = activeRideDestination { Marker("Ziel", systemImage: "flag.checkered", coordinate: finish).tint(.orange) }
            }.frame(height: 245).clipShape(RoundedRectangle(cornerRadius: 16))
            HStack {
                Label(mode == .free && !guided ? "Startpunkt bereit" : "Route bereit", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
                if mode != .free || guided { Text(String(format: "%.2f km", (routeDistances.last ?? 0) / 1000)).font(.headline.monospacedDigit()) }
            }.font(.subheadline)
        }
    }
    @ViewBuilder private func indoorMetricPanel(at date: Date) -> some View {
        let sample = sensors.recordingSnapshot(at: date)
        VStack(alignment: .leading, spacing: 3) {
            if showHUDPower {
                if demo {
                    Text("VORGABE · \(IndoorHUDPolicy.demoPower(demoWatts))")
                        .font(.headline.monospacedDigit()).foregroundStyle(.orange)
                    Text("Gemessen · \(IndoorHUDPolicy.measuredPower(sample.powerWatts))")
                        .font(.caption.monospacedDigit())
                } else {
                    Text("Gemessen · \(IndoorHUDPolicy.measuredPower(sample.powerWatts))")
                        .font(.headline.monospacedDigit()).foregroundStyle(.orange)
                    if sample.powerWatts == nil {
                        Text("Warte auf Trainerdaten").font(.caption2)
                    }
                }
            }
            if demo && sample.powerWatts != nil {
                Button("Sensordaten verwenden") {
                    requestIndoorDemo(false)
                    lastPowerSample = .distantPast
                }.font(.caption2).buttonStyle(.plain)
                    .foregroundStyle(proAccess.hasPro ? Color.primary : Color.green.opacity(0.55))
            }
            if showHUDGrade {
                Text("Steigung · \(IndoorHUDPolicy.grade(routeGrade))" +
                     (routeGrade == nil ? " · Höhe fehlt" : (mode == .free ? " · DEM" : "")))
                    .font(.caption.monospacedDigit())
                if routeGrade == nil { Text("0 % nur Rechenannahme").font(.caption2) }
            }
            if showHUDPulse {
                Text("Puls · \(IndoorHUDPolicy.pulse(sample.heartRateBpm))").font(.caption.monospacedDigit())
                if sample.heartRateBpm != nil, let reading = sensors.currentHeartRateReading {
                    Text("\(reading.transport == .health ? "Health" : "Bluetooth") · \(reading.sourceName)")
                        .font(.caption2).lineLimit(1)
                }
            }
            if showHUDCadence {
                Text("Kadenz · \(IndoorHUDPolicy.cadence(sample.cadenceRpm))").font(.caption.monospacedDigit())
            }
            if showHUDTrainerGrade {
                let active = !demo && sensors.trainerTransportReady && sensors.trainerHasControl && sensors.trainerIsRunning
                Text("Best. Sollsteigung · \(IndoorHUDPolicy.confirmedTrainerGrade(sensors.trainerTargetGrade, activeControl: active))")
                    .font(.caption.monospacedDigit())
            }
            if showHUDTrainerStatus {
                Text(sensors.trainerControlStatus).font(.caption2)
            }
            if !demo && (roadTrainerSession != nil || sensors.roadTrainerSession != nil) {
                Text(sensors.roadTrainerStatus).font(.caption2)
                if !roadTrainerLimitNote.isEmpty {
                    Text(roadTrainerLimitNote).font(.caption2).foregroundStyle(.orange)
                }
            }
        }
    }

    private var fullscreenRide: some View {
            GeometryReader { geo in
                let minimapWidth = CGFloat(LandscapeAnchor.compactMinimapWidth(
                    width: Double(geo.size.width), height: Double(geo.size.height),
                    normal: OSMRequestPolicy.minimapWidth(screenWidth: Double(geo.size.width))))
                ZStack(alignment: .topLeading) {
                    GeometryReader { surface in
                        rideSurface
                            .frame(width: surface.size.width, height: surface.size.height)
                            .clipped()
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                flightSurfaceFrame = $0
                            }
                    }.ignoresSafeArea()
                    if pendingTurn != nil || junctionWarning {
                        turnIndicatorOverlay
                    }
                    VStack {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                speedPauseControl
                                if showHUDDistance {
                                    Text(String(format: "%.2f km", accumulated / 1000))
                                }
                                if mode == .video && videoSeekInFlight {
                                    Label("Video synchronisiert …", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.caption2)
                                }
                                if mode == .video && (routeError || (!running && accumulated >= (realVideoCourse?.distanceMeters ?? .infinity))) {
                                    Text(message).font(.caption2).foregroundStyle(routeError ? .orange : .green)
                                }
                                if straightRequested {
                                    Label(turnHoldDistance == nil ? "Geradeaus gewählt" : (message.isEmpty ? "Geradeaus wird geprüft" : message),
                                          systemImage: "arrow.up").font(.caption2.bold()).foregroundStyle(.orange)
                                }
                                if mode != .video, !straightRequested, !message.isEmpty,
                                   let total = routeDistances.last, flightRouteAlong >= total - 1 {
                                    Text(message).font(.caption2.bold()).foregroundStyle(.orange)
                                }
                                TimelineView(.periodic(from: .now, by: 1)) { context in
                                    indoorMetricPanel(at: context.date)
                                }
                                if !rideProfileMassNote.isEmpty {
                                    Text(rideProfileMassNote).font(.caption2)
                                }
                                if mode != .free, ghost.snapshot != nil {
                                    GhostComparisonPanel(controller: ghost, compact: true)
                                }
                                Menu {
                                    Toggle("Distanz", isOn: $showHUDDistance)
                                    Toggle("Leistung", isOn: $showHUDPower)
                                    Toggle("Steigung", isOn: $showHUDGrade)
                                    Toggle("Höhenprofil", isOn: $showHUDElevationProfile)
                                    Toggle("Puls", isOn: $showHUDPulse)
                                    Toggle("Kadenz", isOn: $showHUDCadence)
                                    Toggle("Bestätigte Trainer-Sollsteigung", isOn: $showHUDTrainerGrade)
                                    Toggle("Trainerstatus", isOn: $showHUDTrainerStatus)
                                } label: {
                                    Label("Datenfelder", systemImage: "slider.horizontal.3")
                                        .font(.caption2).foregroundStyle(.white)
                                }.accessibilityLabel("Indoor-Datenfelder konfigurieren")
                                if mode != .video && (visualMode == .automatic || visualMode == .panorama) {
                                    Text("Puffer: \(panoramaCache.keys.filter { $0 > currentSlot }.count)/10").font(.caption2)
                                }
                            }.padding(10).background(.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 16))
                                .layoutPriority(1)
                            Spacer(minLength: 4)
                            if showHUDElevationProfile, geo.size.width > geo.size.height {
                                indoorElevationPanel
                                    .frame(width: min(220, geo.size.width * 0.26))
                                Spacer(minLength: 4)
                            }
                            VStack(alignment: .trailing, spacing: 6) {
                                HStack(alignment: .top, spacing: 8) {
                                    if mode != .video {
                                        Menu {
                                            ForEach(VisualMode.allCases, id: \.self) { style in
                                                Button(style.rawValue) { visualMode = style; flatStreetView = false }
                                            }
                                            Divider()
                                            Button {
                                                flatStreetView.toggle()
                                                if flatStreetView { visualMode = .aerial3D }
                                                cameraResumeRevision &+= 1
                                            } label: {
                                                Label(flatStreetView ? "3D-Perspektive" : "Flache Straßenansicht", systemImage: "map")
                                            }
                                            if mode == .free && !guided {
                                                Button {
                                                    recoverRoadPlacement()
                                                } label: {
                                                    Label("Auf Straße setzen", systemImage: "location.fill")
                                                }
                                            }
                                        } label: {
                                            Image(systemName: "map").font(.system(size: 19, weight: .semibold)).foregroundStyle(.orange).frame(width: 46, height: 46).modifier(RideGlassControl())
                                        }.buttonStyle(RideHapticPlainButtonStyle())
                                    }
                                    Button { cancelDetourSelection(); stopLocalRoadTasks(); fullscreen = false; running = false; player?.pause(); resetPanoramaBuffer() } label: {
                                        Image(systemName: "xmark").font(.system(size: 19, weight: .semibold)).foregroundStyle(.orange).frame(width: 46, height: 46).modifier(RideGlassControl())
                                    }.buttonStyle(RideHapticPlainButtonStyle())
                                }
                                if showHUDElevationProfile, geo.size.width <= geo.size.height {
                                    indoorElevationPanel
                                        .frame(width: min(160, max(100, geo.size.width * 0.36)))
                                }
                            }

                        }
                        Spacer(minLength: 0)
                        HStack(alignment: .bottom, spacing: 6) {
                            if let p = riderPosition ?? current {
                                VStack(alignment: .leading, spacing: 4) {
                                    routeHUD(at: p)
                                        .frame(width: max(1, minimapWidth - 12),
                                               height: min(geo.size.height * 0.25, detourSide == nil ? 136 : 180))
                                        .clipped()
                                    if detourSide != nil {
                                        Text(detourLoading ? "Alternativen werden gesucht …" :
                                             detourChoices.indices.contains(detourSelection) ?
                                             String(format: "%d/%d · %+.1f km", detourSelection + 1, detourChoices.count, detourChoices[detourSelection].extra / 1000) :
                                             "Keine passende Alternative")
                                            .font(.caption.bold())
                                        HStack(spacing: 4) {
                                            Button { changeDetourScale(larger: false) } label: {
                                                Image(systemName: "minus.magnifyingglass").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Kleinere Umfahrung")
                                            Button { changeDetourScale(larger: true) } label: {
                                                Image(systemName: "plus.magnifyingglass").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Größere Umfahrung")
                                        }.foregroundStyle(Color.orange)
                                        HStack(spacing: 4) {
                                            Button { cancelDetourSelection() } label: {
                                                Image(systemName: "xmark").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Abbrechen")
                                            Button { confirmDetourSelection() } label: {
                                                Image(systemName: "checkmark").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Übernehmen")
                                                .disabled(detourLoading || detourChoices.isEmpty)
                                        }.foregroundStyle(Color.orange)
                                    }
                                    if let turnChoiceLabel {
                                        Text(turnChoiceLabel)
                                            .font(.caption2.monospacedDigit().bold())
                                            .foregroundStyle(turnConfirmed ? Color.green : Color.orange)
                                            .lineLimit(2)
                                    }
                                    if recoveryUntil != nil {
                                        Label("Wende", systemImage: "arrow.uturn.down")
                                            .font(.caption2.bold()).foregroundStyle(.orange)
                                    }
                                    if mode != .video {
                                        roadNetworkStatus(at: p, showCounts: true)
                                        Text("© OpenStreetMap")
                                            .font(.system(size: 8, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.8))
                                    }
                                }
                                .padding(6)
                                .frame(width: minimapWidth, alignment: .leading)
                                .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                    flightMinimapFrame = $0
                                }
                            }
                            Spacer(minLength: 0)
                            VStack(spacing: 4) {
                                if mode != .video { demoControls }
                                else { speedControlButtons }
                            }.buttonStyle(RideGlassButtonStyle()).tint(.orange)
                                .fixedSize(horizontal: true, vertical: false)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                    flightRightControlsFrame = $0
                                }
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            flightControlsFrame = $0
                        }
                    }.padding(10)
                        .frame(maxWidth: geo.size.width, maxHeight: geo.size.height)
                }
            }
                .overlay {
                    if let watts = powerHUDWatts {
                        VStack(spacing: 2) {
                            Text("\(watts) W")
                                .font(.system(size: 64, weight: .heavy, design: .rounded).monospacedDigit())
                            Text("DEMO-LEISTUNG").font(.caption.bold())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 28).padding(.vertical, 16)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 24))
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                .task(id: powerHUDRevision) {
                    guard powerHUDWatts != nil else { return }
                    do { try await Task.sleep(nanoseconds: 750_000_000) } catch { return }
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.25)) { powerHUDWatts = nil }
                }
                .overlay {
                    if let gearHUD {
                        VStack(spacing: 4) {
                            Text(gearHUD).font(.title2.bold())
                            Text("Gang \(gearControl?.selectedGear ?? 1)/\(gearControl?.count ?? 10) · \(demo ? "Demo" : (sensors.roadTrainerActive ? "Trainer gekoppelt" : "Vorwahl"))")
                                .font(.subheadline.monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(18)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 20))
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                .task(id: gearHUDRevision) {
                    guard gearHUD != nil else { return }
                    do { try await Task.sleep(nanoseconds: 750_000_000) } catch { return }
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.25)) { gearHUD = nil }
                }
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .alert("OSM-Datenabruf", isPresented: $showOSMDiagnostics) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(roadNetworkError ?? "Lokale Kartendaten werden geprüft.")
                }

    }
    private var turnIndicatorOverlay: some View {
        TimelineView(.animation(minimumInterval: 0.05)) { timeline in
            HStack {
                if junctionWarning || (pendingTurn != nil && blinkDirection < 0) {
                    turnIndicator("arrow.left", at: timeline.date)
                }
                Spacer()
                if pendingTurn != nil && blinkDirection == 0 && !junctionWarning {
                    turnIndicator("arrow.up", at: timeline.date)
                    Spacer()
                }
                if junctionWarning || (pendingTurn != nil && blinkDirection > 0) {
                    turnIndicator("arrow.right", at: timeline.date)
                }
            }
            .padding(12)
            .frame(maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func turnIndicator(_ symbol: String, at date: Date) -> some View {
        let pulse = IndoorTurnDirection.blinkOpacity(at: date)
        let tint: Color = turnConfirmed ? .green : .orange
        let glyph = Image(systemName: symbol)
            .font(.system(size: 32, weight: .heavy))
            .foregroundStyle(tint)
            .shadow(color: tint.opacity(0.95 * pulse), radius: 11)
            .frame(width: 62, height: 62)
            .opacity(pulse)
        // Xcode 16.x cannot type-check APIs from the iOS 26 SDK even
        // inside an availability check. Keep the existing clear glass style
        // on older SDKs, and native Liquid Glass when compiled with Xcode 26.
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glyph.glassEffect(.clear.tint(tint.opacity(0.10)), in: .circle)
        } else {
            glyph.modifier(RideClearGlass(shape: Circle()))
        }
        #else
        glyph.modifier(RideClearGlass(shape: Circle()))
        #endif
    }

    @ViewBuilder private var rideSurface: some View {
        if mode == .video, let player {
            IndoorFullBleedVideo(player: player)
        } else if (visualMode == .automatic || visualMode == .panorama), let panoramaImage {
            GeometryReader { geo in
                ZStack {
                    if let previousPanorama {
                        Image(uiImage: previousPanorama).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .scaleEffect(panoramaZoom)
                    }
                    Image(uiImage: panoramaImage).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .opacity(panoramaBlend)
                }.clipped()
            }
        } else {
            indoorGroundMap
        }
    }

    private var indoorGroundMap: some View {
        IndoorFlightMap(pose: flightCamera,
                        rider: riderPosition ?? current,
                        riderHeading: heading,
                        riderSpeedMps: running ? max(0, speed / 3.6) : 0,
                        route: flightRoute,
                        routeAlong: flightRouteAlong,
                        freeRide: mode == .free && !guided,
                        signalPaths: signalPaths,
                        controlsTopFraction: flightControlsTopFraction,
                        landscapeAnchorFraction: flightLandscapeAnchorFraction,
                        resumeRevision: cameraResumeRevision,
                        streetView: flatStreetView,
                        ghostMarkers: ghost.markers)
            .allowsHitTesting(false)
    }

    private var flightLandscapeAnchorFraction: CGPoint? {
        guard (riderPosition ?? current) != nil else { return nil }
        return LandscapeAnchor.landscapeRiderAnchor(surface: flightSurfaceFrame,
            minimap: flightMinimapFrame, controls: flightRightControlsFrame)
    }

    private var flightControlsTopFraction: Double? {
        guard flightSurfaceFrame.height > 0, flightControlsFrame.height > 0 else { return nil }
        let fraction = Double((flightControlsFrame.minY - flightSurfaceFrame.minY) / flightSurfaceFrame.height)
        return fraction.isFinite && fraction > 0 && fraction < 1 ? fraction : nil
    }

    private var flightRouteAlong: Double {
        guard routeDistances.indices.contains(index) else { return 0 }
        return min(routeDistances.last ?? 0, routeDistances[index] + max(0, carry))
    }

    @State private var riddenHUD: [CLLocationCoordinate2D] = []
    private func hasLocalOSMCoverage(at position: CLLocationCoordinate2D) -> Bool {
        guard let network = localRoadNetwork else { return false }
        return meterDistance(network.center, position) < network.coverageRadius - 70
    }

    /// Show loading and failure explicitly; an empty map is never presented
    /// as proof that no turn exists.
    @ViewBuilder private func roadNetworkStatus(at position: CLLocationCoordinate2D, showCounts: Bool) -> some View {
        let covered = hasLocalOSMCoverage(at: position)
        let hasRoads = !minimapRoads.isEmpty
        let left = nearbyTurns.filter { $0.branch.direction == .left }.count
        let right = nearbyTurns.filter { $0.branch.direction == .right }.count
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if roadNetworkTask != nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(covered && roadNetworkError == nil ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                }
                if hasRoads {
                    Text(covered ? "OSM · \(minimapRoads.count) Wege" : "OSM · Teilabdeckung")
                } else {
                    Text(roadNetworkTask != nil ? "Kartendaten laden …" :
                         roadNetworkError != nil ? "Datenabruf verzögert" : "Kartendaten fehlen")
                }
            }
            .foregroundStyle(.white)
            .lineLimit(2)
            if showCounts && covered {
                Text("← \(left)   → \(right)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .accessibilityLabel("\(left) mögliche Links- und \(right) Rechtsabbiegungen")
            }
            if roadNetworkError != nil {
                Button {
                    if fullscreen { showOSMDiagnostics = true }
                    else { message = roadNetworkError ?? "" }
                } label: {
                    Label("Abrufdetails", systemImage: "info.circle")
                }
                .buttonStyle(RideHapticPlainButtonStyle())
                .foregroundStyle(.orange)
            }
            if (!covered || roadNetworkError != nil) && roadNetworkTask == nil {
                Button {
                    if mode == .free, !guided, !fullscreen, !running, !routeReady,
                       startPreparationInput.canCalculate {
                        prepareStartRoute()
                    } else {
                        refreshRoadNetwork(at: position, allowBeforeStart: true, retry: true)
                    }
                } label: {
                    Label("Erneut laden", systemImage: "arrow.clockwise")
                        .frame(minHeight: 24)
                }
                .buttonStyle(RideHapticPlainButtonStyle())
                .foregroundStyle(.orange)
            }
        }
        .font(.system(size: showCounts ? 10 : 12, weight: .medium))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Update the independent OSM neighborhood layer only after moving a
    /// few meters, not for every 30 Hz camera frame.
    private func refreshMinimapRoads(at position: CLLocationCoordinate2D, force: Bool = false) {
        // Preserve the real nearby portion of the old map while the next
        // area is fetched. Only verified coverage enables turn selection.
        guard let network = localRoadNetwork,
              meterDistance(network.center, position) < network.coverageRadius + 650 else {
            if !minimapRoads.isEmpty { minimapRoads = [] }
            minimapLastPosition = nil
            return
        }
        let now = Date()
        if !force {
            guard now.timeIntervalSince(lastMinimapRefresh) >= 0.5 else { return }
            if let last = minimapLastPosition, meterDistance(last, position) < 8 { return }
        }
        lastMinimapRefresh = now
        minimapLastPosition = position
        minimapRoads = network.displayRoads(around: position, radius: 650)
    }

    private func routeHUD(at position: CLLocationCoordinate2D) -> some View {
        Canvas { context, size in
            let angle = heading * .pi / 180
            let previewExtent = detourChoices.flatMap { $0.path }.map { meterDistance(position, $0) }.max() ?? 0
            let branchLines = nearbyTurns.map { ($0.id, signalGeometry($0.branch.coordinates)) }
            var scale = Double(size.height) * 0.70 / (detourSide == nil ? 300 : max(700, previewExtent))
            // The mini-map is a neighborhood map even when no active-route
            // intersection has been matched yet.
            scale = min(scale, Double(size.width) / 280)
            // Fit every displayed branch, not merely the route centerline.
            if detourSide == nil {
                for p in branchLines.flatMap({ $0.1 }) {
                    let east = (p.longitude - position.longitude) * 111320 * cos(position.latitude * .pi / 180)
                    let north = (p.latitude - position.latitude) * 111320
                    let x = east * cos(angle) - north * sin(angle)
                    let y = east * sin(angle) + north * cos(angle)
                    if abs(x) > 1 { scale = min(scale, max(1, Double(size.width) / 2 - 7) / abs(x)) }
                    if y > 1 { scale = min(scale, max(1, Double(size.height) * 0.72 - 7) / y) }
                    if y < -1 { scale = min(scale, max(1, Double(size.height) * 0.28 - 7) / -y) }
                }
            }
            func screen(_ p: CLLocationCoordinate2D) -> CGPoint {
                let east = (p.longitude - position.longitude) * 111320 * cos(position.latitude * .pi / 180)
                let north = (p.latitude - position.latitude) * 111320
                let x = Double(size.width) / 2 + (east * cos(angle) - north * sin(angle)) * scale
                let y = Double(size.height) * 0.72 - (east * sin(angle) + north * cos(angle)) * scale
                return CGPoint(x: x, y: y)
            }
            func draw(_ coordinates: [CLLocationCoordinate2D], color: Color, width: CGFloat) {
                guard let first = coordinates.first else { return }
                var path = Path()
                path.move(to: screen(first))
                for p in coordinates.dropFirst() { path.addLine(to: screen(p)) }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            // All downloaded bicycle-filtered OSM roads are visible in
            // light gray. They do not depend on route matching or controller input.
            for road in minimapRoads {
                draw(road, color: Color(white: 0.65), width: 2.2)
            }
            for (id, line) in branchLines where id != selectedTurnID {
                draw(line, color: Color(white: 0.82), width: 3.5)
            }
            // The planned and ridden route must remain legible on top of
            // the neighborhood layer, not be overpainted by gray branches.
            draw(futureRoad(from: position, horizon: 750), color: .blue, width: 3.6)
            if mode != .free || guided {
                draw(Array(points.prefix(index + 1).suffix(120)) + [position], color: .orange, width: 3)
            } else {
                draw(riddenHUD + [position], color: .orange, width: 3)
            }
            if detourSide != nil {
                for (i, option) in detourChoices.enumerated() {
                    if i != detourSelection { draw(option.path, color: .gray.opacity(0.85), width: 3) }
                }
                if detourChoices.indices.contains(detourSelection) {
                    draw(detourChoices[detourSelection].path, color: .orange, width: 5)
                }
            }
            // A dot marks actual connected, selectable intersections, not
            // every geometric crossing in the background road drawing.
            var markedJunctions = Set<Int64>()
            for option in nearbyTurns where markedJunctions.insert(option.junction.id).inserted {
                let p = screen(option.junction.coordinate)
                let rect = CGRect(x: p.x-2.5, y: p.y-2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: rect), with: .color(Color(white: 0.88)))
            }
            if let selected = branchLines.first(where: { $0.0 == selectedTurnID }) {
                draw(selected.1, color: .orange, width: 4.5)
            }
            for branch in signalPaths {
                draw(branch, color: .green.opacity(IndoorTurnDirection.blinkOpacity()), width: 3)
            }
            for marker in ghost.markers {
                let p = screen(CLLocationCoordinate2D(latitude: marker.coordinate.latitude, longitude: marker.coordinate.longitude))
                var shape = Path()
                shape.move(to: CGPoint(x: 0, y: -7))
                shape.addLine(to: CGPoint(x: -5, y: 5))
                shape.addLine(to: CGPoint(x: 0, y: 2))
                shape.addLine(to: CGPoint(x: 5, y: 5))
                shape.closeSubpath()
                let transform = CGAffineTransform(translationX: p.x, y: p.y)
                    .rotated(by: (marker.heading - heading) * .pi / 180)
                let color: Color = marker.role == .best ? .purple : .cyan
                context.fill(shape.applying(transform), with: .color(color.opacity(0.65)))
                let label = marker.role == .combined ? "O · B" : (marker.role == .best ? "B" : "O")
                context.draw(Text(label).font(.system(size: 8, weight: .bold)).foregroundStyle(color),
                             at: CGPoint(x: p.x, y: p.y + 12))
            }
            let center = screen(position)
            var arrow = Path()
            arrow.move(to: CGPoint(x: center.x, y: center.y - 8))
            arrow.addLine(to: CGPoint(x: center.x - 6, y: center.y + 6))
            arrow.addLine(to: CGPoint(x: center.x, y: center.y + 3))
            arrow.addLine(to: CGPoint(x: center.x + 6, y: center.y + 6))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(.white))
        }.clipped()
    }
    private func stopLocalRoadTasks() {
        resetRoadElevation()
        roadRecoveryPending = false
        offRoadSince = nil
        roadNetworkGeneration = UUID()
        roadNetworkTask?.cancel(); roadNetworkTask = nil
        localRoadNetwork = nil; lastRoadNetworkRequest = .distantPast
        roadNetworkError = nil; roadNetworkFailures = 0
        minimapRoads = []; minimapLastPosition = nil; lastMinimapRefresh = .distantPast
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationPending = false; continuationDestination = nil
        branchRecovery = nil; rejectedBranches = []
        nearbyTurns = []; selectedTurnID = nil; straightRequested = false
        recoveryUntil = nil; recoveryJunctionID = nil
        lastRecoveryAttempt = .distantPast
        lastContinuationAttempt = .distantPast
        continuationFailure = nil; continuationFailures = 0
        reversalReturnPath = []; automaticDeadEnds = []; goalBufferEndpoints = []
        lastAutomaticReversalUptime = -Double.infinity; lastAutomaticReversalDistance = -Double.infinity
        cancelTurnFallback()
        cancelFreeRoute()
        cancelJunctionPreload()
        pendingTurn = nil; turnCompletionIndex = nil
        turnCompletionDistance = nil; turnHoldDistance = nil
        turnReferenceHeading = nil
        lastPassedJunction = nil; activeTurnJunction = nil; activeTurnDistance = nil
        activeRoundabout = false; waitingRoundaboutID = nil; waitingOrdinaryJunctionID = nil; silentVerifiedStraight = false
        junctionWarning = false; signalPaths = []
        blinkDirection = 0; blinkUntil = .distantPast
    }

    private func refreshRoadNetwork(at p: CLLocationCoordinate2D,
                                    allowBeforeStart: Bool = false,
                                    retry: Bool = false) {
        guard (fullscreen || allowBeforeStart), mode != .video, roadNetworkTask == nil else { return }
        let covered = hasLocalOSMCoverage(at: p)
        let radius = OSMRequestPolicy.startupRadius(hasCoverage: covered, speedKmh: speed)
        if !retry, let network = localRoadNetwork {
            let remaining = network.coverageRadius - meterDistance(network.center, p)
            // Refresh before reaching the edge, using a moving-speed margin.
            let lookAhead = max(220, min(600, speed / 3.6 * 20 + 150))
            if remaining > lookAhead && roadNetworkError == nil { return }
        }
        let cooldown: Double = retry ? 8 :
            (roadNetworkFailures == 0 ? 20 : min(90, 20 * pow(2, Double(min(roadNetworkFailures-1, 3)))))
        guard Date().timeIntervalSince(lastRoadNetworkRequest) >= cooldown else { return }
        lastRoadNetworkRequest = Date()
        let generation = UUID()
        roadNetworkGeneration = generation
        roadNetworkTask = Task { @MainActor in
            defer { if roadNetworkGeneration == generation { roadNetworkTask = nil } }
            // Even a smaller previously downloaded area can immediately
            // populate the mini-map. A full-size request is not a prerequisite.
            if let cached = await IndoorRoadNetwork.cached(around: p, radius: 100),
               !Task.isCancelled, roadNetworkGeneration == generation {
                let live = riderPosition ?? current ?? p
                adoptRoadNetwork(cached, at: live)
            }
            guard !Task.isCancelled, roadNetworkGeneration == generation else { return }
            let live = riderPosition ?? current ?? p
            let hasCoverage = hasLocalOSMCoverage(at: live)
            let required = OSMRequestPolicy.startupRadius(hasCoverage: hasCoverage, speedKmh: speed)
            // A fast demo ride can leave a cold query area before the
            // server replies. Center slightly ahead even on a cold fetch.
            let forward = fullscreen ?
                min(220, max(0, speed / 3.6 * 8)) : 0
            let center = forward > 0 ?
                (coordinateAtDistance(flightRouteAlong + forward) ?? live) : live
            do {
                let network = try await IndoorRoadNetwork.fetch(around: center, radius: max(radius, required))
                guard !Task.isCancelled, roadNetworkGeneration == generation else { return }
                let actual = riderPosition ?? current ?? p
                adoptRoadNetwork(network, at: actual)
                roadNetworkError = nil
                roadNetworkFailures = 0
                failUnpreparedFreeStart("Kein bestätigter befahrbarer Straßenstart im Umkreis gefunden. Wähle einen anderen Start oder versuche es erneut.")
            } catch {
                guard !Task.isCancelled, roadNetworkGeneration == generation else { return }
                roadNetworkFailures += 1
                roadNetworkError = OSMDownloadFailure.reason(error)
                refreshMinimapRoads(at: riderPosition ?? current ?? p, force: true)
                failUnpreparedFreeStart("Straßenstart konnte nicht geladen werden: " + (roadNetworkError ?? error.localizedDescription))
            }
        }
    }

    private func adoptRoadNetwork(_ network: IndoorRoadNetwork, at live: CLLocationCoordinate2D) {
        let newMargin = network.coverageRadius - meterDistance(network.center, live)
        if let old = localRoadNetwork {
            let oldMargin = old.coverageRadius - meterDistance(old.center, live)
            // Never replace a usable graph with a smaller, stale, or
            // behind-the-rider fallback just because the request completed.
            if old.roadCount > 0 && oldMargin > 70 && newMargin < oldMargin { return }
        }
        localRoadNetwork = network
        refreshMinimapRoads(at: live, force: true)
        lastJunctionCheck = .distantPast
        if fullscreen {
            if roadRecoveryPending {
                if placeOnInitialRoad(at: live, allowRecovery: true) { roadRecoveryPending = false }
            } else if !placeOnInitialRoad(at: live) { tryPendingRoadTurn(at: live) }
        } else {
            prepareFreeStartRoadIfReady()
        }
    }

    private func prepareFreeStartRoadIfReady() {
        guard let ticket = freeStartAwaitingRoad, preparationIsCurrent(ticket),
              !guided, let origin = freeCoordinate,
              placeOnInitialRoad(at: origin, allowSetup: true) else { return }
        routeReady = true
        routeError = false
        fitPreview()
        finishStartPreparation(ticket)
        message = "Streckenstart bereit. Du kannst jetzt deine freie Fahrt starten."
    }

    private func failUnpreparedFreeStart(_ reason: String) {
        guard let ticket = freeStartAwaitingRoad, preparationIsCurrent(ticket) else { return }
        finishStartPreparation(ticket)
        routeReady = false
        routeError = true
        message = reason
    }

    private var hasRideDestination: Bool { mode == .route || guided }

    private var activeRideDestination: CLLocationCoordinate2D? {
        // The original resolved endpoint is independent of every temporary
        // road buffer. A turn must never substitute points.last as the goal.
        guard hasRideDestination else { return nil }
        return originalGuidedPath.last ?? guidedDestination
    }

    private func cancelJunctionPreload() {
        junctionPreloadGeneration = UUID()
        junctionPreloadTask?.cancel(); junctionPreloadTask = nil
        preparedJunctionID = nil; preparedJunctionHeading = nil
        preparedJunctionBranches = [:]
    }

    private func roadLength(_ path: [CLLocationCoordinate2D]) -> Double {
        zip(path, path.dropFirst()).reduce(0.0) { $0 + meterDistance($1.0, $1.1) }
    }

    private func appendRoad(_ continuation: [CLLocationCoordinate2D],
                            to prefix: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        var path = prefix
        for q in continuation {
            if let last = path.last, meterDistance(last, q) < 0.3 { continue }
            path.append(q)
        }
        return path
    }

    /// Preload both sides as soon as a T junction is visible to the controller.
    /// Local graph geometry is ready immediately. Only request a route server
    /// when a side lacks enough forward road or needs a new path to the goal.
    private func prepareJunctionBranches(_ junction: IndoorRoadNetwork.Junction,
                                         network: IndoorRoadNetwork) {
        guard junction.isT else { return }
        if preparedJunctionID == junction.id, let oldHeading = preparedJunctionHeading,
           abs(signedHeadingChange(oldHeading, junction.approachHeading)) < 25 {
            return
        }
        cancelJunctionPreload()
        preparedJunctionID = junction.id
        preparedJunctionHeading = junction.approachHeading
        let destination = activeRideDestination
        let targetLength = destination == nil ? 1_150.0 :
            IndoorRouteCommitPolicy.guidedBufferMeters(speedKmh: speed)
        for direction in [IndoorTurnDirection.left, .right] {
            guard let local = network.bufferedBranch(at: junction, direction: direction,
                                                     length: targetLength) else { continue }
            preparedJunctionBranches[direction] = PreparedJunctionBranch(
                coordinates: local.coordinates, reachesDestination: false)
        }
        // For a guided ride, the selected branch is committed immediately
        // and receives one dedicated goal request. Do not queue speculative
        // requests for both exits immediately before cancelling them.
        guard destination == nil else { return }
        let initial = preparedJunctionBranches
        let generation = junctionPreloadGeneration
        let ridden = Array(detourHistory.suffix(300)) + Array(riddenHUD.suffix(100))
        let needsRouting = [IndoorTurnDirection.left, .right].filter { direction in
            guard let branch = initial[direction] else { return false }
            if destination != nil { return direction != junction.planned }
            return roadLength(branch.coordinates) < 1_000
        }
        guard !needsRouting.isEmpty else { return }
        junctionPreloadTask = Task { @MainActor in
            defer { if junctionPreloadGeneration == generation { junctionPreloadTask = nil } }
            // Only one speculative server request at a time; the already
            // downloaded left/right prefixes are both rideable in the meantime.
            for direction in needsRouting {
                guard !Task.isCancelled, junctionPreloadGeneration == generation,
                      let branch = initial[direction], branch.coordinates.count > 1,
                      let endpoint = branch.coordinates.last else { return }
                let exitHeading = bearing(branch.coordinates[branch.coordinates.count - 2], endpoint)
                let forbidden = ridden + sampledRoad(branch.coordinates)
                if let destination {
                    let direct = try? await osmCyclingPath(from: endpoint, to: destination)
                    guard !Task.isCancelled, junctionPreloadGeneration == generation else { return }
                    if let direct, let first = direct.first, let last = direct.last,
                       meterDistance(first, endpoint) <= 15, meterDistance(last, destination) <= 35,
                       detourIsForward([endpoint] + direct, initialHeading: exitHeading, forbidden: forbidden) {
                        preparedJunctionBranches[direction] = PreparedJunctionBranch(
                            coordinates: appendRoad(direct, to: branch.coordinates), reachesDestination: true)
                    }
                } else {
                    // Fill the missing kilometre buffer from the exact end
                    // of this branch, not from the current rider position.
                    let missing = max(300, 1_150 - roadLength(branch.coordinates))
                    for offset in [0.0, -30.0, 30.0] {
                        guard !Task.isCancelled, junctionPreloadGeneration == generation else { return }
                        let goal = projected(endpoint, meters: missing, bearing: exitHeading + offset)
                        guard let tail = try? await osmCyclingPath(from: endpoint, to: goal),
                              let first = tail.first, tail.count > 1,
                              meterDistance(first, endpoint) <= 12,
                              detourIsForward([endpoint] + tail, initialHeading: exitHeading, forbidden: forbidden)
                              else { continue }
                        guard !Task.isCancelled, junctionPreloadGeneration == generation else { return }
                        preparedJunctionBranches[direction] = PreparedJunctionBranch(
                            coordinates: appendRoad(tail, to: branch.coordinates), reachesDestination: false)
                        break
                    }
                }
            }
        }
    }

    /// A buffered branch must still start with the actual connected edge
    /// identified by the current graph. A wide destination detour keeps
    /// its own routing strategy rather than silently using a normal route.
    private func preparedBranch(for branch: IndoorRoadNetwork.Branch,
                                junctionID: Int64?) -> PreparedJunctionBranch? {
        guard branch.roundabout == nil,
              let junctionID, preparedJunctionID == junctionID,
              let prepared = preparedJunctionBranches[branch.direction],
              prepared.coordinates.count > 1, branch.coordinates.count > 1,
              meterDistance(prepared.coordinates[0], branch.coordinates[0]) < 1,
              meterDistance(prepared.coordinates[1], branch.coordinates[1]) < 1 else { return nil }
        if wantsWideTurn && hasRideDestination && prepared.reachesDestination { return nil }
        return prepared
    }

    private func cancelTurnFallback() {
        turnFallbackGeneration = UUID()
        turnFallbackTask?.cancel(); turnFallbackTask = nil
        lastTurnFallback = .distantPast
    }

    private func cancelFreeRoute() {
        freeRouteGeneration = UUID()
        routeTask?.cancel(); routeTask = nil
        lastFreeRouteAttempt = .distantPast
    }

    private func clearTurnSignal() {
        if let activeTurnJunction { lastPassedJunction = activeTurnJunction }
        activeTurnJunction = nil; activeTurnDistance = nil
        activeRoundabout = false; waitingRoundaboutID = nil; waitingOrdinaryJunctionID = nil; silentVerifiedStraight = false
        pendingTurn = nil; turnCompletionIndex = nil
        selectedTurnID = nil; straightRequested = false
        turnCompletionDistance = nil; turnHoldDistance = nil
        turnReferenceHeading = nil
        junctionWarning = false; signalPaths = []
        blinkDirection = 0; blinkUntil = .distantPast
        cancelTurnFallback()
    }

    private func signalTurn(_ direction: Double, wide: Bool = false) {
        guard mode != .video, fullscreen, recoveryUntil == nil else { return }
        guard !roundaboutLocked else {
            message = "Kreisverkehr – gewählte Ausfahrt bleibt aktiv."
            return
        }
        let previousOrdinaryID = waitingOrdinaryJunctionID
        let previousOrdinaryHold = turnHoldDistance
        let previousRingID = activeRoundabout ? activeTurnJunction : waitingRoundaboutID
        let previousRingHold = activeRoundabout ?
            activeTurnDistance.map { max(flightRouteAlong, $0 - 1) } : turnHoldDistance
        automaticDeadEnds = []
        let input = IndoorTurnDirection(command: direction)
        flashControl(direction < -1 ? .left : direction > 1 ? .right : .straight)
        let previous = pendingTurn.map { IndoorTurnDirection(command: $0) }
        cancelDetourSelection()
        cancelTurnFallback()
        // A preselected branch is not irrevocable before crossing.
        if turnCompletionDistance != nil || turnCompletionIndex != nil {
            if let distance = activeTurnDistance, flightRouteAlong < distance {
                if lastPassedJunction == activeTurnJunction { lastPassedJunction = nil }
                activeTurnJunction = nil
                branchRecovery = nil
                continuationGeneration = UUID()
                continuationTask?.cancel(); continuationTask = nil
                cancelFreeRoute()
            }
            clearTurnSignal()
        } else if previous != nil && previous != input {
            clearTurnSignal()
        }
        // Straight is an explicit new command, never merely "cancel signal".
        if input == .straight {
            clearTurnSignal()
            straightRequested = true
            pendingTurn = 0
            turnReferenceHeading = heading
            if let previousRingID {
                waitingRoundaboutID = previousRingID
                turnHoldDistance = previousRingHold
            } else if let previousOrdinaryID {
                waitingOrdinaryJunctionID = previousOrdinaryID
                turnHoldDistance = previousOrdinaryHold
            }
            message = "Geradeaus gewählt."
            lastJunctionCheck = .distantPast
            if let p = riderPosition ?? current {
                refreshRoadNetwork(at: p)
                tryPendingRoadTurn(at: p)
            }
            return
        }
        straightRequested = false
        pendingTurn = input.command
        wantsWideTurn = false
        turnHoldDistance = previousRingID == nil ? nil : previousRingHold
        waitingRoundaboutID = previousRingID
        waitingOrdinaryJunctionID = previousOrdinaryID
        if previousRingID == nil, previousOrdinaryID != nil { turnHoldDistance = previousOrdinaryHold }
        junctionWarning = false
        blinkDirection = input.command
        blinkUntil = Date().addingTimeInterval(2)
        turnReferenceHeading = heading
        // First selection comes from the fresh scan below, not from stale HUD
        // geometry. A repeated input may cycle an uncommitted selection.
        if previous == input, let selectedTurnID {
            let options = nearbyTurns.filter { $0.branch.direction == input }
            self.selectedTurnID = IndoorTurnSelection.next(
                current: selectedTurnID, candidates: options.map(\.id))
        } else {
            selectedTurnID = nil
        }
        signalPaths = []
        message = "OSM-Abbiegung wird gesucht"
        lastJunctionCheck = .distantPast
        if let p = riderPosition ?? current {
            refreshRoadNetwork(at: p)
            tryPendingRoadTurn(at: p)
        }
    }

    private func isRejected(_ branch: IndoorRoadNetwork.Branch) -> Bool {
        guard branch.coordinates.count > 1 else { return true }
        // Old rejected-branch keys describe the first ordinary edge only.
        if branch.roundabout != nil { return false }
        return rejectedBranches.contains {
            meterDistance($0.junction, branch.junction) <= 12 &&
            abs(signedHeadingChange(bearing($0.junction, $0.first),
                                    bearing(branch.junction, branch.coordinates[1]))) < 30
        }
    }

    private func rememberRejected(_ junction: CLLocationCoordinate2D, first: CLLocationCoordinate2D) {
        rejectedBranches.append(RejectedBranch(junction: junction, first: first))
        if rejectedBranches.count > 128 { rejectedBranches.removeFirst(rejectedBranches.count - 128) }
    }

    private func manualUTurn() {
        automaticDeadEnds = []
        performUTurn(confirmedReturn: nil)
    }

    /// Reversals replace only future geometry, never the saved ride goal,
    /// distance, elapsed time or the actual geographic rider position.
    private func performUTurn(confirmedReturn: [CLLocationCoordinate2D]?) {
        guard fullscreen, mode != .video, !roundaboutLocked,
              let rider = riderPosition ?? current else { return }
        let destination = activeRideDestination
        let reversedHeading = (heading + 180).truncatingRemainder(dividingBy: 360)
        let buffer = IndoorRouteCommitPolicy.guidedBufferMeters(speedKmh: speed)
        let forward = futureRoad(from: rider, horizon: max(buffer, 350))
        var reverse: [CLLocationCoordinate2D]
        if let confirmedReturn {
            reverse = IndoorRouteCommitPolicy.limitedPrefix(confirmedReturn, meters: buffer)
        } else {
            reverse = IndoorRouteCommitPolicy.reversalPrefix(rider: rider,
                route: points, index: index, previousForward: reversalReturnPath,
                history: traveledRoadHistory, heading: reversedHeading, meters: buffer)
            if roadLength(reverse) < 3,
               let local = localRoadNetwork?.forwardPath(from: rider, heading: reversedHeading,
                         length: buffer, maximumSnapDistance: 3, maximumHeadingDelta: 65),
               IndoorRouteCommitPolicy.departureMatches(local, heading: reversedHeading) {
                reverse = IndoorRouteCommitPolicy.limitedPrefix(local, meters: buffer)
            }
        }
        if reverse.isEmpty { reverse = [rider] }
        if roadLength(reverse) >= 3 { completeTurnControl(.uTurn) }
        // Even if no local return leg exists yet, the original goal stays
        // intact and Valhalla can calculate from the current point.
        cancelDetourSelection()
        clearTurnSignal()
        cancelJunctionPreload()
        cancelFreeRoute()
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationDestination = destination
        continuationPending = destination != nil
        continuationSide = 0
        continuationWide = false
        lastContinuationAttempt = .distantPast
        continuationFailure = nil; continuationFailures = 0
        goalBufferEndpoints = []
        branchRecovery = nil
        recoveryUntil = nil; recoveryJunctionID = nil
        nearbyTurns = []; selectedTurnID = nil
        lastPassedJunction = nil
        reversalReturnPath = IndoorRouteCommitPolicy.limitedPrefix(forward, meters: max(buffer, 350))
        points = reverse
        index = 0; carry = 0
        heading = reversedHeading
        if let next = reverse.dropFirst().first(where: { meterDistance($0, rider) > 0.3 }) {
            heading = bearing(rider, next)
        }
        traveledLine = []; lastLineIndex = -1
        resetRoutePanoramas(base: accumulated)
        lastJunctionCheck = .distantPast
        message = confirmedReturn != nil ? "Sackgasse – Notwende" : "180°-Wende"
        updateCamera(rider)
        if let endpoint = points.last {
            if let destination {
                prepareRoadContinuation(from: endpoint, to: destination)
            } else {
                extendRoad(from: endpoint)
            }
        }
    }

    /// Only actual arrival at a graph-confirmed terminal permits a not-turn.
    /// A failed routing request or an unfinished buffer is never sufficient.
    private func recoverConfirmedDeadEnd(at endpoint: CLLocationCoordinate2D) -> Bool {
        guard mode == .free, !hasRideDestination, !guided, running, points.count > 1,
              ProcessInfo.processInfo.systemUptime - lastAutomaticReversalUptime >= 20,
              accumulated - lastAutomaticReversalDistance >= 50,
              meterDistance(riderPosition ?? endpoint, endpoint) <= 0.5,
              !automaticDeadEnds.contains(where: { meterDistance($0, endpoint) <= 8 }),
              activeRideDestination.map({ meterDistance($0, endpoint) > 35 }) ?? true,
              let network = localRoadNetwork,
              let returnPath = network.confirmedDeadEndReturn(at: endpoint,
                  incomingHeading: bearing(points[points.count - 2], endpoint)) else { return false }
        lastAutomaticReversalUptime = ProcessInfo.processInfo.systemUptime
        lastAutomaticReversalDistance = accumulated
        automaticDeadEnds.append(endpoint)
        if automaticDeadEnds.count > 32 { automaticDeadEnds.removeFirst() }
        performUTurn(confirmedReturn: returnPath)
        return true
    }

    private func futureRoad(from rider: CLLocationCoordinate2D, horizon: Double = 320) -> [CLLocationCoordinate2D] {
        var future = [rider]
        var total = 0.0
        for q in points.dropFirst(index + 1) {
            if let last = future.last {
                let length = meterDistance(last, q)
                if length < 0.2 { continue }
                total += length
            }
            future.append(q)
            if total >= horizon { break }
        }
        return future
    }

    private func signalGeometry(_ branch: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        let samples = sampledRoad(branch, spacing: 5)
        return Array(samples.prefix(22))
    }

    /// Identify a conflicting corner before it is crossed, even when the
    /// downloaded street graph is temporarily missing. This is a guard only:
    /// an actual alternative still has to be provided by a routing service.
    private func firstConflictingCorner(desired: IndoorTurnDirection) -> (Double, CLLocationCoordinate2D, Double)? {
        let along = flightRouteAlong
        guard let total = routeDistances.last, points.count > 2,
              points.count == routeDistances.count else { return nil }
        for i in max(1, index)..<(points.count - 1) {
            let d = routeDistances[i]
            if d < along - 0.5 { continue }
            if d > along + 260 { break }
            guard let before = coordinateAtDistance(max(0, d - 14)),
                  let after = coordinateAtDistance(min(total, d + 14)),
                  meterDistance(before, points[i]) > 4,
                  meterDistance(points[i], after) > 4 else { continue }
            let approach = bearing(before, points[i])
            let change = signedHeadingChange(approach, bearing(points[i], after))
            if let planned = IndoorTurnDirection.classify(change), planned != .straight,
               planned != desired {
                return (d, points[i], approach)
            }
        }
        return nil
    }

    /// The green route is sampled from the installed ride polyline itself.
    /// The OSM candidate/preview is never rendered as confirmed geometry.
    private func committedSignalGeometry(at distance: Double) -> [CLLocationCoordinate2D] {
        guard let total = routeDistances.last, distance >= 0, distance <= total,
              points.count == routeDistances.count,
              let start = coordinateAtDistance(distance) else { return [] }
        let end = min(total, distance + 105)
        var path = [start]
        for i in points.indices where routeDistances[i] > distance && routeDistances[i] < end {
            if let last = path.last, meterDistance(last, points[i]) > 0.2 { path.append(points[i]) }
        }
        if let last = path.last, let finish = coordinateAtDistance(end), meterDistance(last, finish) > 0.2 {
            path.append(finish)
        }
        return signalGeometry(path)
    }

    private func confirmExistingOSMBranch(_ branch: IndoorRoadNetwork.Branch,
                                         junctionID: Int64,
                                         future: [CLLocationCoordinate2D],
                                         along: Double, silent: Bool = false) -> Bool {
        // A shared 40 m prefix does not prove which ring exit is selected.
        guard branch.roundabout == nil,
              IndoorRouteCommitPolicy.matchesDeparture(route: future,
                junctionAhead: branch.distanceAhead, branch: branch.coordinates),
              let total = routeDistances.last else { return false }
        let junctionDistance = along + branch.distanceAhead
        guard junctionDistance + 8 <= total else { return false }
        let geometry = committedSignalGeometry(at: junctionDistance)
        guard geometry.count > 1 else { return false }
        turnHoldDistance = nil
        waitingOrdinaryJunctionID = nil
        silentVerifiedStraight = silent
        activeTurnJunction = junctionID
        activeTurnDistance = junctionDistance
        turnCompletionDistance = min(total, junctionDistance + 12)
        signalPaths = [geometry]
        straightRequested = false
        selectedTurnID = nil
        message = ""
        return true
    }

    private func tryPendingRoadTurn(at rider: CLLocationCoordinate2D) {
        guard !routing else { return }
        let now = Date()
        guard now.timeIntervalSince(lastJunctionCheck) >= 0.30 else { return }
        lastJunctionCheck = now
        let future = futureRoad(from: rider, horizon: 450)
        let along = flightRouteAlong
        let decisionRange = min(380, max(260, speed / 3.6 * 15))
        let network = localRoadNetwork.flatMap {
            meterDistance($0.center, rider) < $0.coverageRadius - 70 ? $0 : nil
        }
        let junctions = network?.junctions(on: future, approachHeading: heading,
                            maximumAhead: decisionRange, branchLength: 200) ?? []
        let upcoming = junctions.filter {
            $0.id != lastPassedJunction || $0.distanceAhead > 40
        }
        // Do not select a later ordinary junction through the first ring.
        let eligible: [IndoorRoadNetwork.Junction]
        if let waitingOrdinaryJunctionID {
            guard let held = upcoming.first(where: { $0.id == waitingOrdinaryJunctionID && !$0.isRoundabout }) else {
                nearbyTurns = []
                message = "Straßenfortsetzung wird erneut geprüft."
                return
            }
            eligible = [held]
        } else if let ringIndex = upcoming.firstIndex(where: { $0.isRoundabout }) {
            eligible = Array(upcoming.prefix(through: ringIndex))
        } else { eligible = upcoming }
        let choices = eligible.flatMap { junction in
            junction.allBranches.filter { !isRejected($0) }.map {
                TurnOption(junction: junction, branch: $0)
            }
        }
        // Update the visible neighborhood and branch list even while a
        // previously selected turn or a recovery maneuver is being ridden.
        nearbyTurns = choices
        guard recoveryUntil == nil,
              turnCompletionIndex == nil, turnCompletionDistance == nil else { return }
        let desired = pendingTurn.map { IndoorTurnDirection(command: $0) }
        let firstRing = eligible.first(where: { $0.isRoundabout })
        if let waitingRoundaboutID,
           firstRing?.id != waitingRoundaboutID {
            // Coverage loss or an ambiguous graph must not release an armed hold.
            message = "Kreisverkehr – Einfahrt wird erneut geprüft."
            return
        }
        if let ring = firstRing {
            let earlierMatch = eligible.prefix(while: { !$0.isRoundabout }).contains { junction in
                desired.map { direction in junction.allBranches.contains {
                    $0.direction == direction && !isRejected($0)
                }} ?? false
            }
            let explicitRing = desired != nil && (!earlierMatch || waitingRoundaboutID == ring.id)
            let automaticRing = desired == nil && mode == .free && !guided &&
                !hasRideDestination && !continuationPending && eligible.first?.id == ring.id
            if explicitRing || automaticRing {
                waitingRoundaboutID = ring.id
                turnHoldDistance = along + max(0, ring.distanceAhead - 1)
                let direction = desired ?? .straight
                if let branch = ring.branches[direction],
                   commitRoadBranch(branch, junctionID: ring.id, from: rider,
                                    automaticStraight: automaticRing) {
                    straightRequested = false
                    selectedTurnID = nil
                    message = ""
                } else {
                    signalPaths = []
                    message = "Kreisverkehr – passende Ausfahrt nicht bestätigt. Richtung wählen."
                }
                return
            }
        }
        if pendingTurn != nil, let network, let nextT = eligible.first(where: { $0.isT }) {
            prepareJunctionBranches(nextT, network: network)
        }

        if straightRequested {
            let strictFree = mode == .free && !guided && !hasRideDestination
            if let junction = eligible.first {
                let straight = strictFree
                    ? junction.verifiedStraight.flatMap { isRejected($0) ? nil : $0 }
                    : junction.allBranches.first { $0.direction == .straight && !isRejected($0) }
                if let straight {
                    if confirmExistingOSMBranch(straight, junctionID: junction.id, future: future, along: along) { return }
                    let branch = network?.bufferedBranch(at: junction, branch: straight,
                        length: hasRideDestination ? IndoorRouteCommitPolicy.guidedBufferMeters(speedKmh: speed) : 1150,
                        verifiedOnly: strictFree) ?? straight
                    pendingTurn = 0
                    if commitRoadBranch(branch, junctionID: junction.id, from: rider) {
                        straightRequested = false
                        message = ""
                        return
                    }
                }
                // Do not cross a conflicting exit until OSM geometry has
                // actually been installed. The trainer's resistance is unchanged.
                turnHoldDistance = along + max(0, junction.distanceAhead - 1)
                signalPaths = []
                message = straight == nil ? "Geradeaus nicht bestätigt – Richtung wählen." : "Geradeaus wird geprüft."
                if strictFree {
                    waitingOrdinaryJunctionID = junction.id
                } else if straight == nil {
                    requestTurnFallback(anchorDistance: along + junction.distanceAhead,
                        anchor: junction.coordinate, approach: junction.approachHeading, direction: .straight)
                }
                return
            }
            if let (distance, corner, approach) = firstConflictingCorner(desired: .straight) {
                turnHoldDistance = max(along, distance - 1)
                if strictFree {
                    message = "Geradeaus wird anhand des Straßengraphen geprüft."
                    refreshRoadNetwork(at:rider)
                } else {
                    requestTurnFallback(anchorDistance: distance, anchor: corner,
                        approach: approach, direction: .straight)
                }
            }
            return
        }
        if let side = pendingTurn {
            let desired = IndoorTurnDirection(command: side)
            junctionWarning = false
            guard network != nil else {
                // Coverage refresh is not a cancellation of rider intent.
                return
            }
            let matching = choices.filter { $0.branch.direction == desired }
            if selectedTurnID == nil { selectedTurnID = matching.first?.id }
            if let selected = matching.first(where: { $0.id == selectedTurnID }) {
                // Immediately commit the exact connected OSM branch, before
                // another simulation tick can cross it at high demo speed.
                turnHoldDistance = along + max(0, selected.branch.distanceAhead - 1)
                if confirmExistingOSMBranch(selected.branch, junctionID: selected.junction.id,
                                            future: future, along: along) { return }
                let branch = network?.bufferedBranch(at: selected.junction,
                    branch: selected.branch, length: hasRideDestination ? IndoorRouteCommitPolicy.guidedBufferMeters(speedKmh: speed) : 1150) ?? selected.branch
                if commitRoadBranch(branch, junctionID: selected.junction.id, from: rider) {
                    selectedTurnID = nil
                    message = ""
                } else {
                    signalPaths = []
                    message = "OSM-Abbiegung noch nicht bestätigt"
                }
                return
            }
            // Never silently switch to another selected intersection or claim
            // green when a graph refresh temporarily removes the requested exit.
            signalPaths = []
            message = "OSM-Abbiegung wird gesucht"
            return
        }

        // Guided: respect the published goal route. Free: correct the
        // provisional buffer before a junction when straight is available.
        // Never set a fake manual signal or choose a random side.
        if waitingOrdinaryJunctionID == nil { turnHoldDistance = nil }
        junctionWarning = false
        signalPaths = []
        if mode == .free, !guided, !hasRideDestination, !continuationPending, let network,
           let junction = eligible.first, !junction.isRoundabout,
           junction.distanceAhead <= max(100, speed / 3.6 * 3) || waitingOrdinaryJunctionID == junction.id {
            let target = along + max(0, junction.distanceAhead - 1)
            let held = waitingOrdinaryJunctionID == junction.id ? turnHoldDistance : nil
            waitingOrdinaryJunctionID = junction.id
            turnHoldDistance = max(along, min(held ?? target, target))
            guard let straight = junction.verifiedStraight, !isRejected(straight) else {
                message = "Geradeaus nicht eindeutig bestätigt – Richtung wählen."
                return
            }
            if confirmExistingOSMBranch(straight, junctionID: junction.id, future: future, along: along, silent: true) {
                return
            }
            let branch = network.bufferedBranch(at: junction, branch: straight, length: 1_150,
                                                verifiedOnly: true) ?? straight
            if let end = branch.coordinates.last,
               automaticDeadEnds.contains(where: { meterDistance($0, end) <= 8 }) {
                message = "Geradeaus führt zurück – Richtung wählen."
                return
            }
            if !commitRoadBranch(branch, junctionID: junction.id, from: rider, automaticStraight: true) {
                message = "Geradeaus wird geprüft – Richtung wählen."
            }
        }
    }

    @discardableResult
    private func commitRoadBranch(_ branch: IndoorRoadNetwork.Branch, junctionID: Int64?,
                                  from rider: CLLocationCoordinate2D, automaticStraight: Bool = false) -> Bool {
        guard branch.coordinates.count > 1, !isRejected(branch), recoveryUntil == nil else { return false }
        let direction: Double
        if automaticStraight {
            guard mode == .free, !guided, !hasRideDestination, !continuationPending, pendingTurn == nil, branch.direction == .straight else { return false }
            direction = 0
        } else {
            guard let requested = pendingTurn,
                  IndoorRouteCommitPolicy.permitsBranchReplacement(
                      requested: IndoorTurnDirection(command: requested),
                      explicitInput: turnReferenceHeading != nil,
                      candidate: branch.direction) else { return false }
            direction = requested
        }
        // A new explicit input supersedes any previous continuation.
        // Old async routing is cancelled atomically after the new path is valid.
        let strictOrdinaryStraight = branch.roundabout == nil && mode == .free && !guided &&
            !hasRideDestination && (automaticStraight || direction == 0)
        let prepared = strictOrdinaryStraight ? nil : preparedBranch(for: branch, junctionID: junctionID)
        let chosenGeometry: [CLLocationCoordinate2D]
        if let prepared, prepared.reachesDestination || roadLength(prepared.coordinates) >= roadLength(branch.coordinates) {
            chosenGeometry = prepared.coordinates
        } else {
            chosenGeometry = branch.coordinates
        }
        guard !IndoorRouteCommitPolicy.junctionBehindRider(branch.junction, rider: rider,
            approachHeading: heading, distanceAhead: branch.distanceAhead) else { return false }
        let junctionAlong = flightRouteAlong + max(0, branch.distanceAhead)
        guard let projectedJunction = coordinateAtDistance(junctionAlong),
              meterDistance(projectedJunction, branch.junction) <= 20,
              let branchStart = chosenGeometry.first,
              meterDistance(branchStart, branch.junction) <= 1,
              chosenGeometry.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { return false }
        var onward = [branch.junction]
        if points.count == routeDistances.count {
            for i in points.indices where routeDistances[i] > junctionAlong + 0.2 {
                if let last = onward.last, meterDistance(last, points[i]) > 0.2 { onward.append(points[i]) }
            }
        }
        var path = [rider]
        if points.count == routeDistances.count, index + 1 < points.count {
            for i in (index + 1)..<points.count {
                if routeDistances[i] >= junctionAlong - 0.2 { break }
                if let last = path.last, meterDistance(last, points[i]) > 0.2 { path.append(points[i]) }
            }
        }
        if let last = path.last, meterDistance(last, branch.junction) > 0.2 { path.append(branch.junction) }
        let junctionDistance = zip(path, path.dropFirst()).reduce(0.0) { $0 + meterDistance($1.0, $1.1) }
        let firstBranchIndex = path.count
        for q in chosenGeometry.dropFirst() {
            if let last = path.last, meterDistance(last, q) > 0.2 { path.append(q) }
        }
        guard path.count > firstBranchIndex else { return false }
        // Do not install an out-and-back spike at the junction merely
        // because a candidate is topologically connected. Intentional
        // manual U-turns use a separate path and do not enter this guard.
        if IndoorRouteCommitPolicy.containsShortRetrace(Array(path.prefix(firstBranchIndex + 3))) {
            return false
        }

        let destination = activeRideDestination
        let alreadyRoutedToGoal: Bool
        if let destination, let end = path.last {
            alreadyRoutedToGoal = meterDistance(end, destination) <= 20 ||
                (prepared?.reachesDestination == true && meterDistance(end, destination) <= 35)
        } else {
            alreadyRoutedToGoal = false
        }
        let onwardReachesGoal = destination.map { goal in
            !continuationPending && onward.last.map { meterDistance($0, goal) <= 35 } == true
        } ?? false
        branchRecovery = alreadyRoutedToGoal || branch.roundabout != nil ? nil : BranchRecovery(
            junctionIndex: firstBranchIndex - 1, junction: branch.junction,
            first: branch.coordinates[1], onward: onward, junctionID: junctionID,
            onwardReachesGoal: onwardReachesGoal)
        let wide = wantsWideTurn
        cancelTurnFallback()
        cancelFreeRoute()
        // The rejected branch and every in-flight speculative response are
        // discarded only AFTER the chosen geometry has been copied.
        cancelJunctionPreload()
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationDestination = destination
        continuationSide = direction
        continuationWide = wide
        continuationPending = destination != nil && !alreadyRoutedToGoal
        lastContinuationAttempt = .distantPast
        continuationFailure = nil; continuationFailures = 0
        goalBufferEndpoints = []
        reversalReturnPath = []
        points = path
        index = 0; carry = 0
        turnCompletionIndex = nil
        if branch.roundabout != nil, chosenGeometry.count >= 3 {
            // Measure the exact installed arc and the first outside edge in
            // the same distance basis as flightRouteAlong.
            let ringDistance = roadLength(Array(chosenGeometry.dropLast()))
            let outside = meterDistance(chosenGeometry[chosenGeometry.count - 2],
                                        chosenGeometry[chosenGeometry.count - 1])
            turnCompletionDistance = junctionDistance + ringDistance + min(12, outside)
        } else {
            turnCompletionDistance = junctionDistance + min(12, roadLength(chosenGeometry))
        }
        activeRoundabout = branch.roundabout != nil
        waitingRoundaboutID = nil
        waitingOrdinaryJunctionID = nil
        silentVerifiedStraight = false
        turnHoldDistance = nil
        activeTurnJunction = junctionID
        activeTurnDistance = junctionDistance
        junctionWarning = false
        blinkDirection = direction
        traveledLine = []; lastLineIndex = -1
        resetRoutePanoramas(base: accumulated)
        // The confirmation and highlighted line now refer to the SAME route
        // consumed by advance(), the minimap and the 3D terrain renderer.
        signalPaths = automaticStraight ? [] : [committedSignalGeometry(at: junctionDistance)]
        if let endpoint = path.last {
            if let destination {
                if continuationPending { prepareRoadContinuation(from: endpoint, to: destination) }
            } else {
                extendRoad(from: endpoint)
            }
        }
        return true
    }

    private func requestTurnFallback(anchorDistance: Double, anchor: CLLocationCoordinate2D,
                                     approach: Double, direction: IndoorTurnDirection,
                                     strictDeparture: Bool = true) {
        guard turnFallbackTask == nil, Date().timeIntervalSince(lastTurnFallback) >= 4 else { return }
        lastTurnFallback = Date()
        let generation = turnFallbackGeneration
        turnFallbackTask = Task { @MainActor in
            defer { if turnFallbackGeneration == generation { turnFallbackTask = nil } }
            for length in [90.0, 170.0, 320.0] {
                guard !Task.isCancelled, turnFallbackGeneration == generation,
                      pendingTurn == direction.command else { return }
                let probe = projected(anchor, meters: length, bearing: approach + direction.command)
                guard let raw = try? await osmCyclingPath(from: anchor, to: probe),
                      let first = raw.first, raw.count > 1, meterDistance(first, anchor) <= 12 else { continue }
                let road = [anchor] + raw
                let samples = sampledRoad(road, spacing: 6)
                var observed: IndoorTurnDirection?
                for q in samples.dropFirst() where meterDistance(anchor, q) >= 8 {
                    let change = signedHeadingChange(approach, bearing(anchor, q))
                    guard let detected = IndoorTurnDirection.classify(change) else { break }
                    if strictDeparture || direction == .straight || detected != .straight {
                        observed = detected
                        break
                    }
                    if meterDistance(anchor, q) > 140 { break }
                }
                guard observed == direction,
                      detourIsForward(road, initialHeading: approach,
                                     forbidden: Array(detourHistory.suffix(300))),
                      !Task.isCancelled, turnFallbackGeneration == generation,
                      let rider = riderPosition ?? current,
                      flightRouteAlong <= anchorDistance + 1 else { continue }
                let branch = IndoorRoadNetwork.Branch(junction: anchor,
                    distanceAhead: max(0, anchorDistance - flightRouteAlong), coordinates: road,
                    direction: direction)
                if commitRoadBranch(branch, junctionID: nil, from: rider) {
                    straightRequested = false
                    message = ""
                    return
                }
            }
            if turnFallbackGeneration == generation, turnHoldDistance != nil {
                message = "Gewählte Abbiegung nicht verfügbar"
            }
        }
    }

    // Only the simulated route is rerouted. The actual choice to turn has
    // already been made on the local street graph; no modal confirmation.
    private func prepareRoadContinuation(from endpoint: CLLocationCoordinate2D,
                                         to destination: CLLocationCoordinate2D) {
        guard continuationTask == nil, continuationPending, !points.isEmpty else { return }
        let now = Date()
        let cooldown = min(30.0, 3.0 * pow(2.0, Double(min(continuationFailures, 3))))
        guard now.timeIntervalSince(lastContinuationAttempt) >= cooldown else { return }
        lastContinuationAttempt = now
        let generation = continuationGeneration
        let routeAtRequest = points
        let exitHeading = routeAtRequest.count > 1 ?
            bearing(routeAtRequest[routeAtRequest.count - 2], endpoint) : heading
        let side = continuationSide
        let wide = continuationWide
        let remainingDistance = meterDistance(endpoint, destination)
        // The goal is immutable during retries. A manually selected branch
        // is the only authorization to replace the preceding route.
        continuationTask = Task { @MainActor in
            defer { if continuationGeneration == generation { continuationTask = nil } }
            var stopLists: [([CLLocationCoordinate2D], Double?)] = [
                ([endpoint, destination], exitHeading),
                ([endpoint, destination], nil)
            ]
            if remainingDistance > 400, abs(side) > 1 {
                let goalBearing = bearing(endpoint, destination)
                let middle = projected(endpoint, meters: remainingDistance * 0.5, bearing: goalBearing)
                let offset = min(3000, max(180, remainingDistance * (wide ? 0.22 : 0.08)))
                for factor in [0.55, 1.0] {
                    stopLists.append(([endpoint, projected(middle, meters: offset * factor,
                                                          bearing: goalBearing + side), destination], exitHeading))
                }
            }
            var failure = "Keine vorwärts anschließende OSM-Route gefunden"
            do {
                let provider = try ValhallaRouteProvider(endpointString: localValhallaEndpoint)
                for (stops, headingHint) in stopLists {
                    guard !Task.isCancelled, continuationGeneration == generation else { return }
                    let plans: [RideRoutePlan]
                    do {
                        plans = try await provider.routes(
                            stops: stops.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) },
                            destinationName: "Ziel",
                            profile: BicycleRoutingProfile(rawValue: localRoutingProfile) ?? .balanced,
                            bikeKind: nil, alternateCount: stops.count == 2 ? 2 : 0,
                            departureHeading: headingHint
                        )
                    } catch {
                        guard !Task.isCancelled, continuationGeneration == generation else { return }
                        failure = error.localizedDescription
                        // A server or transport failure is not proof of a
                        // dead end. Retry later rather than flooding it.
                        if (error as? URLError) != nil { break }
                        let ns = error as NSError
                        if ns.code == 429 || (500...599).contains(ns.code) { break }
                        continue
                    }
                    guard !Task.isCancelled, continuationGeneration == generation else { return }
                    for plan in plans {
                        let road = plan.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                        guard IndoorRouteCommitPolicy.validGoalContinuation(prefix: routeAtRequest,
                                  candidate: road, goal: destination, departureHeading: exitHeading),
                              let joined = IndoorRouteCommitPolicy.appendContinuation(
                                  current: points, requestedPrefix: routeAtRequest, start: endpoint,
                                  continuation: road, maximumJoinGap: 25) else { continue }
                        // Same prefix, same live index/carry, same destination.
                        // A later legitimate rejoin is not a forbidden U-turn.
                        points = joined
                        continuationPending = false
                        continuationFailure = nil; continuationFailures = 0
                        goalBufferEndpoints = []
                        branchRecovery = nil
                        resetRoutePanoramas(base: routeBaseMeters)
                        message = ""
                        return
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            guard !Task.isCancelled, continuationGeneration == generation else { return }
            continuationFailures += 1
            continuationFailure = failure
            message = "OSM-Zielroute: " + failure + " · Neuer Versuch"
        }
    }

    private func configureGearSelection(_ gearing: BikeGearing) {
        endRoadTrainerControl("Fahrradübersetzung neu geladen")
        cancelGearInputs()
        rideGearRatios = gearing.resolvedRatios
        gearControl = try? IndoorGearControl(ratios: gearing.resolvedRatios,
            selectedGear: max(1, (gearing.gearCount + 1) / 2))
        gearHUD = nil
    }

    private func refreshRideProfileMass() {
        // Read persisted values only; never change sensor preferences or
        // trainer ownership while presenting the ride setup.
        updateRideProfileMass(rider: try? RiderProfileStore.load(), bike: try? BikeProfileStore.load())
    }

    private func updateRideProfileMass(rider: RiderProfile?, bike: BikeProfileLibrary?) {
        let resolution = rider?.resolvedMass(bikeWeight: bike?.activeProfile?.bikeWeightKilograms)
        rideProfileMassKg = resolution?.kilograms
        if let resolution {
            rideProfileMassNote = String(format: "%.1f kg · %@", resolution.kilograms,
                resolution.usesAssumedBikeWeight ? "Fahrer + Gepäck; Rad: 10 kg angenommen" : "Fahrer + Rad + Gepäck")
        } else {
            rideProfileMassNote = String(format: "%.1f kg · Modellannahme, Profilgewicht fehlt", physicsMassKg)
        }
    }

    private var roadTrainerRideIssue: String? {
        guard fullscreen, running, !demo, scenePhase == .active else {
            return "Für eine laufende Fahrt mit Sensordaten verfügbar"
        }
        if let issue = roadTrainerMotionIssue { return issue }
        guard gearControl != nil else { return "Gültige Fahrradübersetzung erforderlich" }
        if sensors.roadTrainerUsesSimulation || sensors.roadTrainerUsesResistance {
            // Simulation and relative resistance need no invented cadence or
            // rider mass. The hub checks the selected trainer's capabilities,
            // range and fresh telemetry before either mode can write.
            return currentRoadTrainerSimulation() == nil ? "Ungültige Gangübersetzung" : nil
        }
        guard rideProfileMassKg != nil else { return "Fahrergewicht im Profil ergänzen" }
        guard rideWheelCircumferenceMeters != nil, gearControl != nil else {
            return "Fahrradprofil mit Radumfang und Übersetzung erforderlich"
        }
        guard sensors.roadTrainerCadenceRPM != nil else { return "Frische Kadenz vom Sensor erforderlich" }
        guard sensors.roadTrainerPowerWatts != nil else { return "Frische Leistung vom Sensor erforderlich" }
        return nil
    }

    private var roadTrainerMotionIssue: String? {
        guard !routing, !roadRecoveryPending,
              let motion = roadTrainerLastMotionUptime,
              (0...0.5).contains(ProcessInfo.processInfo.systemUptime - motion) else {
            return "Warte auf eine nutzbare Strecke bzw. Videowiedergabe"
        }
        return !sensors.roadTrainerUsesSimulation && !sensors.roadTrainerUsesResistance && routeGrade == nil
            ? "Steigung unbekannt" : nil
    }

    private func currentRoadTrainerSimulation() -> RoadTrainerSimulationLoad.Output? {
        guard let gear = gearControl, let minimum = rideGearRatios.min(),
              let maximum = rideGearRatios.max() else { return nil }
        return try? RoadTrainerSimulationLoad.output(grade: routeGrade,
            gearRatio: gear.ratio, minimumRatio: minimum, maximumRatio: maximum)
    }

    private func relativeRoadTrainerResistance(_ load: RoadTrainerSimulationLoad.Output) -> Double {
        // Reuse the bounded gear/route model only as a relative 0...1 position.
        // This is neither measured resistance, calibrated torque nor real grade.
        min(1, max(0, load.requestedGradePercent / RoadTrainerSimulationLoad.maximumGradePercent))
    }

    private func currentRoadTrainerLoad() -> IndoorTrainerLoadModel.Output? {
        guard let mass = rideProfileMassKg, let wheel = rideWheelCircumferenceMeters,
              let gear = gearControl, let cadence = sensors.roadTrainerCadenceRPM else { return nil }
        // SensorHub validates the original BLE receive timestamp with its
        // monotonic <=2 s policy. Polling here never refreshes that timestamp.
        return try? IndoorTrainerLoadModel.output(.init(totalMassKg: mass,
            virtualSpeedMetersPerSecond: powerPhysics.metersPerSecond,
            grade: routeGrade, wheelCircumferenceMeters: wheel,
            gearRatio: gear.ratio, cadenceRPM: cadence, cadenceAge: 0,
            rollingCoefficient: physicsCrr, dragArea: physicsCdA,
            airDensity: powerPhysics.airDensity, efficiency: powerPhysics.efficiency))
    }

    private func beginRoadTrainerControl() {
        guard !demo, proAccess.allows(indoorProFeature) else { return }
        guard roadTrainerRideIssue == nil, let gear = gearControl else { return }
        let relativeMode = sensors.roadTrainerUsesSimulation || sensors.roadTrainerUsesResistance
        let simulation = relativeMode ? currentRoadTrainerSimulation() : nil
        let load = relativeMode ? nil : currentRoadTrainerLoad()
        guard simulation != nil || load != nil else { return }
        let session = UUID()
        // The hub chooses a supported control mode for this selected trainer.
        // An unavailable mode never changes the chosen device or session.
        guard sensors.beginRoadTrainerControl(session: session) else { return }
        roadTrainerSession = session
        if sensors.roadTrainerUsesSimulation, let simulation {
            sensors.updateRoadTrainerSimulation(session: session, requestedGrade: simulation.requestedGradePercent,
                                                gear: gear.selectedGear)
        } else if sensors.roadTrainerUsesResistance, let simulation {
            sensors.updateRoadTrainerResistance(session: session,
                requestedFraction: relativeRoadTrainerResistance(simulation), gear: gear.selectedGear)
        } else if let load {
            sensors.updateRoadTrainerPower(session: session, requestedWatts: load.requestedWatts,
                                          gear: gear.selectedGear)
        }
    }

    private func consumeRoadTrainerStartIntent() {
        guard roadTrainerStartIntent.isPending else { return }
        guard !demo, proAccess.allows(indoorProFeature) else {
            roadTrainerStartIntent.cancel()
            return
        }
        guard roadTrainerSession == nil, sensors.roadTrainerSession == nil else {
            roadTrainerStartIntent.cancel()
            return
        }
        guard roadTrainerStartIntent.consume(selectedTrainer: sensors.trainerDeviceID,
            rideIsActive: fullscreen && running && !demo && scenePhase == .active,
            prerequisitesReady: roadTrainerRideIssue == nil && sensors.roadTrainerAvailabilityIssue == nil) != nil else { return }
        // Consumed before requesting control. Reconnects, rejected commands,
        // pauses and later telemetry cannot re-arm this user's start action.
        beginRoadTrainerControl()
    }

    private func requestRoadTrainerControl() {
        guard proAccess.allows(indoorProFeature) else {
            showingProHint = true
            return
        }
        guard fullscreen, running, !demo, scenePhase == .active,
              roadTrainerSession == nil, sensors.roadTrainerSession == nil else { return }
        roadTrainerStartIntent.request(selectedTrainer: sensors.trainerDeviceID)
        consumeRoadTrainerStartIntent()
    }

    private func updateRoadTrainerLoad() {
        guard let session = roadTrainerSession else { return }
        if fullscreen, running, !demo, scenePhase == .active, let issue = roadTrainerMotionIssue {
            suspendRoadTrainerLoad(issue)
            return
        }
        if let issue = roadTrainerRideIssue {
            endRoadTrainerControl(issue)
            return
        }
        if sensors.roadTrainerUsesSimulation {
            guard let load = currentRoadTrainerSimulation(), let gear = gearControl else {
                endRoadTrainerControl("Ungültige Gangübersetzung – Trainerkopplung beendet")
                return
            }
            var notes: [String] = []
            if !load.gradeKnown { notes.append("Streckenhöhe fehlt · Gangwiderstand aktiv") }
            if load.gradeLimited { notes.append("Trainerlast auf 0–6 % begrenzt") }
            roadTrainerLimitNote = notes.joined(separator: " · ")
            sensors.updateRoadTrainerSimulation(session: session, requestedGrade: load.requestedGradePercent,
                                                gear: gear.selectedGear)
            return
        }
        if sensors.roadTrainerUsesResistance {
            guard let load = currentRoadTrainerSimulation(), let gear = gearControl else {
                endRoadTrainerControl("Ungültige Gangübersetzung – Trainerkopplung beendet")
                return
            }
            roadTrainerLimitNote = load.gradeKnown
                ? "Relativer Widerstand aus Gangwahl und Streckenmodell"
                : "Relativer Gangwiderstand · Streckenhöhe fehlt"
            sensors.updateRoadTrainerResistance(session: session,
                requestedFraction: relativeRoadTrainerResistance(load), gear: gear.selectedGear)
            return
        }
        guard let load = currentRoadTrainerLoad(), let gear = gearControl else {
            endRoadTrainerControl("Lastberechnung ungültig – Trainerkopplung beendet")
            return
        }
        var limits: [String] = []
        if load.gradeLimited { limits.append("Trainer auf 6 % begrenzt") }
        if load.powerLimited { limits.append("Trainer auf 600 W begrenzt") }
        roadTrainerLimitNote = limits.joined(separator: " · ")
        sensors.updateRoadTrainerPower(session: session, requestedWatts: load.requestedWatts,
                                      gear: gear.selectedGear)
    }

    private func suspendRoadTrainerLoad(_ reason: String) {
        roadTrainerLastMotionUptime = nil
        guard let session = roadTrainerSession else { return }
        guard fullscreen, running, !demo, scenePhase == .active else {
            endRoadTrainerControl(reason)
            return
        }
        if sensors.roadTrainerUsesSimulation {
            // Temporary route/video buffering is not a user Stop. Lower to
            // the native flat-road baseline, which still has rolling/air
            // resistance. Never label this as zero watts or a confirmed stop.
            // A new valid frame may resume the acknowledged bounded ramp;
            // explicit Pause, background and disconnect remain terminal.
            roadTrainerLimitNote = "Grundwiderstand angefordert · " + reason
            sensors.updateRoadTrainerSimulation(session: session, requestedGrade: 0,
                                                gear: gearControl?.selectedGear ?? 1)
            return
        }
        if sensors.roadTrainerUsesResistance {
            // The trainer's supported minimum can still apply resistance.
            // A relative zero is not a zero-watt or physical-stop confirmation.
            roadTrainerLimitNote = "Minimalwiderstand angefordert · " + reason
            sensors.updateRoadTrainerResistance(session: session, requestedFraction: 0,
                                                gear: gearControl?.selectedGear ?? 1)
            return
        }
        // A temporary route/video wait requests the lowest valid power, never a made-up
        // flat grade. Only a later valid motion frame can request load again.
        // Pause, background, stale telemetry and Stop remain terminal events.
        roadTrainerLimitNote = "Minimalleistung angefordert · " + reason
        sensors.updateRoadTrainerPower(session: session, requestedWatts: 0,
                                      gear: gearControl?.selectedGear ?? 1)
    }

    private func endRoadTrainerControl(_ reason: String) {
        roadTrainerStartIntent.cancel()
        roadTrainerLastMotionUptime = nil
        roadTrainerLimitNote = ""
        guard let session = roadTrainerSession else { return }
        // Clear our intent immediately. Transport ownership is retained by
        // SensorHub until its stop ACK or explicit recovery is complete.
        roadTrainerSession = nil
        sensors.stopRoadTrainerControl(session: session, reason: reason)
    }

    private var roadTrainerCaption: String {
        if roadTrainerSession != nil {
            let mode = sensors.roadTrainerModeLabel
            if sensors.roadTrainerActive, sensors.roadTrainerUsesSimulation,
               let grade = sensors.roadTrainerConfirmedGrade {
                let pending = sensors.roadTrainerConfirmedGear != gearControl?.selectedGear
                return mode + String(format: " · %.2f %% bestätigt", grade) + (pending ? " · Schalten …" : "")
            }
            if sensors.roadTrainerActive, sensors.roadTrainerUsesResistance,
               let resistance = sensors.roadTrainerConfirmedResistance {
                let pending = sensors.roadTrainerConfirmedGear != gearControl?.selectedGear
                return mode + String(format: " · %.1f bestätigt (relativ)", resistance) +
                    (pending ? " · Schalten …" : "")
            }
            if sensors.roadTrainerActive, !sensors.roadTrainerUsesSimulation, !sensors.roadTrainerUsesResistance,
               let watts = sensors.roadTrainerConfirmedPower {
                let pending = sensors.roadTrainerConfirmedGear != gearControl?.selectedGear
                return mode + " · \(watts) W bestätigt" + (pending ? " · Schalten …" : "")
            }
            return mode + " · warte auf Bestätigung"
        }
        if roadTrainerStartIntent.isPending { return "Trainerkopplung angefordert · warte auf Verbindung/Daten" }
        if sensors.roadTrainerSession != nil { return "Trainerstopp wird bestätigt …" }
        return "Gangvorwahl · Trainer nicht gekoppelt"
    }

    private func cancelGearInputs() {
        gearControl?.cancelAll()
        gearDragDirection = nil
        gearDragOffset = 0
    }

    private func showGearFeedback(_ step: IndoorGearControl.Step) {
        powerHUDWatts = nil
        let count = step.sequenceSteps
        let direction = step.direction == .down ? "runter" : "hoch"
        withAnimation(.easeOut(duration: 0.08)) {
            gearHUD = "\(count) \(count == 1 ? "Gang" : "Gänge") \(direction)"
        }
        gearHUDRevision &+= 1
        RideHaptics.speedStep(increasing: step.direction == .up)
        // Click, drag, hold and accessibility all use this exact load path.
        // The adapter coalesces targets and reports only acknowledged power.
        updateRoadTrainerLoad()
    }

    private func handleIndoorClick(_ input: IndoorClickInput) {
        guard fullscreen, scenePhase == .active else { return }
        let conflicting = input.pressed.contains(.minus) && input.pressed.contains(.plus)
        if conflicting { cancelGearInputs() }
        for event in input.events {
            if event.button == .minus || event.button == .plus {
                if running, !conflicting {
                    let source = "click:\(input.controllerID):\(input.sessionID):\(event.button.rawValue)"
                    switch event.phase {
                    case .down:
                        if let step = gearControl?.handle(source: source,
                            direction: event.button == .minus ? .down : .up, at: input.uptime) {
                            showGearFeedback(step)
                        }
                    case .up:
                        _ = gearControl?.handle(source: source, direction: nil, at: input.uptime)
                    case .longPress: break // Generated on release, never another shift.
                    }
                }
                continue
            }
            guard event.phase == .down, mode != .video else { continue }
            switch event.button {
            case .left, .z: pressDemo(.left)
            case .right, .a: pressDemo(.right)
            case .up: pressDemo(.straight)
            case .down: pressDemo(.uTurn)
            case .y: pressDemo(.zoomIn)
            case .b: pressDemo(.zoomOut)
            case .minus, .plus: break
            }
        }
    }

    private func shiftGearOnce(_ direction: ClickShiftDirection) {
        guard fullscreen, running, scenePhase == .active else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        if let step = gearControl?.handle(source: "screen-step", direction: direction, at: uptime) {
            showGearFeedback(step)
        }
        _ = gearControl?.handle(source: "screen-step", direction: nil, at: uptime)
    }

    private func releaseGearDrag() {
        _ = gearControl?.handle(source: "screen-drag", direction: nil,
                                at: ProcessInfo.processInfo.systemUptime)
        gearDragDirection = nil
        withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) { gearDragOffset = 0 }
    }

    private func changeRidePower(by delta: Double) {
        // A watt adjustment must never implicitly end a measured ride.
        guard demo else { return }
        demoWatts = min(1000, max(0, demoWatts + delta))
        currentPowerWatts = demoWatts
    }

    private func showPowerHUD() {
        gearHUD = nil
        withAnimation(.easeOut(duration: 0.08)) {
            powerHUDWatts = Int(demoWatts.rounded())
        }
        powerHUDRevision &+= 1
    }

    private func powerButton(_ key: DemoKey) {
        guard key == .minus || key == .plus else { return }
        guard demo else {
            shiftGearOnce(key == .minus ? .down : .up)
            return
        }
        let old = demoWatts
        changeRidePower(by: key == .plus ? 25 : -25)
        showPowerHUD()
        RideHaptics.speedStep(increasing: key == .plus)
        if old != demoWatts {
            flashControl(key, completed: true)
        }
    }

    private func changeDetourScale(larger: Bool) {
        guard detourSide != nil else { return }
        detourScale = min(4, max(0.5, detourScale * (larger ? 1.5 : 1 / 1.5)))
        if let p = riderPosition ?? current { extendGuidedDetour(from: p) }
    }

    private func flashControl(_ key: DemoKey, completed: Bool = false) {
        completedControlFlashes[key] = completed
        controlFlashes[key] = Date().addingTimeInterval(0.65)
    }

    // Called only on a committed maneuver, not on the input or each simulation tick.
    private func completeTurnControl(_ key: DemoKey) {
        flashControl(key, completed: true)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func pressDemo(_ key: DemoKey) {
        // Gear inputs are identical in both ride modes. Dedicated watt
        // controls call powerButton directly; detour actions remain explicit.
        if key == .minus || key == .plus { shiftGearOnce(key == .minus ? .down : .up); return }
        RideHaptics.tap()
        switch key {
        case .left: signalTurn(-90)
        case .right: signalTurn(90)
        case .straight: signalTurn(0)
        case .uTurn: manualUTurn()
        case .minus, .plus: return
        case .zoomIn:
            let old = chaseDistance
            chaseDistance = max(12, chaseDistance * 0.8)
            if old != chaseDistance { flashControl(.zoomIn, completed: true) }
        case .zoomOut:
            let old = chaseDistance
            chaseDistance = min(1500, chaseDistance * 1.25)
            if old != chaseDistance { flashControl(.zoomOut, completed: true) }
        }
        if let p = riderPosition ?? current { updateCamera(p) }
    }
    @ViewBuilder private func demoKey(_ key: DemoKey, symbol: String, color: Color = .orange, label: String,
                         powerOnly: Bool = false, symbolSize: CGFloat = 19) -> some View {
        let control = Button {
            if powerOnly { powerButton(key) } else { pressDemo(key) }
        } label: {
            TimelineView(.animation(minimumInterval: 0.1, paused: (controlFlashes[key] ?? .distantPast) <= Date())) { timeline in
                let remaining = (controlFlashes[key] ?? .distantPast).timeIntervalSince(timeline.date)
                let lit = remaining > 0 && Int(remaining * 10) % 2 == 0
                let feedbackColor: Color = completedControlFlashes[key] == true ? .green : .orange
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .semibold))
                    .foregroundStyle(lit ? Color.white : color)
                    .frame(width: 44, height: 44)
                    .modifier(RideGlassControl())
                    .overlay {
                        Circle().strokeBorder(lit ? feedbackColor : Color.clear, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
            }
        }
        .accessibilityLabel(label)
        control.buttonStyle(.plain)
    }

    private func toggleRidePlayback() {
        if !running {
            let requestedRealRide = !demo
            reconcileIndoorAccess()
            guard ProAccessPolicy.canRunIndoor(freeRide: mode == .free, demo: demo,
                state: proAccess.refresh()) else { showingProHint = true; return }
            if requestedRealRide && demo { showingProHint = true; return }
            if !demo { beginRealLibraryTrainingIfNeeded() }
        }
        if !running, mode == .video, let course = realVideoCourse,
           !IndoorVideoMotionPolicy.canResumeRealVideo(current: accumulated, courseEnd: course.distanceMeters) {
            return
        }
        running.toggle()
        if !running { player?.pause() }
    }

    private var speedPauseControl: some View {
        Text(String(format: "%.0f km/h", speed))
            .font(.title.bold().monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if speedDragOrigin != nil || !running {
                    Capsule()
                        .fill(Color.white.opacity(speedDragOrigin != nil ? 0.13 : 0.04))
                        .modifier(RideClearGlass(shape: Capsule()))
                }
            }
            .offset(x: speedDragOffset)
            .scaleEffect(speedDragOrigin == nil ? 1 : 0.97)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { event in
                    if speedDragOrigin == nil {
                        speedDragOrigin = demoWatts
                        speedDragMoved = false
                        speedDragHapticValue = Int(demoWatts.rounded())
                        RideHaptics.tap()
                    }
                    if abs(event.translation.width) > 5 || abs(event.translation.height) > 10 {
                        speedDragMoved = true
                    }
                    guard demo, speedDragMoved, let origin = speedDragOrigin else { return }
                    speedDragOffset = min(22, max(-22, event.translation.width * 0.22))
                    demoWatts = min(1000, max(0, origin + (Double(event.translation.width) / 12).rounded() * 25))
                    currentPowerWatts = demoWatts
                    let next = Int(demoWatts.rounded())
                    if let previous = speedDragHapticValue, next != previous {
                        RideHaptics.speedStep(increasing: next > previous)
                        showPowerHUD()
                    }
                    speedDragHapticValue = next
                }
                .onEnded { _ in
                    if !speedDragMoved { toggleRidePlayback() }
                    speedDragOrigin = nil
                    speedDragMoved = false
                    speedDragHapticValue = nil
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.72)) {
                        speedDragOffset = 0
                    }
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(demo ? "Geschwindigkeit, Demo-Watt, Pause und Weiter" : "Geschwindigkeit, Gangvorwahl, Pause und Weiter")
            .accessibilityValue(String(format: "%.0f km/h, %@", speed, running ? "Fahrt läuft" : "Pausiert"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { RideHaptics.tap(); toggleRidePlayback() }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: powerButton(.plus)
                case .decrement: powerButton(.minus)
                @unknown default: break
                }
            }
    }

    private var speedControlButtons: some View {
        VStack(spacing: 6) {
            if demo {
                HStack(spacing: 12) {
                    demoKey(.minus, symbol: "tortoise.fill", label: "25 Watt weniger", powerOnly: true)
                    demoKey(.plus, symbol: "hare.fill", label: "25 Watt mehr", powerOnly: true)
                }
            }
            cassetteControl
        }
    }

    private var demoGearCaption: String {
        guard running else { return "Demo · Modell-Trittfrequenz —" }
        guard let model = activeDemoDrivetrain,
              let output = model.output(speedMetersPerSecond: powerPhysics.metersPerSecond,
                  requestedWatts: demoWatts, efficiency: powerPhysics.efficiency) else {
            return "Demo · Basismodell · Kadenz unbekannt"
        }
        if let rpm = output.coupledCadenceRPM {
            return String(format: "Modell · %.0f rpm · %.0f W", rpm, output.deliveredCrankPowerWatts)
        }
        if output.driveForceNewtons > 0 {
            return "Modell · Anfahren · 0 W"
        }
        if output.requiredCadenceRPM >= model.maximumModelCadenceRPM && demoWatts > 0 {
            return String(format: "Freilauf · benötigt %.0f rpm · höher schalten", output.requiredCadenceRPM)
        }
        return "Freilauf · keine Antriebsleistung"
    }

    private var cassetteControl: some View {
        VStack(spacing: 3) {
            HStack(spacing: 2) {
                HStack(spacing: 8) {
                    Text("<").font(.headline.bold())
                        .accessibilityHidden(true)
                    VStack(spacing: 2) {
                    Image(systemName: "gearshape.fill").font(.headline)
                    Text("\(gearControl?.selectedGear ?? 1)/\(gearControl?.count ?? 10)")
                        .font(.subheadline.monospacedDigit().bold())
                    }
                    .offset(x: gearDragOffset)
                    Text(">").font(.headline.bold())
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.orange)
                .frame(width: 112, height: 48)
                .clipped()
                .modifier(RideGlyphContrast())
                .modifier(RideClearGlass(shape: Capsule(), interactive: true))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($gearDragActive) { _, active, _ in active = true }
                    .onChanged { event in
                        guard fullscreen, running, scenePhase == .active else { return }
                        let x = event.translation.width
                        gearDragOffset = min(10, max(-10, x * 0.4))
                        let direction: ClickShiftDirection?
                        if x < -14 { direction = .down }
                        else if x > 14 { direction = .up }
                        else if abs(x) < 8 { direction = nil }
                        else { direction = gearDragDirection }
                        guard direction != gearDragDirection else { return }
                        gearDragDirection = direction
                        if let step = gearControl?.handle(source: "screen-drag", direction: direction,
                            at: ProcessInfo.processInfo.systemUptime) {
                            showGearFeedback(step)
                        }
                    }
                    .onEnded { _ in releaseGearDrag() })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(sensors.roadTrainerActive && !demo ? "Virtuelle Gangschaltung" : "Gangvorwahl")
                .accessibilityValue("Gang \(gearControl?.selectedGear ?? 1) von \(gearControl?.count ?? 10)")
                .accessibilityHint(demo ? "Links leichter, rechts schwerer. Nur virtuelle Gangwahl." :
                    (roadTrainerSession == nil ? "Links leichter, rechts schwerer. Trainer koppeln aktiviert die Trainerlast." :
                        "Links leichter, rechts schwerer. Bestätigte Trainerlast wird angezeigt."))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: shiftGearOnce(.up)
                    case .decrement: shiftGearOnce(.down)
                    @unknown default: break
                    }
                }
            }
            Text(demo ? demoGearCaption : roadTrainerCaption)
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.8))
                .frame(width: 156, height: 26).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.8)
            if !demo {
                Button {
                    if roadTrainerSession != nil || roadTrainerStartIntent.isPending {
                        endRoadTrainerControl("Kopplung am Bildschirm beendet")
                    } else { requestRoadTrainerControl() }
                } label: {
                    Label(roadTrainerSession != nil ? "Trainer stoppen" :
                            (roadTrainerStartIntent.isPending ? "Kopplung abbrechen" : "Trainer koppeln"),
                          systemImage: roadTrainerSession != nil || roadTrainerStartIntent.isPending ? "stop.fill" : "link")
                        .font(.caption.bold()).frame(width: 156).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(roadTrainerSession == nil ? Color.orange : Color.red)
                .modifier(RideClearGlass(shape: Capsule(), interactive: true))
                .disabled(roadTrainerSession == nil && !roadTrainerStartIntent.isPending &&
                    (!fullscreen || !running || scenePhase != .active || sensors.roadTrainerSession != nil))
                if roadTrainerSession == nil {
                    Text(sensors.trainerDeviceID == nil ? "Trainer fehlt · im Sensorbereich verbinden" :
                            (roadTrainerRideIssue ?? sensors.roadTrainerAvailabilityIssue ?? sensors.roadTrainerStatus))
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.85))
                        .frame(width: 156).multilineTextAlignment(.center).lineLimit(3)
                }
            }
        }
        .opacity(running ? 1 : 0.55)
    }

    private var demoControls: some View {
        // Real layout rows, not overlapping offsets. Every circular button
        // has a 44-point target and at least 10 points of separation.
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                demoKey(.zoomOut, symbol: "minus.magnifyingglass", label: "Herauszoomen")
                demoKey(.zoomIn, symbol: "plus.magnifyingglass", label: "Hineinzoomen")
            }
            demoKey(.straight, symbol: "arrow.up", label: "Geradeaus / Abbiegung abbrechen", symbolSize: 21.5)
            HStack(spacing: 44) {
                demoKey(.left, symbol: "arrow.left", label: "Links abbiegen", symbolSize: 21.5)
                demoKey(.right, symbol: "arrow.right", label: "Rechts abbiegen", symbolSize: 21.5)
            }
            demoKey(.uTurn, symbol: "arrow.uturn.down", label: "180 Grad wenden", symbolSize: 21.5)
            speedControlButtons
        }
        .fixedSize(horizontal: true, vertical: false)
    }
    private func resetPanoramaBuffer() {
        panoramaGeneration = UUID()
        panoramaTask?.cancel()
        preloadTask?.cancel()
        panoramaTask = nil
        preloadTask = nil
        panoramaCache.removeAll()
        unavailableSlots.removeAll()
        lastPresentedSlot = nil
        panoramaImage = nil
        previousPanorama = nil
    }
    private func resetRoutePanoramas(base: Double) {
        resetPanoramaBuffer()
        routeBaseMeters = base
        currentSlot = 0
        rebuildFlightRouteGeometry()
    }

    private func rebuildFlightRouteGeometry() {
        routeDistances = []
        var total = 0.0
        for i in points.indices {
            if i > 0 {
                let a = points[i - 1], b = points[i]
                total += CLLocation(latitude: a.latitude, longitude: a.longitude)
                    .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
            }
            routeDistances.append(total)
        }
        flightRoute = mode != .video && points.count > 1 ?
            IndoorFlightRoute(coordinates: points, distances: routeDistances) : nil
        syncRoadElevationGeometry()
    }
    private func coordinateAtDistance(_ distance: Double) -> CLLocationCoordinate2D? {
        guard points.count == routeDistances.count, let total = routeDistances.last,
              distance >= 0, distance <= total else { return nil }
        var low = 0, high = routeDistances.count - 1
        while low < high {
            let mid = low + (high - low) / 2
            if routeDistances[mid] < distance { low = mid + 1 } else { high = mid }
        }
        let end = low
        if end == 0 { return points.first }
        let start = end - 1
        let span = routeDistances[end] - routeDistances[start]
        let t = span > 0 ? (distance - routeDistances[start]) / span : 0
        let a = points[start], b = points[end]
        return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                      longitude: a.longitude + (b.longitude - a.longitude) * t)
    }
    private func requestPanorama(_ p: CLLocationCoordinate2D) {
        guard mode != .video, fullscreen || running,
              visualMode == .automatic || visualMode == .panorama else { return }
        // Panorama samples are indexed by horizontal route geometry, not
        // physical road distance (which includes the slope).
        let slot = max(0, Int(flightRouteAlong / panoramaSpacing))
        currentSlot = slot
        panoramaCache = panoramaCache.filter { $0.key >= slot && $0.key <= slot + panoramaHorizon }
        unavailableSlots = unavailableSlots.filter { $0 >= slot && $0 <= slot + panoramaHorizon }
        if let image = panoramaCache[slot], lastPresentedSlot != slot {
            presentPanorama(image, slot: slot)
        } else if unavailableSlots.contains(slot), visualMode == .automatic {
            panoramaImage = nil
            previousPanorama = nil
        }
        let generation = panoramaGeneration
        // Current image has priority; at most one current request plus one sequential preloader.
        if panoramaCache[slot] == nil, !unavailableSlots.contains(slot), panoramaTask == nil {
            panoramaTask = Task { @MainActor in
                let image = await loadPanorama(coordinateAtDistance(Double(slot) * panoramaSpacing) ?? p)
                guard !Task.isCancelled, panoramaGeneration == generation else { return }
                panoramaTask = nil
                guard slot >= currentSlot, slot <= currentSlot + panoramaHorizon else { return }
                if let image {
                    panoramaCache[slot] = image
                    if slot == currentSlot { presentPanorama(image, slot: slot) }
                } else {
                    unavailableSlots.insert(slot)
                    if slot == currentSlot && visualMode == .automatic {
                        panoramaImage = nil
                        previousPanorama = nil
                    }
                }
            }
        }
        guard preloadTask == nil else { return }
        preloadTask = Task { @MainActor in
            defer { if panoramaGeneration == generation { preloadTask = nil } }
            for next in (slot + 1)...(slot + panoramaHorizon) {
                guard !Task.isCancelled, panoramaGeneration == generation else { return }
                guard next > currentSlot, next <= currentSlot + panoramaHorizon,
                      panoramaCache[next] == nil, !unavailableSlots.contains(next),
                      let coordinate = coordinateAtDistance(Double(next) * panoramaSpacing) else { continue }
                let image = await loadPanorama(coordinate)
                guard !Task.isCancelled, panoramaGeneration == generation else { return }
                if next >= currentSlot, next <= currentSlot + panoramaHorizon {
                    if let image {
                        panoramaCache[next] = image
                        if next == currentSlot { presentPanorama(image, slot: next) }
                    } else { unavailableSlots.insert(next) }
                }
                // Yield between requests rather than flooding the Apple service.
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }
    private func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let delta = (b.longitude - a.longitude) * .pi / 180
        return (atan2(sin(delta) * cos(lat2), cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(delta)) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    private var current: CLLocationCoordinate2D? {
        points.indices.contains(index) ? points[index] : freeCoordinate
    }
    private func updateCamera(_ p: CLLocationCoordinate2D) {
        riderPosition = p
        if running && mode != .video {
            if let last = traveledRoadHistory.last {
                if meterDistance(last, p) >= 3 { traveledRoadHistory.append(p) }
            } else { traveledRoadHistory.append(p) }
            if traveledRoadHistory.count > 18000 {
                traveledRoadHistory.removeFirst(traveledRoadHistory.count - 18000)
            }
        }
        if running && (mode == .route || guided) {
            if let last = detourHistory.last {
                if meterDistance(last, p) >= 5 { detourHistory.append(p) }
            } else { detourHistory.append(p) }
            if !originalGuidedPath.isEmpty {
                let upper = min(originalGuidedPath.count - 1, originalProgressIndex + 120)
                if originalProgressIndex <= upper,
                   let nearest = (originalProgressIndex...upper).min(by: { meterDistance(originalGuidedPath[$0], p) < meterDistance(originalGuidedPath[$1], p) }),
                   meterDistance(originalGuidedPath[nearest], p) < 15 { originalProgressIndex = nearest }
            }
        }
        if mode == .free, running {
            if let last = riddenHUD.last {
                if CLLocation(latitude: last.latitude, longitude: last.longitude).distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude)) >= 3 { riddenHUD.append(p) }
            } else { riddenHUD.append(p) }
            if riddenHUD.count > 300 { riddenHUD.removeFirst(riddenHUD.count - 300) }
        }
        // Position and history above continue to update when iOS runs the
        // training session in the background. Camera smoothing does not.
        guard scenePhase == .active else { return }
        let now = Date()
        let dt = min(0.15, max(1.0 / 120, now.timeIntervalSince(cameraLastUpdate ?? now)))
        cameraLastUpdate = now
        let along = (routeDistances.indices.contains(index) ? routeDistances[index] : 0) + carry
        let total = routeDistances.last ?? along
        // Spatially average the road around the rider, then apply temporal
        // damping. No camera rotation follows a single noisy GPX segment.
        let velocity = running ? max(0, speed / 3.6) : 0
        let behind = max(20, min(55, velocity * 1.5))
        let aheadDistance = max(65, min(150, 55 + velocity * 3.0))
        let rear = coordinateAtDistance(max(0, along - behind)) ?? p
        let ahead = coordinateAtDistance(min(total, along + aheadDistance)) ?? p
        let near = coordinateAtDistance(min(total, along + 18)) ?? p
        let localDirection = meterDistance(p, near) > 2 ? bearing(p, near) : heading

        func angleDelta(_ a: Double, _ b: Double) -> Double {
            (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
        }
        // A longer chord lets the camera glide across small bends.
        let chord = meterDistance(rear, ahead) > 8 ? bearing(rear, ahead) : localDirection
        // A look-ahead chord may point across a tight bend or back along
        // a newly replaced buffer. Do not rotate the camera backwards
        // before the rider actually takes that turn.
        let desired = abs(angleDelta(heading, chord)) > 90 ? heading : chord
        let previous = cameraHeading ?? desired
        let turn = IndoorCameraMotionPolicy.stepHeading(current: previous, target: desired,
            angularVelocity: cameraAngularVelocity, dt: dt)
        let smooth = turn.heading
        cameraHeading = smooth
        cameraAngularVelocity = turn.velocity

        // Keep the user's requested zoom independent of visibility assistance.
        // IndoorFlightMap can temporarily adjust the effective distance and
        // returns smoothly to this baseline when the rider is back in view.
        let requestedDistance = max(60, chaseDistance * 4)
        smoothedZoom += (requestedDistance - smoothedZoom) * (1 - exp(-dt / 0.85))

        // Smooth a camera rail independently of the actual rider. A small
        // forward lead compensates for the translation filter's delay.
        let lead = min(30, velocity * 0.85)
        let span = max(16, min(45, velocity * 1.2 + 15))
        let sampleOffsets = [-span, -span * 0.5, 0, span * 0.5, span]
        let weights = [1.0, 2.0, 3.0, 2.0, 1.0]
        var east = 0.0, north = 0.0, weightSum = 0.0
        let longitudeScale = 111_320 * max(0.01, cos(p.latitude * .pi / 180))
        for (offset, weight) in zip(sampleOffsets, weights) {
            if let q = coordinateAtDistance(max(0, min(total, along + lead + offset))) {
                let longitudeDelta = (q.longitude - p.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
                east += longitudeDelta * longitudeScale * weight
                north += (q.latitude - p.latitude) * 111_320 * weight
                weightSum += weight
            }
        }
        if weightSum > 0 { east /= weightSum; north /= weightSum }
        let target = CLLocationCoordinate2D(latitude: p.latitude + north / 111_320,
            longitude: (p.longitude + east / longitudeScale + 540).truncatingRemainder(dividingBy: 360) - 180)
        let oldCenter = smoothedCameraCenter ?? target
        let positionAlpha = 1 - exp(-dt / 0.95)
        let longitudeDelta = (target.longitude - oldCenter.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
        var center = CLLocationCoordinate2D(
            latitude: oldCenter.latitude + (target.latitude - oldCenter.latitude) * positionAlpha,
            longitude: (oldCenter.longitude + longitudeDelta * positionAlpha + 540).truncatingRemainder(dividingBy: 360) - 180
        )
        // Soft geographic guard. The native map additionally measures the
        // actual projected screen position against the 25%/75% boundaries.
        let offset = meterDistance(p, center)
        let maxOffset = max(5, smoothedZoom * 0.34)
        if offset > maxOffset {
            center = projected(p, meters: maxOffset, bearing: bearing(p, center))
        }
        smoothedCameraCenter = center
        // The native renderer uses a moderate 3D perspective or flat street view.
        flightCamera = IndoorFlightPose(center: center, distance: smoothedZoom, heading: smooth)
    }
    private func projected(_ p: CLLocationCoordinate2D, meters: Double, bearing: Double) -> CLLocationCoordinate2D {
        let angle = bearing * .pi / 180
        return CLLocationCoordinate2D(latitude: p.latitude + meters * cos(angle) / 111320,
            longitude: p.longitude + meters * sin(angle) / (111320 * max(0.01, cos(p.latitude * .pi / 180))))
    }
    @MainActor private func loadPanorama(_ p: CLLocationCoordinate2D) async -> UIImage? {
        let request = MKLookAroundSceneRequest(coordinate: p)
        guard let next = try? await request.scene, !Task.isCancelled else { return nil }
        let options = MKLookAroundSnapshotter.Options()
        options.size = CGSize(width: 1280, height: 720)
        guard let snapshot = try? await MKLookAroundSnapshotter(scene: next, options: options).snapshot,
              !Task.isCancelled else { return nil }
        return snapshot.image
    }
    private func presentPanorama(_ image: UIImage, slot: Int) {
        guard lastPresentedSlot != slot else { return }
        lastPresentedSlot = slot
        if let old = panoramaImage {
            previousPanorama = old
            panoramaBlend = 0
            panoramaZoom = 1
            panoramaImage = image
            withAnimation(.easeInOut(duration: 0.35)) {
                panoramaZoom = 1.18
                panoramaBlend = 1
            }
        } else {
            panoramaImage = image
            panoramaBlend = 1
        }
    }
    private func searchCoordinate(_ text: String, completion: MKLocalSearchCompletion?) async throws -> CLLocationCoordinate2D {
        let request = completion.map { MKLocalSearch.Request(completion: $0) } ?? MKLocalSearch.Request()
        if completion == nil { request.naturalLanguageQuery = text }
        let search = MKLocalSearch(request: request)
        let result = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
        try Task.checkCancellation()
        guard let coordinate = result.mapItems.first?.placemark.coordinate else { throw URLError(.resourceUnavailable) }
        return coordinate
    }
    @MainActor
    private func findStart(ticket: IndoorStartPreparationPolicy.Ticket,
                           startCoordinate: CLLocationCoordinate2D?,
                           endCoordinate: CLLocationCoordinate2D?,
                           startCompletion: MKLocalSearchCompletion?,
                           endCompletion: MKLocalSearchCompletion?) async {
        guard preparationIsCurrent(ticket), !Task.isCancelled else { return }
        message = "Startadresse wird gesucht …"
        defer {
            if preparationIsCurrent(ticket) {
                routing = false
                startPreparationTask = nil
            }
        }
        do {
            let p: CLLocationCoordinate2D
            if let startCoordinate { p = startCoordinate }
            else { p = try await searchCoordinate(ticket.input.start, completion: startCompletion) }
            guard preparationIsCurrent(ticket), !Task.isCancelled else { return }
            if !ticket.input.guided {
                points = []; routeDistances = []; index = 0; carry = 0; accumulated = 0
                riddenHUD = []; traveledLine = []; freeCoordinate = p; riderPosition = p
                cameraHeading = nil; cameraAngularVelocity = 0; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil
                pendingTurn = nil; guidedDestination = nil; routeReady = false
                freeStartAwaitingRoad = ticket
                previewCamera = .region(MKCoordinateRegion(center: p, latitudinalMeters: 250, longitudinalMeters: 250))
                updateCamera(p)
                message = "Befahrbarer Streckenstart wird berechnet …"
                refreshRoadNetwork(at: p, allowBeforeStart: true)
                return
            }
            message = "Zieladresse wird gesucht …"
            let target: CLLocationCoordinate2D
            if let endCoordinate { target = endCoordinate }
            else { target = try await searchCoordinate(ticket.input.destination, completion: endCompletion) }
            guard preparationIsCurrent(ticket), !Task.isCancelled else { return }
            guard CLLocation(latitude: p.latitude, longitude: p.longitude).distance(
                from: CLLocation(latitude: target.latitude, longitude: target.longitude)) >= 5 else {
                throw NSError(domain: "BikeXercise.Route", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Start und Ziel liegen am selben Ort."
                ])
            }
            message = "OSM-Fahrradroute wird berechnet …"
            let route = try await osmCyclingPath(from: p, to: target)
            guard preparationIsCurrent(ticket), !Task.isCancelled else { return }
            guidedDestination = target
            originalGuidedPath = route; originalProgressIndex = 0; detourHistory = []
            points = route; index = 0; carry = 0; riddenHUD = []; accumulated = 0; cameraHeading = nil; cameraAngularVelocity = 0; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil; resetRoutePanoramas(base: 0)
            freeCoordinate = route.first; pendingTurn = nil; blinkDirection = 0
            lastPanoramaIndex = -100
            heading = bearing(route[0], route[1])
            updateCamera(route[0]); requestPanorama(route[0])
            fitPreview()
            routeReady = true
            refreshRoadNetwork(at: route[0], allowBeforeStart: true)
            finishStartPreparation(ticket)
            message = "Route berechnet. Du kannst jetzt losfahren."
        } catch {
            guard preparationIsCurrent(ticket), !Task.isCancelled else { return }
            finishStartPreparation(ticket)
            points = []; flightRoute = nil; freeCoordinate = nil; riderPosition = nil
            routeReady = false; routeError = true
            message = "Route nicht verfügbar: " + error.localizedDescription
        }
    }
    private func fitPreview() {
        guard points.count > 1 else { return }
        let rect = MKPolyline(coordinates: points, count: points.count).boundingMapRect
        previewCamera = .rect(rect.insetBy(dx: -max(rect.width * 0.18, 200), dy: -max(rect.height * 0.18, 200)))
    }
    private func meterDistance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private func signedHeadingChange(_ a: Double, _ b: Double) -> Double {
        (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    // Sample road geometry by distance, not by the provider's arbitrary vertex spacing.
    private func sampledRoad(_ path: [CLLocationCoordinate2D], spacing: Double = 10) -> [CLLocationCoordinate2D] {
        guard let first = path.first else { return [] }
        var result = [first]
        for (a, b) in zip(path, path.dropFirst()) {
            let length = meterDistance(a, b)
            let count = max(1, Int(ceil(length / spacing)))
            for n in 1...count {
                let t = Double(n) / Double(count)
                result.append(CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                    longitude: a.longitude + (b.longitude - a.longitude) * t))
            }
        }
        return result
    }

    // Reject retracing, including crossing the same bridge backwards. Allow
    // isolated intersections, but not a run of samples on already ridden road.
    private func detourIsForward(_ path: [CLLocationCoordinate2D], initialHeading: Double,
                                 forbidden: [CLLocationCoordinate2D]) -> Bool {
        let samples = sampledRoad(path)
        guard samples.count > 2 else { return false }
        var lastHeading = initialHeading
        var overlap = 0
        for i in 1..<samples.count {
            let a = samples[i - 1], b = samples[i]
            guard meterDistance(a, b) > 2 else { continue }
            let h = bearing(a, b)
            if abs(signedHeadingChange(lastHeading, h)) > 145 { return false }
            lastHeading = h
            if i > 2 && forbidden.contains(where: { meterDistance($0, b) < 13 }) {
                overlap += 1
                if overlap >= 3 { return false }
            } else { overlap = 0 }
        }
        return true
    }

    // A lateral waypoint ahead of the rider is a real two-leg bicycle route,
    // not a request for Apple's optional alternative-route feature.
    // Validate the onward leg BEFORE offering it, so the intermediate point
    // can never force a dead-end U-turn after confirmation.
    private func forwardWaypointChoices(
        side: Double, scale: Double, reference: [CLLocationCoordinate2D],
        generation: UUID, limit: Int
    ) async -> [DetourChoice] {
        guard limit > 0, let destination = reference.last,
              let rider = riderPosition ?? current,
              reference.count > 2, routeDistances.indices.contains(index),
              let total = routeDistances.last else { return [] }
        let along = min(total, routeDistances[index] + max(0, carry))
        // Preserve the currently travelled road for a short decision window,
        // so the rider can keep moving while network requests are in progress.
        let decisionDistance = min(total, along + max(120, speed / 3.6 * 15))
        guard decisionDistance > along + 20,
              let decisionPoint = coordinateAtDistance(decisionDistance),
              meterDistance(decisionPoint, destination) > 150 else { return [] }
        var prefix = [rider]
        for i in (index + 1)..<routeDistances.count {
            if routeDistances[i] >= decisionDistance { break }
            prefix.append(points[i])
        }
        prefix.append(decisionPoint)
        let next = coordinateAtDistance(min(total, decisionDistance + 20)) ?? decisionPoint
        let travelHeading = meterDistance(decisionPoint, next) > 2 ? bearing(decisionPoint, next) : heading
        let directHeading = bearing(decisionPoint, destination)
        let directDistance = meterDistance(decisionPoint, destination)
        let midpoint = projected(decisionPoint, meters: directDistance * 0.5, bearing: directHeading)
        let baseline = min(max(directDistance * 0.16 * scale, 180), 3500)
        let forbidden = Array(detourHistory.suffix(6000))
        var results: [DetourChoice] = []

        func length(_ road: [CLLocationCoordinate2D]) -> Double {
            zip(road, road.dropFirst()).reduce(0) { $0 + meterDistance($1.0, $1.1) }
        }

        for multiplier in [1.0, 0.55, 1.6] {
            guard !Task.isCancelled, detourGeneration == generation else { return [] }
            let waypoint = projected(midpoint, meters: baseline * multiplier, bearing: directHeading + side)
            guard CLLocationCoordinate2DIsValid(waypoint),
                  let raw = try? await osmCyclingPath(from: decisionPoint, to: waypoint),
                  raw.count > 1, meterDistance(decisionPoint, raw[0]) < 30,
                  let via = raw.last, meterDistance(via, waypoint) < max(100, baseline * 0.5) else { continue }
            let first = [decisionPoint] + raw
            guard detourIsForward(first, initialHeading: travelHeading, forbidden: forbidden) else { continue }
            // Find the actual first departure toward the requested side, not
            // merely a point geographically right/left of the final destination.
            let samples = sampledRoad(first, spacing: 10)
            var departure: CLLocationCoordinate2D?
            for q in samples.dropFirst() where meterDistance(decisionPoint, q) >= 25 {
                let angle = signedHeadingChange(travelHeading, bearing(decisionPoint, q))
                if abs(angle) >= 145 || (side * angle < 0 && abs(angle) > 65) { break }
                if side * angle > 0 && abs(angle) >= 30 && abs(angle) <= 135 {
                    departure = q
                    break
                }
                if meterDistance(decisionPoint, q) > max(900, min(2500, directDistance * 0.4)) { break }
            }
            guard let departure else { continue }
            let exitHeading = bearing(first[first.count - 2], via)
            guard !Task.isCancelled, detourGeneration == generation,
                  let tail = try? await osmCyclingPath(from: via, to: destination),
                  tail.count > 1, meterDistance(via, tail[0]) < 30,
                  let finish = tail.last, meterDistance(finish, destination) < 30,
                  detourIsForward([via] + tail, initialHeading: exitHeading,
                                  forbidden: forbidden + sampledRoad(first)) else { continue }
            guard !Task.isCancelled, detourGeneration == generation else { return [] }
            // Both legs are already road-routed; passing the hidden waypoint
            // seamlessly continues toward the unchanged original destination.
            var combined = prefix + Array(raw.dropFirst()) + Array(tail.dropFirst())
            if let last = combined.last, meterDistance(last, destination) > 0.5 { combined.append(destination) }
            let remainingOriginal = max(0, total - along)
            let extra = length(combined) - remainingOriginal
            guard !results.contains(where: { abs($0.extra - extra) < 100 &&
                meterDistance($0.turn, departure) < 70 }) else { continue }
            results.append(DetourChoice(path: combined, turn: departure,
                                        rejoin: reference.count - 1, extra: extra))
            if results.count >= limit { break }
        }
        return results.sorted { $0.extra < $1.extra }
    }

    private func extendGuidedDetour(from p: CLLocationCoordinate2D) {
        guard let desired = detourSide else { return }
        detourTask?.cancel()
        let generation = UUID()
        detourGeneration = generation
        detourChoices = []; detourSelection = 0; detourLoading = true
        let scale = detourScale
        let reference = originalGuidedPath.isEmpty ? points : originalGuidedPath
        guard reference.count > 2 else { detourLoading = false; return }
        let startIndex = min(originalProgressIndex, reference.count - 1)
        let initialHeading = heading
        let alreadyRidden = Array(detourHistory.suffix(6000))
        detourTask = Task {
            defer { if detourGeneration == generation { detourLoading = false } }
            var candidates: [DetourChoice] = []
            func length(_ road: [CLLocationCoordinate2D]) -> Double {
                zip(road, road.dropFirst()).reduce(0) { $0 + meterDistance($1.0, $1.1) }
            }
            // First take the requested side; then search only downstream
            // rejoin points, favouring a wide forward loop.
            var rejoinIndices: [Int] = []
            var distance = 0.0
            let thresholds = [500.0, 1000, 1800, 3000, 5000].map { $0 * scale }
            var threshold = 0
            if startIndex + 1 < reference.count {
                for i in (startIndex + 1)..<reference.count {
                    distance += meterDistance(reference[i - 1], reference[i])
                    if threshold < thresholds.count && distance >= thresholds[threshold] {
                        rejoinIndices.append(i); threshold += 1
                    }
                }
            }
            if distance >= 250 && rejoinIndices.last != reference.count - 1 {
                rejoinIndices.append(reference.count - 1)
            }
            // Try the forward-offset waypoint first: a probe directly sideways
            // often lands on a building, river or inaccessible road.
            let waypointOptions = await forwardWaypointChoices(
                side: desired, scale: scale, reference: reference, generation: generation, limit: 3
            )
            guard !Task.isCancelled, detourGeneration == generation else { return }
            candidates = waypointOptions
            if !candidates.isEmpty {
                detourChoices = candidates
                detourSelection = 0
                return
            }
            for sideDistance in [350.0, 700.0, 1200.0].map({ $0 * scale }) {
                guard !Task.isCancelled, detourGeneration == generation else { return }
                let probe = projected(p, meters: sideDistance, bearing: initialHeading + desired)
                guard let raw = try? await osmCyclingPath(from: p, to: probe), raw.count > 1,
                      meterDistance(p, raw[0]) < 30 else { continue }
                let first = [p] + raw
                let samples = sampledRoad(first)
                var turnAt: CLLocationCoordinate2D?
                for q in samples.dropFirst() where meterDistance(p, q) >= 20 {
                    let change = signedHeadingChange(initialHeading, bearing(p, q))
                    if desired * change > 0 && abs(change) >= 35 && abs(change) <= 135 {
                        turnAt = q; break
                    }
                    if abs(change) > 145 || (desired * change < 0 && abs(change) > 50) { break }
                }
                guard let turnAt, detourIsForward(first, initialHeading: initialHeading, forbidden: alreadyRidden),
                      let end = first.last, first.count >= 2 else { continue }
                let exitHeading = bearing(first[first.count - 2], end)
                let forbidden = alreadyRidden + sampledRoad(first)
                for targetIndex in rejoinIndices {
                    guard !Task.isCancelled, detourGeneration == generation else { return }
                    guard let tail = try? await osmCyclingPath(from: end, to: reference[targetIndex]),
                          tail.count > 1, meterDistance(end, tail[0]) < 30,
                          meterDistance(tail[tail.count - 1], reference[targetIndex]) < 30,
                          detourIsForward([end] + tail, initialHeading: exitHeading, forbidden: forbidden) else { continue }
                    guard !Task.isCancelled, detourGeneration == generation else { return }
                    let connector = first + Array(tail.dropFirst())
                    let extra = length(connector) - length(Array(reference[startIndex...targetIndex]))
                    guard !candidates.contains(where: { abs($0.extra - extra) < 80 && $0.rejoin == targetIndex }) else { continue }
                    candidates.append(DetourChoice(path: connector, turn: turnAt, rejoin: targetIndex, extra: extra))
                    candidates.sort { $0.extra < $1.extra }
                    detourChoices = Array(candidates.prefix(3))
                    detourSelection = min(detourSelection, detourChoices.count - 1)
                    if candidates.count >= 3 { return }
                }
            }
            // Retry from the latest position if the rider has moved while
            // the first set of requests was being evaluated.
            if candidates.isEmpty, let live = riderPosition, meterDistance(live, p) > 50,
               !Task.isCancelled, detourGeneration == generation {
                let refreshed = await forwardWaypointChoices(
                    side: desired, scale: scale, reference: reference, generation: generation, limit: 3
                )
                guard !Task.isCancelled, detourGeneration == generation else { return }
                detourChoices = refreshed
                candidates = refreshed
            }
            // Never replace a failed detour with a U-turn or the old road.
            if candidates.isEmpty && detourGeneration == generation { message = "Keine vorwärts führende Umfahrung gefunden" }
        }
    }

    private func cancelDetourSelection() {
        detourGeneration = UUID(); detourTask?.cancel(); detourTask = nil
        detourSide = nil; detourChoices = []; detourSelection = 0; detourLoading = false
    }

    private func confirmDetourSelection() {
        guard !roundaboutLocked, detourChoices.indices.contains(detourSelection), let p = riderPosition ?? current,
              let side = detourSide else { return }
        let choice = detourChoices[detourSelection]
        let reference = originalGuidedPath.isEmpty ? points : originalGuidedPath
        guard reference.indices.contains(choice.rejoin), choice.rejoin > originalProgressIndex else {
            extendGuidedDetour(from: p); return
        }
        let sampled = sampledRoad(choice.path, spacing: 5)
        guard let nearest = sampled.indices.min(by: { meterDistance(sampled[$0], p) < meterDistance(sampled[$1], p) }),
              meterDistance(sampled[nearest], p) <= 15,
              nearest + 1 < sampled.count else {
            extendGuidedDetour(from: p); return
        }
        let remaining = [p] + Array(sampled.dropFirst(nearest + 1))
        guard detourIsForward(remaining, initialHeading: heading, forbidden: Array(detourHistory.suffix(6000))) else {
            extendGuidedDetour(from: p); return
        }
        let combined = remaining + Array(reference.dropFirst(choice.rejoin))
        guard let completion = remaining.indices.min(by: { meterDistance(remaining[$0], choice.turn) < meterDistance(remaining[$1], choice.turn) }),
              completion > 0 else { extendGuidedDetour(from: p); return }
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationPending = false
        continuationDestination = activeRideDestination
        continuationFailure = nil; continuationFailures = 0
        reversalReturnPath = []; goalBufferEndpoints = []
        points = combined; index = 0; carry = 0
        pendingTurn = side; blinkDirection = side; turnCompletionIndex = completion
        traveledLine = []; lastLineIndex = -1
        resetRoutePanoramas(base: accumulated)
        cancelDetourSelection()
        message = "Umfahrung übernommen"
    }

    /// Single routing source for the simulated ride. MapKit is only used
    /// for the Apple map, imagery, and address lookup; never for ride paths.
    private func osmCyclingPath(from start: CLLocationCoordinate2D,
                                to end: CLLocationCoordinate2D) async throws -> [CLLocationCoordinate2D] {
        try Task.checkCancellation()
        let provider = try ValhallaRouteProvider(endpointString: localValhallaEndpoint)
        let plans = try await provider.routes(
            stops: [start, end].map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) },
            destinationName: "OSM-Fahrradroute", profile: BicycleRoutingProfile(rawValue: localRoutingProfile) ?? .balanced,
            bikeKind: nil, alternateCount: 0)
        try Task.checkCancellation()
        guard let plan = plans.first, plan.points.count > 1 else { throw URLError(.resourceUnavailable) }
        let route = plan.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        guard route.allSatisfy({ CLLocationCoordinate2DIsValid($0) }),
              let first = route.first, let last = route.last,
              meterDistance(first, start) <= 40, meterDistance(last, end) <= 100
        else { throw URLError(.resourceUnavailable) }
        return route
    }

    @discardableResult
    private func placeOnInitialRoad(at p: CLLocationCoordinate2D, allowRecovery: Bool = false,
                                    allowSetup: Bool = false) -> Bool {
        let preparing = allowSetup && !running && !fullscreen &&
            freeStartAwaitingRoad.map { preparationIsCurrent($0) } == true
        guard fullscreen || preparing, mode == .free, !guided, !activeRoundabout,
              waitingRoundaboutID == nil,
              (allowRecovery || (points.count < 2 && accumulated < 1)),
              let network = localRoadNetwork,
              meterDistance(network.center, p) < network.coverageRadius - 20,
              let path = network.initialRoadPath(from: p, heading: heading),
              path.count > 1, let start = path.first else { return false }
        cancelTurnFallback()
        cancelJunctionPreload()
        cancelFreeRoute()
        clearTurnSignal()
        branchRecovery = nil
        recoveryUntil = nil
        recoveryJunctionID = nil
        nearbyTurns = []
        selectedTurnID = nil
        lastPassedJunction = nil
        lastJunctionCheck = .distantPast
        reversalReturnPath = []
        traveledRoadHistory = []
        riddenHUD = []
        offRoadSince = nil
        roadRecoveryPending = false
        cameraResumeRevision &+= 1
        points = path
        index = 0
        carry = 0
        routeBaseMeters = accumulated
        freeCoordinate = start
        riderPosition = start
        heading = bearing(start, path[1])
        traveledLine = []
        lastLineIndex = -1
        cameraHeading = nil
        cameraAngularVelocity = 0
        cameraLastUpdate = nil
        smoothedCameraCenter = nil
        flightCamera = nil
        rebuildFlightRouteGeometry()
        resetRoutePanoramas(base: accumulated)
        updateCamera(start)
        if fullscreen { requestPanorama(start) }
        refreshMinimapRoads(at: start, force: true)
        message = ""
        return true
    }

    private func recoverRoadPlacement() {
        guard mode == .free, !guided, let p = riderPosition ?? current else { return }
        if !placeOnInitialRoad(at: p, allowRecovery: true) {
            roadRecoveryPending = true
            powerPhysics.reset()
            message = "Bestätigte Straße wird gesucht …"
            refreshRoadNetwork(at: p, retry: true)
        }
    }

    /// Avoid spontaneous jumps at crossings or on a temporarily incomplete
    /// network. Recover only a sustained, substantial off-road discrepancy
    /// during free riding, not an imported or destination route.
    private func checkRoadPlacement(at p: CLLocationCoordinate2D, now: Date) -> Bool {
        guard mode == .free, !guided, running, pendingTurn == nil, !continuationPending,
              !activeRoundabout, waitingRoundaboutID == nil,
              now.timeIntervalSince(lastRoadPlacementCheck) >= 1.5 else { return false }
        lastRoadPlacementCheck = now
        guard let network = localRoadNetwork,
              meterDistance(network.center, p) < network.coverageRadius - 100,
              let path = network.initialRoadPath(from: p, heading: heading, maximumSnapDistance: 120),
              let start = path.first else { offRoadSince = nil; return false }
        if meterDistance(p, start) <= 25 { offRoadSince = nil; return false }
        if let since = offRoadSince, now.timeIntervalSince(since) >= 3 {
            return placeOnInitialRoad(at: p, allowRecovery: true)
        } else if offRoadSince == nil { offRoadSince = now }
        return false
    }

    private func extendRoad(from p: CLLocationCoordinate2D) {
        if placeOnInitialRoad(at: p) { return }
        guard fullscreen, mode == .free, !guided, routeTask == nil,
              Date().timeIntervalSince(lastFreeRouteAttempt) >= 4 else { return }
        lastFreeRouteAttempt = Date()
        let generation = freeRouteGeneration
        let routeAtRequest = points
        let initialHeading = points.count >= 2 ? bearing(points[points.count - 2], points[points.count - 1]) : heading
        let network = localRoadNetwork
        let strictFree = !hasRideDestination && !continuationPending
        let forbidden = Array(sampledRoad(Array(routeAtRequest.suffix(300))).suffix(300))
        routeTask = Task { @MainActor in
            defer { if freeRouteGeneration == generation { routeTask = nil } }
            var selected: [CLLocationCoordinate2D]?
            // The local graph is the quickest way to extend the current road
            // without a network round-trip or an invented coordinate jump.
            if !routeAtRequest.isEmpty {
                if strictFree {
                    if let local = network?.verifiedForwardPath(from:p,previousRoute:routeAtRequest,length:1_150),
                       local.count > 1,
                       (sampledRoad(local).count > 2
                            ? detourIsForward(local,initialHeading:initialHeading,forbidden:forbidden)
                            : IndoorRouteCommitPolicy.departureMatches(local,heading:initialHeading,tolerance:145)) {
                        selected = local
                    }
                } else if let local = network?.forwardPath(from:p,heading:initialHeading,length:1_150),
                          zip(local, local.dropFirst()).reduce(0.0, { $0 + meterDistance($1.0, $1.1) }) >= 250,
                          detourIsForward(local,initialHeading:initialHeading,forbidden:forbidden) {
                    selected = local
                }
            }
            // Only initial placement (or the existing goal route path) may
            // request speculative provider targets. Never choose a lateral
            // destination on behalf of an established unguided free ride.
            if selected == nil, routeAtRequest.isEmpty || !strictFree {
                // Around 1 km in the current travel direction. Prefer straight;
                // use nearby forward probes if the first target is inaccessible.
                for offset in [0.0, -30.0, 30.0, -65.0, 65.0, -90.0, 90.0] {
                    guard !Task.isCancelled, freeRouteGeneration == generation else { return }
                    let probe = projected(p, meters: abs(offset) > 60 ? 750 : 1_150,
                                          bearing: initialHeading + offset)
                    guard let road = try? await osmCyclingPath(from: p, to: probe),
                          road.count > 1, let first = road.first,
                          meterDistance(first, p) <= (routeAtRequest.isEmpty ? 40 : 15) else { continue }
                    if routeAtRequest.isEmpty {
                        // Provider-confirmed starting edge, not a fictional off-road connector.
                        selected = road
                        break
                    }
                    let sampled = sampledRoad([p] + road, spacing: 12)
                    guard let ahead = sampled.first(where: { meterDistance($0, p) >= 12 }),
                          abs(signedHeadingChange(initialHeading, bearing(p, ahead))) < 145,
                          detourIsForward([p] + road, initialHeading: initialHeading,
                                         forbidden: forbidden) else { continue }
                    selected = [p] + road
                    break
                }
            }
            guard !Task.isCancelled, freeRouteGeneration == generation, fullscreen else { return }
            guard let selected, selected.count > 1 else {
                if points.isEmpty || index + 1 >= points.count {
                    message = strictFree && !routeAtRequest.isEmpty
                        ? "Weiterfahrt wird geprüft – Route bleibt unverändert." : "Weiterfahrt wird gesucht …"
                }
                if strictFree && !routeAtRequest.isEmpty {
                    refreshRoadNetwork(at:riderPosition ?? current ?? p)
                }
                return
            }
            if points.isEmpty, routeAtRequest.isEmpty, accumulated < 1, let start = selected.first {
                points = selected
                index = 0; carry = 0; routeBaseMeters = accumulated
                freeCoordinate = start; riderPosition = start
                cameraHeading = nil; cameraLastUpdate = nil; flightCamera = nil
            } else {
                guard let joined = IndoorRouteCommitPolicy.appendContinuation(
                    current: points, requestedPrefix: routeAtRequest, start: p,
                    continuation: selected, maximumJoinGap: strictFree ? 1 : 15) else { return }
                points = joined
            }
            if index == 0, points.count > 1 { heading = bearing(points[0], points[1]) }
            // Keep the live index, partial segment and distance. No pause and
            // no teleport when the next kilometre arrives.
            rebuildFlightRouteGeometry()
            message = ""
        }
    }

    /// If a goal request failed, extend only the known forward OSM road
    /// while the next request is pending. Keep the rider moving where possible.
    private func extendGoalBufferIfNeeded() {
        guard continuationPending, continuationTask == nil, continuationFailures > 0,
              points.count > 1, let endpoint = points.last, let goal = activeRideDestination,
              let total = routeDistances.last, total - flightRouteAlong <= max(40, speed / 3.6 * 6),
              let network = localRoadNetwork,
              meterDistance(network.center, endpoint) < network.coverageRadius - 70,
              !goalBufferEndpoints.contains(where: { meterDistance($0, endpoint) <= 8 })
        else { return }
        let exitHeading = bearing(points[points.count - 2], endpoint)
        let prefix = points
        guard let local = network.forwardPath(from: endpoint, heading: exitHeading,
                   length: max(250, min(600, IndoorRouteCommitPolicy.guidedBufferMeters(speedKmh: speed))),
                   maximumSnapDistance: 2, maximumHeadingDelta: 100),
              IndoorRouteCommitPolicy.validForwardConnection(prefix: prefix, candidate: local),
              let end = local.last, meterDistance(endpoint, end) > 8,
              !goalBufferEndpoints.contains(where: { meterDistance($0, end) <= 8 }),
              let joined = IndoorRouteCommitPolicy.appendContinuation(current: points,
                  requestedPrefix: prefix, start: endpoint, continuation: local, maximumJoinGap: 2)
        else { return }
        goalBufferEndpoints.append(endpoint)
        if goalBufferEndpoints.count > 40 { goalBufferEndpoints.removeFirst() }
        points = joined
        continuationPending = meterDistance(end, goal) > 35
        rebuildFlightRouteGeometry()
        message = continuationPending ? "OSM-Zielroute wird weiterberechnet …" : ""
    }

    /// A missing forward route is not evidence of a true terminal.
    private func lockedRouteEndMessage() -> String {
        if points.count > 1, let endpoint = points.last {
            let exitHeading = bearing(points[points.count - 2], endpoint)
            if localRoadNetwork?.isDeadEnd(at: endpoint, heading: exitHeading) == true {
                return "Weiterfahrt wird geprüft – kein bestätigter Rückweg."
            }
        }
        return "Weiterfahrt wird geladen – Route bleibt unverändert."
    }

    @State private var carry = 0.0
    private func advance(now: Date) {
        if !ProAccessPolicy.canRunIndoor(freeRide: mode == .free, demo: demo, state: proAccess.refresh()) {
            if running || !demo { reconcileIndoorAccess() }
            lastTickUptime = ProcessInfo.processInfo.systemUptime
            return
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        let dt = IndoorResumePolicy.simulationStep(elapsed: uptime - (lastTickUptime ?? uptime))
        lastTickUptime = uptime
        if mode == .video {
            guard fullscreen, let player, canAdvanceVideo(player) else { return }
            if let course = realVideoCourse {
                advanceRealVideo(course: course, now: now, dt: dt)
                return
            }
        }
        if fullscreen, mode != .video, let rider = riderPosition ?? current {
            refreshRoadNetwork(at: rider)
            if roadRecoveryPending {
                suspendRoadTrainerLoad("Straßenposition wird geprüft")
                powerPhysics.reset()
                if !placeOnInitialRoad(at: rider, allowRecovery: true) {
                    refreshRoadNetwork(at: rider, retry: true)
                    return
                }
                return
            }
            if checkRoadPlacement(at: rider, now: now) {
                suspendRoadTrainerLoad("Straßenposition wird korrigiert")
                powerPhysics.reset()
                return
            }
            refreshMinimapRoads(at: rider)
            if let until = recoveryUntil, flightRouteAlong >= until - 0.5 {
                recoveryUntil = nil
                lastPassedJunction = recoveryJunctionID
                recoveryJunctionID = nil
                message = hasRideDestination ? "Weiter in Richtung Ziel" : "Weiterfahrt"
                lastJunctionCheck = .distantPast
            }
            tryPendingRoadTurn(at: rider)
            if mode == .free && !guided && !continuationPending &&
                (routeDistances.last ?? 0) - flightRouteAlong < max(1_000, speed / 3.6 * 30) {
                extendRoad(from: points.last ?? rider)
            }
        }
        if fullscreen, continuationPending {
            extendGoalBufferIfNeeded()
            if let endpoint = points.last, let destination = activeRideDestination {
                prepareRoadContinuation(from: endpoint, to: destination)
            }
        }
        // Resolve synchronous route changes before integrating speed and grade.
        let travel = advancePowerPhysics(now: now, dt: dt)
        guard running, !routing, travel.meters > 0 else {
            if mode != .video || speed <= 0 {
                if player?.rate != 0 { player?.pause() }
            }
            if fullscreen, mode != .video, let p = riderPosition ?? current { updateCamera(p) }
            return
        }
        let step: Double
        var manualVideoReachedEnd = false
        if mode == .video {
            // Preserve the manual-video course convention but use the integrated
            // travel, with the same explicit terminal boundary as real video.
            let along = flightRouteAlong
            guard let end = routeDistances.last,
                  let next = IndoorVideoMotionPolicy.nextDistance(current: along,
                      integratedMeters: travel.meters, courseEnd: end) else {
                running = false
                powerPhysics.reset()
                player?.pause()
                routeError = true
                message = "Videostrecke nicht verfügbar."
                return
            }
            step = next - along
            accumulated += step
            manualVideoReachedEnd = next >= end
            if manualVideoReachedEnd { powerPhysics.reset() }
            if speed > 0 {
                player?.rate = Float(min(2, max(0.25, speed / 20)))
            } else {
                player?.pause()
            }
        } else {
            let available = (routeDistances.last ?? 0) - flightRouteAlong
            // Both the route end and turn hold are horizontal coordinates.
            // Only count the corresponding traveled road distance.
            let progress = powerPhysics.constrainTravel(
                grade: travel.grade, availableHorizontal: available,
                holdHorizontal: turnHoldDistance.map { $0 - flightRouteAlong })
            step = progress.horizontalMeters
            accumulated += progress.roadMeters
        }
        do {
            carry += step
            while index + 1 < points.count {
                let a = points[index], b = points[index + 1]
                let d = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
                if carry < d { break }
                carry -= d; index += 1
            }
            // Avoid leaving a floating-point residue at the exact video end.
            if manualVideoReachedEnd, !points.isEmpty {
                index = points.count - 1
                carry = 0
            }
            if (turnCompletionIndex.map { index >= $0 } ?? false) ||
                (turnCompletionDistance.map { flightRouteAlong >= $0 } ?? false) {
                // Automatic straight-through branches have a completion marker
                // but no manual pendingTurn. Both paths finish exactly once.
                let direction = pendingTurn ?? 0
                if !silentVerifiedStraight {
                    completeTurnControl(direction < -1 ? .left : direction > 1 ? .right : .straight)
                }
                clearTurnSignal()
                message = ""
            }
            if index != lastLineIndex {
                traveledLine = Array(points.prefix(index + 1).suffix(250))
                lastLineIndex = index
            }
            if index + 1 < points.count, meterDistance(points[index], points[index + 1]) > 0.3 {
                heading = bearing(points[index], points[index + 1])
            }
            if let p = current {
                var position = p
                if index + 1 < points.count {
                    let b = points[index + 1]
                    let length = CLLocation(latitude: p.latitude, longitude: p.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
                    let fraction = length > 0 ? min(1, carry / length) : 0
                    position = CLLocationCoordinate2D(latitude: p.latitude + (b.latitude - p.latitude) * fraction, longitude: p.longitude + (b.longitude - p.longitude) * fraction)
                }
                updateCamera(position)
                requestPanorama(position)
            }
            if index + 1 >= points.count {
                if turnHoldDistance != nil, pendingTurn != nil || waitingOrdinaryJunctionID != nil || waitingRoundaboutID != nil {
                    carry = 0
                } else if let goal = activeRideDestination, let endpoint = points.last {
                    carry = 0
                    if meterDistance(endpoint, goal) <= 35 {
                        running = false; player?.pause(); message = "Ziel erreicht"
                    } else if recoverConfirmedDeadEnd(at: endpoint) {
                        // Only the confirmed terminal permits a not-turn.
                    } else {
                        continuationPending = true
                        continuationDestination = goal
                        message = continuationFailure.map { "OSM-Zielroute: " + $0 + " · Neuer Versuch" }
                            ?? "OSM-Zielroute wird berechnet …"
                        prepareRoadContinuation(from: endpoint, to: goal)
                    }
                } else if mode == .free && !guided, let p = points.last ?? freeCoordinate {
                    carry = 0
                    if !recoverConfirmedDeadEnd(at: p) {
                        message = lockedRouteEndMessage()
                        extendRoad(from: p)
                    }
                } else {
                    running = false; player?.pause(); message = "Streckenende"
                }
            }
        }
    }
}

private struct IndoorFullBleedVideo: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .black
        view.videoLayer.videoGravity = .resizeAspect
        view.videoLayer.player = player
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) {
        uiView.videoLayer.player = player
        uiView.videoLayer.videoGravity = .resizeAspect
    }
}

final class IndoorAddressSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [MKLocalSearchCompletion] = []
    @Published var loading = false
    @Published var error: String?
    private let completer = MKLocalSearchCompleter()
    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }
    static func label(_ value: MKLocalSearchCompletion) -> String {
        [value.title, value.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    func update(_ text: String, near: CLLocationCoordinate2D? = nil) {
        if let near, CLLocationCoordinate2DIsValid(near) {
            completer.region = MKCoordinateRegion(center: near, latitudinalMeters: 100_000, longitudinalMeters: 100_000)
        }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2 else { clear(); return }
        error = nil
        loading = true
        completer.queryFragment = value
    }
    func clear() {
        completer.cancel()
        results = []
        loading = false
        error = nil
    }
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
        loading = false
        error = results.isEmpty ? "Keine passenden Adressen gefunden." : nil
    }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
        loading = false
        self.error = "Adresssuche derzeit nicht verfügbar."
    }
}
