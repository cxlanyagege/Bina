import SwiftUI
import UniformTypeIdentifiers

struct AutomationRuleEditor: View {
    private struct Module<Value>: Identifiable {
        let id = UUID()
        var value: Value
    }

    private enum ActionDraft {
        struct Setting {
            var setting = KeepAwakeSetting.displayAwake
            var enabled = true
        }

        case setting(Setting)
        case shortcut(AutomationShortcut?)

        init(_ action: AutomationAction) {
            switch action {
            case .setKeepAwake(let setting, let enabled): self = .setting(Setting(setting: setting, enabled: enabled))
            case .runShortcut(let shortcut): self = .shortcut(shortcut)
            }
        }

        var keepAwake: Setting? {
            get {
                if case .setting(let settings) = self { return settings }
                return nil
            }
            set {
                if let newValue { self = .setting(newValue) }
            }
        }

        var selectedShortcut: AutomationShortcut? {
            if case .shortcut(let shortcut) = self { return shortcut }
            return nil
        }

        func configuredAction(using shortcuts: [AutomationShortcut]) -> AutomationAction? {
            switch self {
            case .setting(let settings):
                return .setKeepAwake(settings.setting, enabled: settings.enabled)
            case .shortcut(let shortcut):
                guard let shortcut else { return nil }
                return .runShortcut(shortcuts.first(where: { $0.id == shortcut.id }) ?? shortcut)
            }
        }
    }

    private enum ShortcutList {
        case idle
        case loading
        case available([AutomationShortcut])
        case unavailable
    }

    private enum ExitMode: Hashable {
        case none
        case restoreSettings
        case custom
    }

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var conditions: [Module<AutomationCondition>]
    @State private var actions: [Module<ActionDraft>]
    @State private var exitMode: ExitMode
    @State private var exitActions: [Module<ActionDraft>]
    @State private var expandedModule: UUID?
    @State private var saveError: String?
    @State private var shortcutList = ShortcutList.idle
    @State private var shortcutReload = 0
    @State private var choosesApplication = false
    @State private var replacedApplicationModule: UUID?

    private let ruleID: UUID
    private let isEnabled: Bool
    private let isEditing: Bool
    private let onSave: (AutomationRule) throws -> Void

    init(rule: AutomationRule?, onSave: @escaping (AutomationRule) throws -> Void) {
        ruleID = rule?.id ?? UUID()
        isEnabled = rule?.isEnabled ?? true
        isEditing = rule != nil
        _name = State(initialValue: rule?.name ?? "")
        _conditions = State(initialValue: rule?.conditions.map { Module(value: $0) } ?? [])
        _actions = State(initialValue: rule?.actions.map { Module(value: ActionDraft($0)) } ?? [])
        switch rule?.exit {
        case .restoreSettings:
            _exitMode = State(initialValue: .restoreSettings)
            _exitActions = State(initialValue: [])
        case .custom(let actions):
            _exitMode = State(initialValue: .custom)
            _exitActions = State(initialValue: actions.map { Module(value: ActionDraft($0)) })
        case nil:
            _exitMode = State(initialValue: .none)
            _exitActions = State(initialValue: [])
        }
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(isEditing ? "编辑规则" : "新建规则")
                .font(.headline)
                .padding(.vertical, 14)

            Form {
                TextField("规则名称", text: $name)

                Section("条件（全部满足）") {
                    ForEach($conditions) { $module in
                        let id = module.id
                        conditionFields($module.value, id: id) { conditions.removeAll { $0.id == id } }
                    }

                    Menu("添加条件", systemImage: "plus") {
                        Button("时间段", systemImage: AutomationSymbol.timeWindow) {
                            let schedule = AutomationSchedule(
                                weekdays: Set(AutomationWeekday.allCases), hours: AutomationTimeFields.defaultHours)
                            addModule(.timeWindow(schedule), to: $conditions)
                        }
                        Button("供电状态", systemImage: AutomationSymbol.powerSource) {
                            addModule(.powerSource(.external), to: $conditions)
                        }
                        Button("应用正在运行…", systemImage: AutomationSymbol.application) { chooseApplication() }
                    }
                }

                Section("执行动作（按顺序）") {
                    actionModules($actions, addTitle: "添加动作", showShortcutControls: usesEntryShortcuts)
                }

                Section("退出动作") {
                    Picker("退出动作", selection: $exitMode) {
                        Text("无").tag(ExitMode.none)
                        Label("还原 Bina 开关", systemImage: AutomationSymbol.restoreSettings).tag(ExitMode.restoreSettings)
                        Text("自定义").tag(ExitMode.custom)
                    }
                    .labelsHidden()
                    if exitMode == .restoreSettings, !actions.contains(where: { $0.value.keepAwake != nil }) {
                        Text("还原需要至少一个 Bina 开关。").font(.footnote).foregroundStyle(.secondary)
                    }
                    if exitMode == .custom {
                        actionModules(
                            $exitActions, addTitle: "添加退出动作",
                            showShortcutControls: !usesEntryShortcuts && usesExitShortcuts)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()

            HStack {
                if let saveError {
                    Text(saveError).foregroundStyle(.red).font(.footnote)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(candidate == nil)
            }
            .padding(16)
        }
        .frame(width: 520, height: 510)
        .fileImporter(isPresented: $choosesApplication, allowedContentTypes: [.applicationBundle]) { result in
            selectApplication(result)
        }
        .task(id: usesEntryShortcuts || usesExitShortcuts ? shortcutReload : nil) {
            if usesEntryShortcuts || usesExitShortcuts { await loadShortcuts() }
        }
    }

    @ViewBuilder
    private func conditionFields(
        _ condition: Binding<AutomationCondition>, id: UUID, remove: @escaping () -> Void
    ) -> some View {
        let value = condition.wrappedValue
        let summary = value.isValid ? value.summary : "请完成设置"
        if let schedule = Binding(condition.schedule) {
            ModuleFields(
                title: "时间段", summary: summary, systemImage: value.systemImage,
                isExpanded: expansion(for: id), remove: remove
            ) {
                AutomationTimeFields(schedule: schedule)
            }
        } else if let source = Binding(condition.selectedPowerSource) {
            ModuleFields(
                title: "供电状态", summary: summary, systemImage: value.systemImage,
                isExpanded: expansion(for: id), remove: remove
            ) {
                Picker("供电状态", selection: source) {
                    ForEach(AutomationPowerSource.allCases, id: \.self) { source in
                        Label(source.title, systemImage: source.systemImage).tag(source)
                    }
                }
                .labelsHidden()
            }
        } else if case .applicationRunning(let application) = value {
            ModuleFields(
                title: "应用正在运行", summary: application.name, systemImage: value.systemImage,
                isExpanded: expansion(for: id), remove: remove
            ) {
                Button("\(application.name)…") { chooseApplication(replacing: id) }
                    .help("更换应用")
            }
        }
    }

    @ViewBuilder
    private func actionModules(
        _ modules: Binding<[Module<ActionDraft>]>, addTitle: LocalizedStringKey, showShortcutControls: Bool
    ) -> some View {
        ForEach(modules) { $module in
            let id = module.id
            actionFields($module.value, id: id) { modules.wrappedValue.removeAll { $0.id == id } }
        }
        HStack {
            Menu(addTitle, systemImage: "plus") {
                Button("Bina 开关", systemImage: AutomationSymbol.keepAwake) { addModule(.setting(.init()), to: modules) }
                Button("快捷指令", systemImage: AutomationSymbol.shortcut) { addModule(.shortcut(nil), to: modules) }
            }
            Spacer()
            if showShortcutControls { shortcutListControls }
        }
    }

    @ViewBuilder
    private func actionFields(_ action: Binding<ActionDraft>, id: UUID, remove: @escaping () -> Void) -> some View {
        let configured = action.wrappedValue.configuredAction(using: availableShortcuts)
        let summary =
            if case .runShortcut(let shortcut)? = configured {
                shortcut.name
            } else {
                configured?.summary ?? "请选择"
            }
        if let settings = Binding(action.keepAwake) {
            ModuleFields(
                title: "Bina 开关", summary: summary, systemImage: settings.wrappedValue.setting.systemImage,
                isExpanded: expansion(for: id), remove: remove
            ) {
                HStack(spacing: 12) {
                    Picker("开关", selection: settings.setting) {
                        ForEach(KeepAwakeSetting.allCases, id: \.self) { setting in
                            Label(setting.title, systemImage: setting.systemImage).tag(setting)
                        }
                    }
                    .labelsHidden()
                    Picker("设为", selection: settings.enabled) {
                        Text("开启").tag(true)
                        Text("关闭").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        } else {
            ModuleFields(
                title: "快捷指令", summary: summary, systemImage: AutomationSymbol.shortcut,
                isExpanded: expansion(for: id), remove: remove
            ) {
                shortcutFields(action)
            }
        }
    }

    private func addModule<Value>(_ value: Value, to modules: Binding<[Module<Value>]>) {
        let module = Module(value: value)
        modules.wrappedValue.append(module)
        expandedModule = module.id
    }

    private func expansion(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { expandedModule == id },
            set: { expanded in
                if expanded {
                    expandedModule = id
                } else if expandedModule == id {
                    expandedModule = nil
                }
            }
        )
    }

    private var usesEntryShortcuts: Bool { containsShortcut(actions) }

    private var usesExitShortcuts: Bool { exitMode == .custom && containsShortcut(exitActions) }

    private func containsShortcut(_ modules: [Module<ActionDraft>]) -> Bool {
        modules.contains { module in
            if case .shortcut = module.value { return true }
            return false
        }
    }

    private var availableShortcuts: [AutomationShortcut] {
        if case .available(let shortcuts) = shortcutList { return shortcuts }
        return []
    }

    private func shortcutFields(_ action: Binding<ActionDraft>) -> some View {
        var choices = availableShortcuts
        let selected = action.wrappedValue.selectedShortcut
        let isMissing = selected.map { shortcut in !choices.contains(where: { $0.id == shortcut.id }) } ?? false
        if let selected, isMissing { choices.append(selected) }
        let duplicateNames = Set(Dictionary(grouping: choices, by: \.name).filter { $0.value.count > 1 }.keys)
        let selection = Binding<UUID?>(
            get: { action.wrappedValue.selectedShortcut?.id },
            set: { id in action.wrappedValue = .shortcut(choices.first { $0.id == id }) }
        )
        return VStack(alignment: .leading, spacing: 4) {
            Picker("快捷指令", selection: selection) {
                Text("请选择").tag(nil as UUID?)
                ForEach(choices) { shortcut in
                    let label =
                        duplicateNames.contains(shortcut.name)
                        ? "\(shortcut.name) (\(shortcut.id.uuidString.prefix(8)))" : shortcut.name
                    Text(label).tag(Optional(shortcut.id))
                }
            }
            .labelsHidden()
            if case .available = shortcutList, isMissing {
                Text("所选快捷指令不可用，请重新选择。").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var shortcutListControls: some View {
        if case .loading = shortcutList {
            ProgressView().controlSize(.small).accessibilityLabel("正在读取快捷指令")
        } else {
            switch shortcutList {
            case .unavailable:
                Text("无法读取快捷指令。").font(.footnote).foregroundStyle(.secondary)
            case .available(let shortcuts) where shortcuts.isEmpty:
                Text("没有可用的快捷指令。").font(.footnote).foregroundStyle(.secondary)
            default:
                EmptyView()
            }
            Button("刷新快捷指令", systemImage: "arrow.clockwise") { shortcutReload += 1 }
                .labelStyle(.iconOnly)
                .help("刷新快捷指令")
        }
    }

    private var candidate: AutomationRule? {
        guard let actions = configuredActions(actions) else { return nil }
        let exit: AutomationExit?
        switch exitMode {
        case .none: exit = nil
        case .restoreSettings: exit = .restoreSettings
        case .custom:
            guard let actions = configuredActions(exitActions) else { return nil }
            exit = .custom(actions)
        }
        let rule = AutomationRule(
            id: ruleID, name: name.trimmingCharacters(in: .whitespacesAndNewlines), isEnabled: isEnabled,
            conditions: conditions.map(\.value), actions: actions, exit: exit
        )
        return rule.isValid ? rule : nil
    }

    private func configuredActions(_ modules: [Module<ActionDraft>]) -> [AutomationAction]? {
        let shortcuts = availableShortcuts
        let actions = modules.compactMap { $0.value.configuredAction(using: shortcuts) }
        return actions.count == modules.count ? actions : nil
    }

    private func chooseApplication(replacing id: UUID? = nil) {
        replacedApplicationModule = id
        choosesApplication = true
    }

    private func selectApplication(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let condition = AutomationCondition.applicationRunning(try AutomationApplication(reading: url))
            if let id = replacedApplicationModule {
                guard let index = conditions.firstIndex(where: { $0.id == id }) else { return }
                conditions[index].value = condition
            } else {
                addModule(condition, to: $conditions)
            }
            saveError = nil
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            saveError = "无法读取应用标识，请重新选择 .app 文件。"
        }
    }

    private func loadShortcuts() async {
        shortcutList = .loading
        do {
            let list = try await AutomationShortcuts.system.list()
            guard !Task.isCancelled else { return }
            shortcutList = .available(list)
        } catch {
            guard !Task.isCancelled else { return }
            shortcutList = .unavailable
        }
    }

    private func save() {
        guard let candidate else { return }
        do {
            try onSave(candidate)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

private struct ModuleFields<Fields: View>: View {
    let title: String
    let summary: String
    let systemImage: String
    @Binding var isExpanded: Bool
    let remove: () -> Void
    @ViewBuilder var fields: Fields

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DisclosureGroup(isExpanded: $isExpanded) {
                fields.padding(.top, 8)
            } label: {
                HStack(spacing: 10) {
                    Label(title, systemImage: systemImage)
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                    if !isExpanded {
                        Text(summary).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("移除\(title)", systemImage: "minus.circle", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("移除\(title)")
        }
        .padding(.vertical, 4)
    }
}

extension AutomationCondition {
    fileprivate var schedule: AutomationSchedule? {
        get {
            if case .timeWindow(let schedule) = self { return schedule }
            return nil
        }
        set {
            if let newValue { self = .timeWindow(newValue) }
        }
    }

    fileprivate var selectedPowerSource: AutomationPowerSource? {
        get {
            if case .powerSource(let source) = self { return source }
            return nil
        }
        set {
            if let newValue { self = .powerSource(newValue) }
        }
    }
}
