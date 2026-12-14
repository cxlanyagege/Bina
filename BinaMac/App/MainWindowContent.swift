import SwiftUI

struct MainWindowContent: View {
    private enum Tool {
        case keepAwake
        case automation
        case troubleshooting
    }

    let keepAwake: KeepAwakeModel
    let automation: AutomationModel
    @State private var selection: Tool? = .keepAwake

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("工具") {
                    NavigationLink(value: Tool.keepAwake) {
                        Label("保持清醒", systemImage: "cup.and.saucer")
                    }
                    NavigationLink(value: Tool.automation) {
                        Label("自动任务", systemImage: "clock.badge.checkmark")
                    }
                    NavigationLink(value: Tool.troubleshooting) {
                        Label("疑难杂症", systemImage: "wrench.and.screwdriver")
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 160, ideal: 184, max: 260)
        } detail: {
            switch selection {
            case .keepAwake, .none:
                KeepAwakeView(model: keepAwake)
            case .automation:
                AutomationView(model: automation)
            case .troubleshooting:
                TroubleshootingView()
            }
        }
        .frame(minWidth: 480, minHeight: 320)
    }
}
