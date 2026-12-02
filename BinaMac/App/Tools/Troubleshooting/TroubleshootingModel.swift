import Foundation
import Observation

@MainActor
@Observable
final class TroubleshootingModel {
    enum ParallelsRun {
        case running
        case finished(ParallelsSharedApplications.Report)
        case failed(String)
    }

    private(set) var parallelsRun: ParallelsRun?

    var isRebuildingParallels: Bool {
        if case .running = parallelsRun { return true }
        return false
    }

    func rebuildParallelsSharedApplications() async {
        guard !isRebuildingParallels else { return }
        parallelsRun = .running
        do {
            parallelsRun = .finished(try await ParallelsSharedApplications.deleteChildFolders())
        } catch {
            parallelsRun = .failed(error.localizedDescription)
        }
    }
}
