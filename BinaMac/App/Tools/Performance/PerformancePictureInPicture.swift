import AVKit
import Observation
import SwiftUI
import os

@MainActor
@Observable
final class PerformancePictureInPicture: NSObject, @preconcurrency AVPictureInPictureControllerDelegate {
    private enum Phase {
        case idle, starting, active, stopping
    }

    let isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    var errorMessage: String?
    var isActive: Bool { phase == .active || phase == .stopping }
    var isTransitioning: Bool { phase == .starting || phase == .stopping }
    var isInUse: Bool { phase != .idle }

    @ObservationIgnored var onActivityChange: (() -> Void)?
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var playback: PerformancePictureInPicturePlayback?
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var restoreInterface: (() -> Bool)?
    private var phase = Phase.idle
    @ObservationIgnored private var colorScheme = ColorScheme.light

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Bina", category: "PerformancePictureInPicture")

    func toggle(samples: [PerformanceSample], colorScheme: ColorScheme, restore: @escaping () -> Bool) {
        if phase == .active, let controller {
            watchForStop(controller)
            controller.stopPictureInPicture()
            // A detached live layer has no inline view to return to. Clear the source to let AVKit dismiss it.
            if self.controller === controller { controller.contentSource = nil }
            return
        }
        guard phase == .idle, isSupported else { return }
        errorMessage = nil

        do {
            let image = try PerformancePictureInPictureFrame.make(samples: samples, colorScheme: colorScheme)
            restoreInterface = restore
            self.colorScheme = colorScheme
            changePhase(to: .starting)
            startPlayback(initialImage: image)
        } catch {
            logger.error(
                "Could not prepare a Picture in Picture frame: \(String(describing: error), privacy: .private)")
            errorMessage = "性能画面生成失败，请重试。"
        }
    }

    func update(samples: [PerformanceSample]) {
        guard phase == .starting || phase == .active, let playback else { return }

        do {
            playback.update(
                image: try PerformancePictureInPictureFrame.make(samples: samples, colorScheme: colorScheme))
        } catch {
            logger.error(
                "Could not update the Picture in Picture frame: \(String(describing: error), privacy: .private)")
        }
    }

    private func startPlayback(initialImage: CGImage) {
        transition = Task { [weak self] in
            do {
                let playback = try await PerformancePictureInPicturePlayback.prepare(initialImage: initialImage)
                guard let self, !Task.isCancelled else { return }
                guard let native = AVPictureInPictureController(playerLayer: playback.layer) else {
                    self.endSession(error: "macOS 暂时无法开始画中画，请重试。")
                    return
                }
                self.playback = playback
                self.controller = native
                native.delegate = self
                native.requiresLinearPlayback = true
                playback.play()
                try await self.startWhenReady(native)
            } catch is CancellationError {
                return
            } catch {
                self?.logger.error(
                    "Could not prepare Picture in Picture playback: \(String(describing: error), privacy: .private)")
                self?.endSession(error: "画中画画面未能开始播放，请重试。")
            }
        }
    }

    private func startWhenReady(_ native: AVPictureInPictureController) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !native.isPictureInPicturePossible {
            guard ContinuousClock.now < deadline else {
                endSession(error: "macOS 暂时无法开始画中画，请重试。")
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        native.startPictureInPicture()
        try await Task.sleep(for: .seconds(5))
        guard phase == .starting else { return }
        if native.isPictureInPictureActive {
            changePhase(to: .active)
        } else {
            endSession(error: "macOS 未能打开画中画，请重试。")
        }
    }

    private func watchForStop(_ native: AVPictureInPictureController) {
        guard phase != .stopping else { return }
        transition?.cancel()
        changePhase(to: .stopping)
        transition = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard let self, self.phase == .stopping else { return }
            if native.isPictureInPictureActive {
                self.changePhase(to: .active)
            } else {
                self.endSession()
            }
        }
    }

    private func endSession(error: String? = nil) {
        transition?.cancel()
        transition = nil
        controller?.delegate = nil
        controller = nil
        playback?.stop()
        playback = nil
        restoreInterface = nil
        errorMessage = error
        changePhase(to: .idle)
    }

    private func changePhase(to phase: Phase) {
        let wasInUse = isInUse
        self.phase = phase
        if isInUse != wasInUse { onActivityChange?() }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController)
    {
        guard pictureInPictureController === controller, phase == .starting else { return }
        transition?.cancel()
        transition = nil
        changePhase(to: .active)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error
    ) {
        guard pictureInPictureController === controller else { return }
        logger.error("AVKit could not start Picture in Picture: \(String(describing: error), privacy: .private)")
        endSession(error: "macOS 未能打开画中画，请重试。")
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController)
    {
        guard pictureInPictureController === controller else { return }
        watchForStop(pictureInPictureController)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard pictureInPictureController === controller else { return }
        endSession()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void
    ) {
        let restored = pictureInPictureController === controller && (restoreInterface?() ?? false)
        completion(restored)
    }

}
