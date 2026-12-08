import Foundation
import Observation

/// Keeps one sampling session alive while an in-app dashboard or Picture in Picture needs it.
@MainActor
@Observable
final class PerformanceMonitorModel {
    private(set) var samples: [PerformanceSample] = []
    let pictureInPicture = PerformancePictureInPicture()

    @ObservationIgnored private var visibleDashboards: Set<UUID> = []
    @ObservationIgnored private var sampling: Task<Void, Never>?
    @ObservationIgnored private var restoresDashboard = false

    init() {
        pictureInPicture.onActivityChange = { [weak self] in self?.updateSampling() }
    }

    func setDashboardVisible(_ visible: Bool, id: UUID) {
        if visible {
            visibleDashboards.insert(id)
        } else {
            visibleDashboards.remove(id)
        }
        updateSampling()
    }

    func restoreDashboardInNextWindow() {
        restoresDashboard = true
    }

    func takeDashboardRestoration() -> Bool {
        defer { restoresDashboard = false }
        return restoresDashboard
    }

    private func updateSampling() {
        guard !visibleDashboards.isEmpty || pictureInPicture.isInUse else {
            sampling?.cancel()
            sampling = nil
            return
        }
        guard sampling == nil else { return }
        samples = []
        sampling = Task { [weak self] in
            let sampler = MacPerformanceSampler()
            while let sample = await sampler.read(), !Task.isCancelled {
                guard let self else { return }
                self.append(sample)
                do {
                    try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(50))
                } catch {
                    return
                }
            }
        }
    }

    private func append(_ sample: PerformanceSample) {
        samples.removeAll { $0.time < sample.time - PerformanceSample.historyDuration }
        samples.append(sample)
        pictureInPicture.update(samples: samples)
    }
}
