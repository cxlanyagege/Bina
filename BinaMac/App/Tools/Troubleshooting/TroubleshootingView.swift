import SwiftUI

struct TroubleshootingView: View {
    let model: TroubleshootingModel

    var body: some View {
        Form {
            Section {
                Text("永久删除 ~/\(ParallelsSharedApplications.folderName) 下的所有子文件夹及其内容。")
                    .foregroundStyle(.secondary)
                Button("重建 Parallels Desktop 共享应用文件夹", role: .destructive) {
                    Task { await model.rebuildParallelsSharedApplications() }
                }
                .disabled(model.isRebuildingParallels)

                parallelsStatus
            }
        }
        .formStyle(.grouped)
        .navigationTitle("疑难杂症")
    }

    @ViewBuilder
    private var parallelsStatus: some View {
        switch model.parallelsRun {
        case .running:
            ProgressView("正在删除子文件夹…")
                .controlSize(.small)
        case .finished(let report):
            if report.removedCount == 0 && report.failures.isEmpty {
                Text("没有需要删除的子文件夹。")
            } else {
                Text("已删除 \(report.removedCount) 个子文件夹。")
            }
            if !report.failures.isEmpty {
                Label("有 \(report.failures.count) 个项目处理失败", systemImage: "exclamationmark.triangle")
                ForEach(report.failures) { failure in
                    LabeledContent(failure.name) {
                        Text(failure.reason)
                    }
                }
            }
        case .failed(let reason):
            Label("无法清理共享应用文件夹", systemImage: "exclamationmark.triangle")
            Text(reason)
        case nil:
            EmptyView()
        }
    }
}
