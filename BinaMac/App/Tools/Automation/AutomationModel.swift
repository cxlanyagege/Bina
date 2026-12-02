import Foundation
import OSLog
import Observation

enum AutomationEditError: LocalizedError {
    case unavailable
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .unavailable: "请先重新读取自动任务。"
        case .saveFailed: "无法保存规则。请检查本地规则文件的访问权限，然后重试。"
        }
    }
}

/// Owns rule evaluation and execution for the app session, independent of window presentation.
@MainActor
@Observable
final class AutomationModel {
    private struct ActionRun {
        let rule: AutomationRule
        let trigger: AutomationRun.Trigger
        let date: Date

        var actions: [AutomationAction] {
            if trigger == .exit, case .custom(let actions) = rule.exit { return actions }
            return rule.actions
        }

        var temporaryOwner: UUID? {
            trigger == .conditions && rule.exit == .restoreSettings ? rule.id : nil
        }
    }

    private struct ExitRequest {
        let date: Date
        let runsCustomActions: Bool
    }

    private struct Activation {
        let rule: AutomationRule
        var pendingExit: ExitRequest?
    }

    private let store: any AutomationPersisting
    private let environment: any AutomationEnvironment
    private let readKeepAwake: (KeepAwakeSetting) -> KeepAwakeSettingState
    private let setKeepAwake: (KeepAwakeSetting, Bool) throws -> Void
    private let runShortcut: (UUID) async throws -> Void
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Bina", category: "Automation")

    private var document = AutomationDocument()
    @ObservationIgnored private var lastMatches: [UUID: Bool] = [:]
    @ObservationIgnored private var activeRules: [UUID: Activation] = [:]
    @ObservationIgnored private var pendingEntries: Set<UUID> = []
    @ObservationIgnored private var restorations = AutomationSettingRestorations()
    private var runningTasks: [UUID: Task<Void, Never>] = [:]

    private(set) var isReady = false
    private(set) var loadError: String?
    private(set) var runSaveError: String?
    private(set) var canObservePower = true

    var entries: [AutomationEntry] { document.entries }

    init(
        store: any AutomationPersisting = FileAutomationStore(),
        environment: any AutomationEnvironment = MacAutomationEnvironment(),
        readKeepAwake: @escaping (KeepAwakeSetting) -> KeepAwakeSettingState,
        setKeepAwake: @escaping (KeepAwakeSetting, Bool) throws -> Void,
        runShortcut: @escaping (UUID) async throws -> Void = { try await AutomationShortcuts.system.run(id: $0) }
    ) {
        self.store = store
        self.environment = environment
        self.readKeepAwake = readKeepAwake
        self.setKeepAwake = setKeepAwake
        self.runShortcut = runShortcut
    }

    func start() {
        guard !isReady else { return }
        do {
            document = try store.load()
        } catch {
            logger.error("Could not load automation rules: \(error, privacy: .private)")
            loadError = "无法读取本地规则文件，原文件已保留。请检查文件或使用支持该格式的 Bina 版本后重试。"
            return
        }

        loadError = nil
        runSaveError = nil
        isReady = true
        canObservePower = environment.start { [weak self] in self?.checkConditions() }
        checkConditions()
    }

    func stop() {
        isReady = false
        environment.stop()
        for task in runningTasks.values { task.cancel() }
        runningTasks.removeAll()
        lastMatches.removeAll()
        activeRules.removeAll()
        pendingEntries.removeAll()
        restorations = AutomationSettingRestorations()
    }

    func save(_ rule: AutomationRule) throws {
        guard isReady else { throw AutomationEditError.unavailable }
        var update = document
        var needsNewBaseline = true
        if let index = update.entries.firstIndex(where: { $0.id == rule.id }) {
            let previous = update.entries[index].rule
            let behaviorChanged = !rule.hasSameBehavior(as: previous)
            needsNewBaseline = behaviorChanged || rule.isEnabled != previous.isEnabled
            if behaviorChanged { update.entries[index].lastRun = nil }
            update.entries[index].rule = rule
        } else {
            update.entries.append(AutomationEntry(rule: rule))
        }
        try commit(update)
        if needsNewBaseline { resetActivation(for: rule.id) }
        checkConditions()
    }

    func setEnabled(_ enabled: Bool, for id: UUID) throws {
        guard var rule = document.entries.first(where: { $0.id == id })?.rule else { return }
        rule.isEnabled = enabled
        try save(rule)
    }

    func remove(_ id: UUID) throws {
        guard isReady else { throw AutomationEditError.unavailable }
        var update = document
        update.entries.removeAll { $0.id == id }
        try commit(update)
        resetActivation(for: id)
        checkConditions()
    }

    func isRunning(_ id: UUID) -> Bool {
        runningTasks[id] != nil
    }

    func runNow(_ id: UUID) {
        guard isReady, let rule = document.entries.first(where: { $0.id == id })?.rule else { return }
        if !isRunning(id) { run(ActionRun(rule: rule, trigger: .manual, date: .now)) }
    }

    private func checkConditions() {
        guard isReady else { return }
        let snapshot = environment.snapshot()
        var nextCheck: Date?
        for entry in document.entries where entry.rule.isEnabled {
            let rule = entry.rule
            if let boundary = rule.nextBoundary(after: snapshot),
                nextCheck.map({ boundary < $0 }) ?? true
            {
                nextCheck = boundary
            }
            guard let match = rule.matches(snapshot) else { continue }
            // A first reading establishes the baseline. Missing readings preserve the last definite match.
            let previous = lastMatches.updateValue(match, forKey: rule.id)
            if previous == false, match {
                if isRunning(rule.id) {
                    if rule.exit != nil { pendingEntries.insert(rule.id) }
                } else {
                    activate(rule, at: snapshot.date)
                }
            } else if previous == true, !match {
                pendingEntries.remove(rule.id)
                requestExit(for: rule.id, request: ExitRequest(date: snapshot.date, runsCustomActions: true))
            }
        }
        environment.scheduleNextCheck(at: nextCheck)
    }

    private func activate(_ rule: AutomationRule, at date: Date) {
        if rule.exit != nil { activeRules[rule.id] = Activation(rule: rule) }
        run(ActionRun(rule: rule, trigger: .conditions, date: date))
    }

    private func resetActivation(for id: UUID) {
        lastMatches[id] = nil
        pendingEntries.remove(id)
        requestExit(for: id, request: ExitRequest(date: .now, runsCustomActions: false))
    }

    private func requestExit(for id: UUID, request: ExitRequest) {
        guard var activation = activeRules[id] else { return }
        if isRunning(id) {
            // Finish the current sequence before exiting. Disabling the rule clears a pending custom exit.
            if activation.pendingExit == nil || !request.runsCustomActions {
                activation.pendingExit = request
                activeRules[id] = activation
            }
            return
        }
        activeRules[id] = nil
        switch activation.rule.exit {
        case .custom where request.runsCustomActions:
            run(ActionRun(rule: activation.rule, trigger: .exit, date: request.date))
        case .restoreSettings:
            restoreSettings(for: activation.rule, at: request.date)
            startPendingEntry(for: id)
        default:
            startPendingEntry(for: id)
        }
    }

    private func startPendingEntry(for id: UUID) {
        guard pendingEntries.remove(id) != nil, lastMatches[id] == true,
            let rule = document.entries.first(where: { $0.id == id && $0.rule.isEnabled })?.rule
        else { return }
        activate(rule, at: .now)
    }

    private func run(_ run: ActionRun) {
        var outcomes: [AutomationRun.Outcome] = []

        // Apply leading settings in rule order without making other rules wait for a shortcut.
        for (index, action) in run.actions.enumerated() {
            switch action {
            case .setKeepAwake(let setting, let enabled):
                outcomes.append(applySetting(setting, enabled: enabled, temporaryOwner: run.temporaryOwner))
            case .runShortcut:
                runRemainingActions(run, from: index, after: outcomes)
                return
            }
        }
        finish(run, outcomes: outcomes)
    }

    private func runRemainingActions(
        _ run: ActionRun, from index: Int, after completed: [AutomationRun.Outcome]
    ) {
        runningTasks[run.rule.id] = Task { [weak self, runShortcut] in
            var outcomes = completed
            for action in run.actions[index...] {
                guard !Task.isCancelled else { return }
                switch action {
                case .setKeepAwake(let setting, let enabled):
                    guard let self else { return }
                    outcomes.append(applySetting(setting, enabled: enabled, temporaryOwner: run.temporaryOwner))
                case .runShortcut(let shortcut):
                    do {
                        try await runShortcut(shortcut.id)
                        outcomes.append(.succeeded)
                    } catch AutomationShortcutError.timedOut {
                        outcomes.append(.timedOut)
                    } catch {
                        outcomes.append(.failed(error.localizedDescription))
                    }
                }
            }
            guard !Task.isCancelled, let self else { return }
            runningTasks[run.rule.id] = nil
            finish(run, outcomes: outcomes)
        }
    }

    private func finish(_ run: ActionRun, outcomes: [AutomationRun.Outcome]) {
        record(AutomationRun(startedAt: run.date, trigger: run.trigger, outcomes: outcomes), for: run.rule)
        let id = run.rule.id
        if let request = activeRules[id]?.pendingExit {
            requestExit(for: id, request: request)
        } else {
            startPendingEntry(for: id)
        }
    }

    private func applySetting(
        _ setting: KeepAwakeSetting, enabled: Bool, temporaryOwner: UUID?
    ) -> AutomationRun.Outcome {
        let previous = temporaryOwner.map { _ in readKeepAwake(setting) }
        let outcome = writeSetting(setting, enabled: enabled)
        guard outcome == .succeeded else { return outcome }
        if let temporaryOwner, let previous {
            restorations.record(setting, for: temporaryOwner, previous: previous, current: readKeepAwake(setting))
        } else {
            restorations.forget(setting)
        }
        return outcome
    }

    private func restoreSettings(for rule: AutomationRule, at date: Date) {
        var settings: [KeepAwakeSetting] = []
        var outcomes: [AutomationRun.Outcome] = []
        for setting in restorations.settings(for: rule.id) {
            let current = readKeepAwake(setting)
            guard let target = restorations.end(setting, for: rule.id, current: current) else { continue }
            let outcome = writeSetting(setting, enabled: target)
            if outcome == .succeeded { restorations.didRestore(setting, to: readKeepAwake(setting)) }
            settings.append(setting)
            outcomes.append(outcome)
        }
        if !settings.isEmpty {
            record(
                AutomationRun(startedAt: date, trigger: .exit, outcomes: outcomes, restoredSettings: settings),
                for: rule)
        }
    }

    private func writeSetting(_ setting: KeepAwakeSetting, enabled: Bool) -> AutomationRun.Outcome {
        do {
            try setKeepAwake(setting, enabled)
            return .succeeded
        } catch {
            logger.error("Could not apply an automated keep-awake setting: \(error, privacy: .private)")
            return .failed(error.localizedDescription)
        }
    }

    private func record(_ run: AutomationRun, for rule: AutomationRule) {
        guard let index = document.entries.firstIndex(where: { $0.id == rule.id && $0.rule.hasSameBehavior(as: rule) })
        else { return }

        // The actions have already run. Keep their results visible even when the file cannot be written.
        document.entries[index].lastRun = run
        do {
            try store.save(document)
            runSaveError = nil
        } catch {
            logger.error("Could not save the latest automation result: \(error, privacy: .private)")
            runSaveError = "无法写入最近运行结果。请检查本地规则文件的访问权限。"
        }
    }

    private func commit(_ update: AutomationDocument) throws {
        do {
            try store.save(update)
            document = update
            runSaveError = nil
        } catch {
            logger.error("Could not save automation rules: \(error, privacy: .private)")
            throw AutomationEditError.saveFailed
        }
    }
}
