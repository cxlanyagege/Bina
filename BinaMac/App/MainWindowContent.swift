import SwiftUI

struct MainWindowContent: View {
    private enum Tool {
        case keepAwake
        case appManagement
        case automation
        case performance
        case troubleshooting
    }

    let keepAwake: KeepAwakeModel
    let automation: AutomationModel
    let performance: PerformanceMonitorModel
    let troubleshooting: TroubleshootingModel
    @State private var selection: Tool? = .keepAwake
    @State private var didRequestAppManagementDiskAccess = false
    @State private var appManagement = AppManagementModel()

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("工具") {
                    NavigationLink(value: Tool.keepAwake) {
                        Label("保持清醒", systemImage: "cup.and.saucer")
                    }
                    NavigationLink(value: Tool.appManagement) {
                        Label("应用管理", systemImage: "square.grid.2x2")
                    }
                    NavigationLink(value: Tool.automation) {
                        Label("自动任务", systemImage: "clock.badge.checkmark")
                    }
                    NavigationLink(value: Tool.performance) {
                        Label("性能监测", systemImage: "waveform.path.ecg")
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
            case .appManagement:
                AppManagementView(model: appManagement, didRequestDiskAccess: $didRequestAppManagementDiskAccess)
            case .automation:
                AutomationView(model: automation)
            case .performance:
                let selection = $selection
                PerformanceMonitorView(model: performance) { selection.wrappedValue = .performance }
            case .troubleshooting:
                TroubleshootingView(model: troubleshooting)
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        .onAppear {
            if performance.takeDashboardRestoration() { selection = .performance }
        }
    }
}
