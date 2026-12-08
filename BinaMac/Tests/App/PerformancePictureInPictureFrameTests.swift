import AVFoundation
import Foundation
import Testing

@testable import BinaMac

@MainActor
@Suite("Performance Picture in Picture frames")
struct PerformancePictureInPictureFrameTests {
    @Test func playbackComposesTheDashboardAtTheBundledTrackResolution() async throws {
        let image = try PerformancePictureInPictureFrame.make(samples: [], colorScheme: .light)
        let playback = try await PerformancePictureInPicturePlayback.prepare(initialImage: image)
        defer { playback.stop() }

        let item = try #require(playback.layer.player?.currentItem)
        let composition = try #require(item.videoComposition)
        #expect(composition.renderSize == CGSize(width: image.width, height: image.height))
        #expect(composition.frameDuration == CMTime(value: 1, timescale: 4))
        #expect(try await item.asset.loadTracks(withMediaType: .audio).isEmpty)
    }

    @Test func newReadingsAndProcessRankingsChangeTheRenderedFrame() throws {
        let initial = PerformanceSample(time: 5, gpu: 0.4, memory: 0.5, cpu: 0.2, disk: 0.3, network: 0.1)
        let before = try PerformancePictureInPictureFrame.make(samples: [initial], colorScheme: .dark)

        var next = PerformanceSample(time: 6, gpu: 0.8, memory: 0.6, cpu: 0.7, disk: 0.1, network: 0.3)
        next.topProcesses = [PerformanceProcess(pid: 12, name: "Renderer", load: 0.8)]
        let after = try PerformancePictureInPictureFrame.make(samples: [initial, next], colorScheme: .dark)

        let beforePixels = try #require(before.dataProvider?.data)
        let afterPixels = try #require(after.dataProvider?.data)
        #expect(beforePixels as Data != afterPixels as Data)
    }
}
