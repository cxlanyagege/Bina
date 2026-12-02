import Foundation
import Testing

@testable import BinaMac

@MainActor
@Suite("Automation app conditions and exits")
struct AutomationExitTests {
    private static let app = "test.fixture.editor"
    private static let secondApp = "test.fixture.viewer"

    @Test func appAndPowerConditionsRestoreBothSwitchesWhenTheAppQuits() throws {
        let environment = TestAutomationEnvironment(date: .now, powerSource: .battery)
        let switches = TestAutomationSwitches(initiallyEnabled: [.preventIdleSleep])
        var rule = appRule(exit: .restoreSettings)
        rule.conditions.append(.powerSource(.external))
        rule.actions.append(.setKeepAwake(.preventIdleSleep, enabled: false))
        let model = makeModel([rule], environment: environment, switches: switches)
        model.start()

        environment.changeRunningApplications(to: ["test.fixture.other", Self.app.uppercased()])
        #expect(switches.attempts.isEmpty)
        environment.changePower(to: .external)
        #expect(switches.state(.displayAwake).isEnabled)
        #expect(!switches.state(.preventIdleSleep).isEnabled)
        environment.changeRunningApplications(to: [Self.app])
        #expect(switches.attempts.count == 2)

        environment.changeRunningApplications(to: ["test.fixture.other"])
        #expect(!switches.state(.displayAwake).isEnabled)
        #expect(switches.state(.preventIdleSleep).isEnabled)
        let exit = try #require(model.entries.first?.lastRun)
        #expect(exit.trigger == .exit)
        #expect(exit.restoredSettings == [.displayAwake, .preventIdleSleep])
        #expect(exit.outcomes == [.succeeded, .succeeded])
        environment.changePower(to: .battery)
        #expect(switches.attempts.count == 4)
    }

    @Test func startupAndManualRunsDoNotCreateAnExitCycle() {
        let environment = TestAutomationEnvironment(date: .now)
        environment.changeRunningApplications(to: [Self.app])
        let switches = TestAutomationSwitches()
        let rule = appRule(exit: .custom([.setKeepAwake(.displayAwake, enabled: false)]))
        let model = makeModel([rule], environment: environment, switches: switches)
        model.start()

        model.runNow(rule.id)
        environment.changeRunningApplications(to: [])
        #expect(switches.attempts == [.setKeepAwake(.displayAwake, enabled: true)])
        #expect(model.entries.first?.lastRun?.trigger == .manual)

        environment.changeRunningApplications(to: [Self.app])
        environment.changeRunningApplications(to: [])
        #expect(!switches.state(.displayAwake).isEnabled)
        #expect(model.entries.first?.lastRun?.trigger == .exit)
    }

    @Test func restorationRespectsLaterManualWritesAndSkipsFailedEntryWrites() throws {
        let environment = TestAutomationEnvironment(date: .now, powerSource: .external)
        let switches = TestAutomationSwitches()
        switches.failing = [.slowRefresh]
        var rule = appRule(exit: .restoreSettings)
        rule.conditions.append(.powerSource(.external))
        rule.actions += [
            .setKeepAwake(.preventIdleSleep, enabled: true),
            .setKeepAwake(.slowRefresh, enabled: true),
        ]
        let model = makeModel([rule], environment: environment, switches: switches)
        model.start()
        environment.changeRunningApplications(to: [Self.app])
        #expect(model.entries.first?.lastRun?.outcomes.last == .failed("Fixture write failed."))

        try switches.set(.displayAwake, false)
        try switches.set(.displayAwake, true)
        environment.changePower(to: .battery)

        #expect(switches.state(.displayAwake).isEnabled)
        #expect(!switches.state(.preventIdleSleep).isEnabled)
        #expect(switches.attempts.filter { $0 == .setKeepAwake(.slowRefresh, enabled: true) }.count == 1)
        #expect(model.entries.first?.lastRun?.restoredSettings == [.preventIdleSleep])
    }

    @Test(arguments: [true, false])
    func overlappingRulesKeepTheLatestActiveValueUntilBothExit(firstRuleExitsFirst: Bool) {
        let environment = TestAutomationEnvironment(date: .now)
        let switches = TestAutomationSwitches()
        let first = appRule(exit: .restoreSettings)
        var second = appRule(Self.secondApp, exit: .restoreSettings)
        second.actions = [.setKeepAwake(.displayAwake, enabled: firstRuleExitsFirst)]
        let model = makeModel([first, second], environment: environment, switches: switches)
        model.start()

        environment.changeRunningApplications(to: [Self.app])
        environment.changeRunningApplications(to: [Self.app, Self.secondApp])
        #expect(switches.state(.displayAwake).isEnabled == firstRuleExitsFirst)

        let remaining = firstRuleExitsFirst ? Self.secondApp : Self.app
        environment.changeRunningApplications(to: [remaining])
        #expect(switches.state(.displayAwake).isEnabled)
        environment.changeRunningApplications(to: [])
        #expect(!switches.state(.displayAwake).isEnabled)
    }

    @Test func disablingARequestRestoresItsSwitchesWithoutRunningCustomActions() throws {
        let environment = TestAutomationEnvironment(date: .now)
        let switches = TestAutomationSwitches()
        let temporary = appRule(exit: .restoreSettings)
        var custom = appRule(Self.secondApp, exit: .custom([.setKeepAwake(.slowRefresh, enabled: true)]))
        custom.actions = [.setKeepAwake(.preventIdleSleep, enabled: true)]
        let model = makeModel([temporary, custom], environment: environment, switches: switches)
        model.start()
        environment.changeRunningApplications(to: [Self.app, Self.secondApp])

        try model.setEnabled(false, for: temporary.id)
        try model.setEnabled(false, for: custom.id)
        #expect(!switches.state(.displayAwake).isEnabled)
        #expect(switches.state(.preventIdleSleep).isEnabled)
        #expect(!switches.state(.slowRefresh).isEnabled)
        #expect(model.entries.first?.lastRun?.trigger == .exit)
    }

    @Test func exitWaitsForEntryAndAReopenedAppWaitsForExit() async throws {
        let entryShortcut = AutomationShortcut(id: UUID(), name: "Entry fixture")
        let exitShortcut = AutomationShortcut(id: UUID(), name: "Exit fixture")
        let (entryWait, finishEntry) = AsyncStream<Void>.makeStream()
        let (exitWait, finishExit) = AsyncStream<Void>.makeStream()
        let environment = TestAutomationEnvironment(date: .now)
        let switches = TestAutomationSwitches()
        var rule = appRule(exit: .custom([.runShortcut(exitShortcut), .setKeepAwake(.displayAwake, enabled: false)]))
        rule.actions.append(.runShortcut(entryShortcut))
        var shortcuts: [UUID] = []
        let model = makeModel([rule], environment: environment, switches: switches) { id in
            shortcuts.append(id)
            let wait = id == entryShortcut.id ? entryWait : exitWait
            for await _ in wait {}
        }
        model.start()
        environment.changeRunningApplications(to: [Self.app])
        environment.changeRunningApplications(to: [])
        environment.changeRunningApplications(to: [Self.app])
        #expect(switches.attempts == [.setKeepAwake(.displayAwake, enabled: true)])

        finishEntry.finish()
        try await waitUntil { shortcuts.count >= 2 }
        #expect(shortcuts == [entryShortcut.id, exitShortcut.id])
        #expect(model.isRunning(rule.id))
        finishExit.finish()
        try await waitUntil { !model.isRunning(rule.id) }

        #expect(shortcuts == [entryShortcut.id, exitShortcut.id, entryShortcut.id])
        #expect(
            switches.attempts == [
                .setKeepAwake(.displayAwake, enabled: true), .setKeepAwake(.displayAwake, enabled: false),
                .setKeepAwake(.displayAwake, enabled: true),
            ])
        #expect(model.entries.first?.lastRun?.trigger == .conditions)
    }

    private func appRule(_ identifier: String = Self.app, exit: AutomationExit) -> AutomationRule {
        AutomationRule(
            name: identifier,
            conditions: [.applicationRunning(AutomationApplication(bundleIdentifier: identifier, name: "Fixture App"))],
            actions: [.setKeepAwake(.displayAwake, enabled: true)], exit: exit
        )
    }

    private func makeModel(
        _ rules: [AutomationRule], environment: TestAutomationEnvironment, switches: TestAutomationSwitches,
        runShortcut: @escaping (UUID) async throws -> Void = { _ in Issue.record("Unexpected shortcut execution.") }
    ) -> AutomationModel {
        AutomationModel(
            store: TestAutomationStore(rules), environment: environment,
            readKeepAwake: switches.state, setKeepAwake: switches.set, runShortcut: runShortcut
        )
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(predicate())
    }
}

@MainActor
private final class TestAutomationSwitches {
    private var states: [KeepAwakeSetting: KeepAwakeSettingState]
    private(set) var attempts: [AutomationAction] = []
    var failing: Set<KeepAwakeSetting> = []

    init(initiallyEnabled: Set<KeepAwakeSetting> = []) {
        states = Dictionary(
            uniqueKeysWithValues: initiallyEnabled.map {
                ($0, KeepAwakeSettingState(isEnabled: true, revision: 0))
            })
    }

    func state(_ setting: KeepAwakeSetting) -> KeepAwakeSettingState {
        states[setting] ?? KeepAwakeSettingState(isEnabled: false, revision: 0)
    }

    func set(_ setting: KeepAwakeSetting, _ value: Bool) throws {
        attempts.append(.setKeepAwake(setting, enabled: value))
        if failing.contains(setting) { throw FixtureError() }
        let previous = state(setting)
        if previous.isEnabled != value {
            states[setting] = KeepAwakeSettingState(isEnabled: value, revision: previous.revision + 1)
        }
    }

    private struct FixtureError: LocalizedError {
        var errorDescription: String? { "Fixture write failed." }
    }
}
