import AVKit
import AVFoundation
import Combine
import CoreMedia
import Foundation
import UIKit

/// One actual camera stream, with any number of inline previews and at most
/// one native iOS picture-in-picture controller. The retained source stays
/// fed while the inline SwiftUI surface is removed or the app is backgrounded.
final class CameraPictureInPicture: NSObject, ObservableObject,
    AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    private weak var model: CameraLiveModel?
    private let surfaces = NSHashTable<CameraSampleSurface>.weakObjects()
    private var source: CameraSampleSurface?
    private var controller: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?
    private var video: AnyCancellable?
    private var reset: AnyCancellable?
    private var starting = false
    private var paused = false
    private var preparedAudio = false

    let supported = AVPictureInPictureController.isPictureInPictureSupported()
    @Published private(set) var possible = false
    @Published private(set) var active = false
    @Published private(set) var error: String?
    @Published var automatic: Bool = UserDefaults.standard.object(forKey: "cameraAutomaticPiP") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "cameraAutomaticPiP")
            refreshSource()
        }
    }

    var isRunning: Bool { active || starting || controller?.isPictureInPictureActive == true }

    init(model: CameraLiveModel) {
        self.model = model
        super.init()
        video = model.frames.sink { [weak self] frame in self?.show(frame) }
        reset = model.resetPreview.sink { [weak self] _ in self?.resetSurfaces() }
    }

    func attach(_ surface: CameraSampleSurface) {
        surfaces.add(surface)
        surface.onWindowChange = { [weak self] in
            DispatchQueue.main.async { self?.refreshSource() }
        }
        DispatchQueue.main.async { [weak self] in self?.refreshSource() }
    }

    func detach(_ surface: CameraSampleSurface) {
        surfaces.remove(surface)
        surface.onWindowChange = nil
        if source !== surface || !isRunning { surface.reset() }
        DispatchQueue.main.async { [weak self] in self?.refreshSource() }
    }

    private func visible(_ surface: CameraSampleSurface) -> Bool {
        guard surface.window != nil, surface.bounds.width > 0, surface.bounds.height > 0 else { return false }
        var view: UIView? = surface
        while let current = view {
            if current.isHidden || current.alpha < 0.01 { return false }
            view = current.superview
        }
        return true
    }

    private func visibleSource() -> CameraSampleSurface? {
        // Prefer the largest inline camera surface, usually the docked
        // preview. A small cockpit tile does not take over a larger player.
        surfaces.allObjects.filter { visible($0) }.max {
            $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height
        }
    }

    private func show(_ frame: CameraVideoFrame) {
        guard let model else { return }
        var targets = surfaces.allObjects
        if let source, isRunning, !targets.contains(where: { $0 === source }) {
            targets.append(source)
        }
        for surface in targets {
            if isRunning && paused && source === surface { continue }
            surface.setPictureOrientation(model.pictureOrientation, mirrored: model.mirrorPreview)
            surface.show(frame)
        }
        if frame.keyframe && !isRunning { refreshSource() }
    }

    private func resetSurfaces() {
        for surface in surfaces.allObjects { surface.reset() }
        if let source, !surfaces.contains(source) { source.reset() }
    }

    private func prepareAudioSession() -> Bool {
        if preparedAudio { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            // PiP uses the legitimate media-playback background capability.
            // No silent audio is generated; other music may keep playing.
            if session.category != .playback {
                try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            }
            try session.setActive(true)
            preparedAudio = true
            return true
        } catch {
            self.error = "Bild-in-Bild: Mediensitzung nicht verfügbar."
            return false
        }
    }

    private func refreshSource() {
        guard supported, !isRunning,
              UIApplication.shared.applicationState == .active else { return }
        guard let surface = visibleSource() else {
            observation = nil
            controller = nil
            source = nil
            possible = false
            return
        }
        if source !== surface || controller == nil {
            observation = nil
            let content = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: surface.display, playbackDelegate: self)
            let next = AVPictureInPictureController(contentSource: content)
            next.delegate = self
            next.requiresLinearPlayback = true
            source = surface
            controller = next
            observation = next.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self, weak next] _, _ in
                DispatchQueue.main.async {
                    guard let self, let next, self.controller === next else { return }
                    self.possible = next.isPictureInPicturePossible
                }
            }
        }
        let arm = automatic && model?.isLive == true
        controller?.canStartPictureInPictureAutomaticallyFromInline = arm && prepareAudioSession()
        if let controller { possible = controller.isPictureInPicturePossible }
    }

    func toggle() {
        if isRunning { stop(); return }
        error = nil
        refreshSource()
        guard let controller, prepareAudioSession() else { return }
        guard controller.isPictureInPicturePossible else {
            error = "Bild-in-Bild ist noch nicht verfügbar."
            return
        }
        starting = true
        paused = false
        controller.invalidatePlaybackState()
        controller.startPictureInPicture()
    }

    func stop() {
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        if isRunning { controller?.stopPictureInPicture() }
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        starting = true
        paused = false
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        active = true
        starting = false
        error = nil
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        starting = false
        active = false
        self.error = "Bild-in-Bild konnte nicht gestartet werden: " + error.localizedDescription
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        active = false
        starting = false
        paused = false
        refreshSource()
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        // The system foregrounds BikeXercise. Its existing dashboard and
        // camera placement stay intact.
        completionHandler(visibleSource() != nil || source?.window != nil)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        paused = !playing
        if playing { source?.reset() }
        pictureInPictureController.invalidatePlaybackState()
        // Pausing the floating picture never pauses GPS or video recording.
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        paused
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    skipByInterval skipInterval: CMTime, completion completionHandler: @escaping @Sendable () -> Void) {
        // A live camera has no seekable timeline.
        completionHandler()
    }
}
