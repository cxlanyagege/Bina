import AVFoundation
import CoreImage
import os

/// Supplies AVKit with a player whose video compositor displays the latest dashboard frame.
@MainActor
final class PerformancePictureInPicturePlayback {
    let layer: AVPlayerLayer

    private let player: AVQueuePlayer
    private let looper: AVPlayerLooper
    private let latestImage: OSAllocatedUnfairLock<CIImage>

    private init(item: AVPlayerItem, latestImage: OSAllocatedUnfairLock<CIImage>) {
        player = AVQueuePlayer()
        player.isMuted = true
        looper = AVPlayerLooper(player: player, templateItem: item)
        layer = AVPlayerLayer(player: player)
        layer.frame = CGRect(origin: .zero, size: PerformancePictureInPictureFrame.size)
        layer.videoGravity = .resizeAspect
        self.latestImage = latestImage
    }

    static func prepare(initialImage: CGImage) async throws -> PerformancePictureInPicturePlayback {
        guard let url = Bundle.main.url(forResource: "PerformancePictureInPictureClock", withExtension: "mp4") else {
            throw PlaybackError.missingClock
        }

        // AVKit can open a blank macOS PiP window for a sample buffer layer. The bundled silent track
        // drives AVPlayer's timeline while the compositor replaces every frame with the dashboard.
        let asset = AVURLAsset(url: url)
        let image = OSAllocatedUnfairLock(initialState: CIImage(cgImage: initialImage))
        let composition = try await AVVideoComposition.videoComposition(
            with: asset,
            applyingCIFiltersWithHandler: { request in
                request.finish(with: image.withLock { $0 }, context: nil)
            })
        try Task.checkCancellation()

        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composition
        return PerformancePictureInPicturePlayback(item: item, latestImage: image)
    }

    func play() {
        player.play()
    }

    func update(image: CGImage) {
        let latest = CIImage(cgImage: image)
        latestImage.withLock { $0 = latest }
    }

    func stop() {
        player.pause()
        looper.disableLooping()
        player.removeAllItems()
    }

    private enum PlaybackError: Error {
        case missingClock
    }
}
