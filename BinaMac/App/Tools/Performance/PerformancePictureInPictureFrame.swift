import SwiftUI

/// Renders the shared dashboard at the resolution of the Picture in Picture playback track.
@MainActor
enum PerformancePictureInPictureFrame {
    static let size = CGSize(width: 480, height: 336)
    static let scale: CGFloat = 2

    static func make(samples: [PerformanceSample], colorScheme: ColorScheme) throws -> CGImage {
        let view = PerformanceCardGrid(samples: samples, size: size).environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { throw FrameError.rendering }
        return image
    }

    private enum FrameError: Error {
        case rendering
    }
}
