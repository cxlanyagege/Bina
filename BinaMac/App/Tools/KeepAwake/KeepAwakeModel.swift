import Foundation
import KeepAwakeCore
import OSLog
import Observation

enum KeepAwakeSetting: String, Codable, CaseIterable, Sendable {
    case displayAwake
    case preventIdleSleep
    case slowRefresh
}

struct KeepAwakeSettingState: Equatable {
    let isEnabled: Bool
    let revision: UInt64
}

@MainActor
@Observable
final class KeepAwakeModel {
    private let displaySession: KeepAwakeSession
    private let systemSession: KeepAwakeSession
    private let refreshRateSession: DisplayRefreshRateSession
    var errorMessage: String?

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Bina", category: "KeepAwake")

    init(
        displaySession: KeepAwakeSession,
        systemSession: KeepAwakeSession,
        refreshRateSession: DisplayRefreshRateSession = DisplayRefreshRateSession()
    ) {
        self.displaySession = displaySession
        self.systemSession = systemSession
        self.refreshRateSession = refreshRateSession
    }

    var keepsDisplayAwake: Bool {
        get { displaySession.isActive }
        set { apply { try setEnabled(newValue, for: .displayAwake) } }
    }

    // This reflects Bina's system assertion. macOS and other apps can also affect idle sleep.
    var keepsSystemAwake: Bool {
        get { systemSession.isActive }
        set { apply { try setEnabled(newValue, for: .preventIdleSleep) } }
    }

    var slowsRefreshRate: Bool {
        get { refreshRateSession.isActive }
        set { apply { try setEnabled(newValue, for: .slowRefresh) } }
    }

    func state(of setting: KeepAwakeSetting) -> KeepAwakeSettingState {
        switch setting {
        case .displayAwake: KeepAwakeSettingState(isEnabled: keepsDisplayAwake, revision: displaySession.revision)
        case .preventIdleSleep: KeepAwakeSettingState(isEnabled: keepsSystemAwake, revision: systemSession.revision)
        case .slowRefresh: KeepAwakeSettingState(isEnabled: slowsRefreshRate, revision: refreshRateSession.revision)
        }
    }

    /// Applies a setting and lets the caller present any system operation failure.
    func setEnabled(_ enabled: Bool, for setting: KeepAwakeSetting) throws {
        switch setting {
        case .displayAwake: try displaySession.setEnabled(enabled)
        case .preventIdleSleep: try systemSession.setEnabled(enabled)
        case .slowRefresh: try refreshRateSession.setEnabled(enabled)
        }
    }

    func shutdown() {
        // Process exit also removes assertions if explicit cleanup fails.
        keepsDisplayAwake = false
        keepsSystemAwake = false
        slowsRefreshRate = false
    }

    private func apply(_ change: () throws -> Void) {
        do {
            try change()
            errorMessage = nil
        } catch {
            logger.error("Keep-awake operation failed: \(String(reflecting: error), privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }
}
