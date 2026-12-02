import SwiftUI

struct AutomationView: View {
    private struct EditorRequest: Identifiable {
        var id = UUID()
        var rule: AutomationRule?
    }

    let model: AutomationModel
    @State private var editor: EditorRequest?
    @State private var pendingDeletion: AutomationRule?
    @State private var editError: String?

    var body: some View {
        Group {
            if let error = model.loadError {
                ContentUnavailableView {
                    Label("无法载入自动任务", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("重新读取", action: model.start)
                }
            } else if !model.isReady {
                ProgressView("正在载入规则…")
            } else if model.entries.isEmpty {
                ContentUnavailableView("还没有自动任务", systemImage: "clock.badge.checkmark")
            } else {
                List(model.entries) { entry in
                    ruleRow(entry)
                }
                .listStyle(.inset)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let message = model.runSaveError {
                        notice(message)
                    }
                    if !model.canObservePower, model.entries.contains(where: { $0.rule.usesPowerSource }) {
                        notice("暂时无法监听供电变化。请重新打开 Bina。")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("自动任务")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新建规则…", systemImage: "plus") { editor = EditorRequest() }
                    .labelStyle(.iconOnly)
                    .help("新建规则")
                    .disabled(!model.isReady)
            }
        }
        .sheet(item: $editor) { request in
            AutomationRuleEditor(rule: request.rule, onSave: model.save)
        }
        .alert(
            "删除规则？",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { rule in
            Button("删除", role: .destructive) { edit { try model.remove(rule.id) } }
            Button("取消", role: .cancel) {}
        } message: { rule in
            Text("删除「\(rule.name)」和它的运行记录。")
        }
        .alert(
            "无法更改规则",
            isPresented: Binding(
                get: { editError != nil },
                set: { if !$0 { editError = nil } }
            )
        ) {
            Button("好", role: .cancel) { editError = nil }
        } message: {
            Text(editError ?? "")
        }
    }

    private func ruleRow(_ entry: AutomationEntry) -> some View {
        let rule = entry.rule
        let conditions = rule.conditions.map(\.summary).joined(separator: " 且 ")
        let actions = rule.actions.map(\.summary).joined(separator: " → ")
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(rule.name).font(.headline)
                Text(conditions).foregroundStyle(.secondary)
                Text(actions)
                runStatus(entry)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Toggle(
                    "启用\(rule.name)",
                    isOn: Binding(
                        get: { rule.isEnabled },
                        set: { enabled in edit { try model.setEnabled(enabled, for: rule.id) } }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)

                Button {
                    model.runNow(rule.id)
                } label: {
                    Image(systemName: "play.fill")
                }
                .disabled(model.isRunning(rule.id))
                .accessibilityLabel("立即运行\(rule.name)")
                .help("立即运行")

                Menu {
                    Button("编辑规则…") { editor = EditorRequest(rule: rule) }
                    Button("删除规则…", role: .destructive) { pendingDeletion = rule }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuIndicator(.hidden)
                .accessibilityLabel("管理\(rule.name)")
                .help("编辑或删除规则")
            }
            .controlSize(.small)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func runStatus(_ entry: AutomationEntry) -> some View {
        if model.isRunning(entry.id) {
            Text("正在运行…").font(.caption).foregroundStyle(.secondary)
        } else if let run = entry.lastRun {
            let failures = run.outcomes.indices.filter { run.outcomes[$0] != .succeeded }
            let actionNames = run.actionNames(for: entry.rule)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(run.trigger.title)
                    Text(run.startedAt, format: .dateTime.month().day().hour().minute())
                    if failures.isEmpty {
                        Label("成功", systemImage: "checkmark.circle")
                    } else if failures.count < run.outcomes.count {
                        Label("部分失败", systemImage: "exclamationmark.circle")
                    } else if run.outcomes.allSatisfy({ $0 == .timedOut }) {
                        Label("超时", systemImage: "clock")
                    } else {
                        Label("失败", systemImage: "exclamationmark.circle")
                    }
                }
                ForEach(failures, id: \.self) { index in
                    let detail = run.outcomes[index].failureDescription
                    if actionNames.count > 1 || run.trigger == .exit {
                        Text("\(actionNames[index]) · \(detail)")
                    } else {
                        Text(detail)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
            Text("尚未运行").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func notice(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.bar)
    }

    private func edit(_ change: () throws -> Void) {
        do { try change() } catch { editError = error.localizedDescription }
    }
}

extension AutomationRun {
    fileprivate func actionNames(for rule: AutomationRule) -> [String] {
        if trigger == .exit {
            if let restoredSettings { return restoredSettings.map { "还原「\($0.title)」" } }
            if case .custom(let actions) = rule.exit { return actions.map(\.summary) }
        }
        return rule.actions.map(\.summary)
    }
}

extension AutomationRun.Trigger {
    fileprivate var title: String {
        switch self {
        case .conditions: "自动运行"
        case .manual: "手动运行"
        case .exit: "退出动作"
        }
    }
}

extension AutomationRun.Outcome {
    fileprivate var failureDescription: String {
        switch self {
        case .succeeded: ""
        case .failed(let message): message
        case .timedOut: AutomationShortcutError.timedOut.localizedDescription
        }
    }
}

extension AutomationCondition {
    var summary: String {
        switch self {
        case .timeWindow(let schedule): schedule.summary
        case .powerSource(let source): source.title
        case .applicationRunning(let application): "「\(application.name)」正在运行"
        }
    }
}

extension AutomationPowerSource {
    var title: String {
        switch self {
        case .external: "使用外接电源"
        case .battery: "使用电池"
        }
    }
}

extension KeepAwakeSetting {
    var title: String {
        switch self {
        case .displayAwake: "保持常亮"
        case .preventIdleSleep: "不要入眠"
        case .slowRefresh: "缓慢刷新"
        }
    }
}

extension AutomationWeekday {
    var shortTitle: String {
        switch self {
        case .monday: "一"
        case .tuesday: "二"
        case .wednesday: "三"
        case .thursday: "四"
        case .friday: "五"
        case .saturday: "六"
        case .sunday: "日"
        }
    }
}

extension AutomationSchedule {
    var summary: String {
        let days =
            weekdays.count == AutomationWeekday.allCases.count
            ? "每天"
            : AutomationWeekday.allCases.filter(weekdays.contains).map { "周\($0.shortTitle)" }.joined(separator: "、")
        guard let hours else { return "\(days)全天" }
        let endDay = hours.spansMidnight ? "次日 " : ""
        return "\(days) \(Self.clockTime(hours.startMinute))–\(endDay)\(Self.clockTime(hours.endMinute))"
    }

    private static func clockTime(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

extension AutomationAction {
    var summary: String {
        switch self {
        case .setKeepAwake(let setting, let enabled):
            "\(enabled ? "开启" : "关闭")「\(setting.title)」"
        case .runShortcut(let shortcut):
            "运行快捷指令「\(shortcut.name)」"
        }
    }
}
