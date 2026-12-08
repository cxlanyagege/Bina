import AppIntents
import AppKit
import KeepAwakeCore
import KeepAwakePower
import SwiftUI
import WidgetKit

@main
@MainActor
struct BinaMacApp: App {
    @NSApplicationDelegateAdaptor(BinaMacAppDelegate.self) private var delegate

    var body: some Scene {
        let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Bina"
        WindowGroup(displayName, id: "main") {
            MainWindowContent(
                keepAwake: delegate.keepAwake,
                automation: delegate.automation,
                performance: delegate.performance,
                troubleshooting: delegate.troubleshooting
            )
        }
        .defaultSize(width: 680, height: 440)
        .commands {
            CommandGroup(replacing: .newItem) {}
            SidebarCommands()
            KeepAwakeCommands(model: delegate.keepAwake)
            HelpCommands()
        }

        Window(HelpView.title, id: HelpView.windowID) {
            HelpView()
        }
        .defaultSize(width: 560, height: 460)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()
    }
}

@MainActor
final class BinaMacAppDelegate: NSObject, NSApplicationDelegate {
    let keepAwake: KeepAwakeModel
    let automation: AutomationModel
    let performance = PerformanceMonitorModel()
    let troubleshooting = TroubleshootingModel()

    override init() {
        let displaySession = KeepAwakeSession(assertion: IdleSleepAssertion(target: .display)) {
            ControlCenter.shared.reloadControls(ofKind: KeepAwakeControlConfiguration.kind)
        }
        let systemSession = KeepAwakeSession(assertion: IdleSleepAssertion(target: .system))
        let keepAwake = KeepAwakeModel(displaySession: displaySession, systemSession: systemSession)
        self.keepAwake = keepAwake
        automation = AutomationModel(
            readKeepAwake: keepAwake.state(of:),
            setKeepAwake: { setting, enabled in
                try keepAwake.setEnabled(enabled, for: setting)
            })
        super.init()
        AppDependencyManager.shared.add(
            key: KeepAwakeControlConfiguration.sessionDependencyKey, dependency: displaySession)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        automation.start()
        ControlCenter.shared.reloadControls(ofKind: KeepAwakeControlConfiguration.kind)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        automation.stop()
        keepAwake.shutdown()
        ControlCenter.shared.reloadControls(ofKind: KeepAwakeControlConfiguration.kind)
    }
}
