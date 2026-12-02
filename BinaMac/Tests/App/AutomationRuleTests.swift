import Foundation
import Testing

@testable import BinaMac

private func testCalendar(in timeZone: TimeZone = .gmt) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
}

private func testDate(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
    try #require(
        testCalendar().date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)))
}

@Suite("Automation time windows")
struct AutomationScheduleTests {
    @Test func overnightWindowBelongsToTheStartingWeekday() throws {
        let calendar = testCalendar()
        let schedule = AutomationSchedule(weekdays: [.monday], hours: .init(startMinute: 22 * 60, endMinute: 2 * 60))
        let start = try testDate(11, 23, 22)
        let end = try testDate(11, 24, 2)

        #expect(!schedule.contains(start.addingTimeInterval(-1), calendar: calendar))
        #expect(schedule.contains(start, calendar: calendar))
        #expect(schedule.contains(end.addingTimeInterval(-1), calendar: calendar))
        #expect(!schedule.contains(end, calendar: calendar))
        #expect(!schedule.contains(try testDate(11, 24, 22), calendar: calendar))
        #expect(schedule.nextBoundary(after: start, calendar: calendar) == end)
        #expect(schedule.nextBoundary(after: end, calendar: calendar) == (try testDate(11, 30, 22)))
    }

    @Test func allDayUsesLocalMidnightsAcrossARepeatedHour() throws {
        let calendar = testCalendar(in: try #require(TimeZone(identifier: "America/Los_Angeles")))
        let schedule = AutomationSchedule(weekdays: [.sunday], hours: nil)
        let start = try testDate(11, 1, 7)
        let end = try testDate(11, 2, 8)

        #expect(!schedule.contains(start.addingTimeInterval(-1), calendar: calendar))
        #expect(schedule.contains(start, calendar: calendar))
        #expect(schedule.contains(end.addingTimeInterval(-1), calendar: calendar))
        #expect(schedule.nextBoundary(after: start, calendar: calendar) == end)
        #expect(!schedule.contains(end, calendar: calendar))
    }

    @Test func springForwardUsesTheNextValidInstant() throws {
        let calendar = testCalendar(in: try #require(TimeZone(identifier: "America/Los_Angeles")))
        let schedule = AutomationSchedule(weekdays: [.sunday], hours: .init(startMinute: 150, endMinute: 240))
        let start = try testDate(3, 8, 10)
        let before = start.addingTimeInterval(-1)

        #expect(schedule.nextBoundary(after: before, calendar: calendar) == start)
        #expect(!schedule.contains(before, calendar: calendar))
        #expect(schedule.contains(start, calendar: calendar))
    }

    @Test func fallBackUsesTheFirstOccurrenceOfABoundary() throws {
        let calendar = testCalendar(in: try #require(TimeZone(identifier: "America/Los_Angeles")))
        let schedule = AutomationSchedule(weekdays: [.sunday], hours: .init(startMinute: 90, endMinute: 105))
        let first = try testDate(11, 1, 8, 30)
        let second = try testDate(11, 1, 9, 30)

        #expect(schedule.contains(first, calendar: calendar))
        #expect(schedule.nextBoundary(after: first, calendar: calendar) == (try testDate(11, 1, 8, 45)))
        #expect(!schedule.contains(second, calendar: calendar))
    }
}

@MainActor
final class TestAutomationEnvironment: AutomationEnvironment {
    var date: Date
    var calendar = testCalendar()
    var powerSource: AutomationPowerSource?
    var runningApplicationIDs: Set<String> = []
    var nextCheck: Date?
    private var onChange: (@MainActor () -> Void)?

    init(date: Date, powerSource: AutomationPowerSource? = nil) {
        self.date = date
        self.powerSource = powerSource
    }

    var isObserving: Bool { onChange != nil }

    func snapshot() -> AutomationSnapshot {
        AutomationSnapshot(
            date: date, calendar: calendar, powerSource: powerSource, runningApplicationIDs: runningApplicationIDs)
    }

    func start(onChange: @escaping @MainActor () -> Void) -> Bool {
        self.onChange = onChange
        return true
    }

    func scheduleNextCheck(at date: Date?) {
        nextCheck = date
    }

    func stop() {
        nextCheck = nil
        onChange = nil
    }

    func changeTime(to date: Date) {
        self.date = date
        onChange?()
    }

    func changePower(to source: AutomationPowerSource?) {
        powerSource = source
        onChange?()
    }

    func changeRunningApplications(to identifiers: Set<String>) {
        runningApplicationIDs = Set(identifiers.map { $0.lowercased() })
        onChange?()
    }
}

@MainActor
final class TestAutomationStore: AutomationPersisting {
    var document: AutomationDocument
    var allowsWrites = true

    init(_ rules: [AutomationRule] = []) {
        document = AutomationDocument(entries: rules.map { AutomationEntry(rule: $0) })
    }

    func load() throws -> AutomationDocument {
        document
    }

    func save(_ document: AutomationDocument) throws {
        guard allowsWrites else { throw CocoaError(.fileWriteNoPermission) }
        try document.validate()
        self.document = document
    }
}

private func unexpectedSettingRead(_ setting: KeepAwakeSetting) -> KeepAwakeSettingState {
    Issue.record("Unexpected read of the \(setting) switch.")
    return KeepAwakeSettingState(isEnabled: false, revision: 0)
}

@MainActor
@Suite("Automation rules")
struct AutomationModelTests {
    @Test func matchesAllConditionsAndExecutesOnceUntilTheNextMatch() throws {
        let start = try testDate(11, 23, 9)
        let end = try testDate(11, 23, 18)
        let environment = TestAutomationEnvironment(date: start.addingTimeInterval(-60), powerSource: .battery)
        let rule = powerRule(schedule: daytime([.monday]))
        var calls = 0
        let model = AutomationModel(
            store: TestAutomationStore([rule]), environment: environment,
            readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { _, _ in
                calls += 1
            })
        model.start()

        #expect(environment.nextCheck == start)
        environment.changePower(to: .external)
        #expect(calls == 0)

        environment.changeTime(to: start)
        environment.changePower(to: .external)
        #expect(calls == 1)
        #expect(environment.nextCheck == end)
        #expect(model.entries.first?.lastRun?.trigger == .conditions)

        environment.changePower(to: .battery)
        #expect(calls == 1)
        environment.changePower(to: .external)
        #expect(calls == 2)

        environment.changeTime(to: end)
        #expect(calls == 2)
    }

    @Test func addedTimeWindowsIntersectAndEachSchedulesABoundary() throws {
        let morning = try testDate(11, 23, 9)
        let noon = try testDate(11, 23, 12)
        let afternoon = try testDate(11, 23, 14)
        var rule = powerRule(schedule: daytime([.monday]))
        rule.conditions.append(
            .timeWindow(
                AutomationSchedule(weekdays: [.monday], hours: .init(startMinute: 12 * 60, endMinute: 14 * 60))))

        let environment = TestAutomationEnvironment(date: morning.addingTimeInterval(-60))
        var calls = 0
        let model = AutomationModel(
            store: TestAutomationStore([rule]), environment: environment, readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { _, _ in calls += 1 })
        model.start()

        #expect(environment.nextCheck == morning)
        environment.changeTime(to: morning)
        #expect(environment.nextCheck == noon)
        #expect(calls == 0)

        environment.changeTime(to: noon)
        #expect(environment.nextCheck == afternoon)
        #expect(calls == 0)
        environment.changePower(to: .external)
        #expect(calls == 1)

        environment.changeTime(to: afternoon)
        environment.changePower(to: .battery)
        environment.changePower(to: .external)
        #expect(calls == 1)
    }

    @Test func launchingEnablingAndEditingEstablishTheCurrentMatch() throws {
        let rule = powerRule()
        let environment = TestAutomationEnvironment(date: try testDate(11, 23), powerSource: .external)
        var values: [Bool] = []
        let model = AutomationModel(
            store: TestAutomationStore([rule]), environment: environment,
            readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { _, enabled in
                values.append(enabled)
            })
        model.start()
        #expect(values.isEmpty)

        try model.setEnabled(false, for: rule.id)
        environment.changePower(to: .battery)
        environment.changePower(to: .external)
        try model.setEnabled(true, for: rule.id)
        #expect(values.isEmpty)

        var edit = rule
        edit.actions = [.setKeepAwake(.preventIdleSleep, enabled: false)]
        try model.save(edit)
        environment.changePower(to: .external)
        #expect(values.isEmpty)
        environment.changePower(to: .battery)
        environment.changePower(to: .external)
        #expect(values == [false])

        model.stop()
        #expect(!environment.isObserving)
        environment.changePower(to: .battery)
        environment.changePower(to: .external)
        model.start()
        #expect(values == [false])
    }

    @Test func unavailablePowerDoesNotCountAsAConditionChange() throws {
        let environment = TestAutomationEnvironment(date: try testDate(11, 23))
        var calls = 0
        let model = AutomationModel(
            store: TestAutomationStore([powerRule()]), environment: environment, readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { _, _ in calls += 1 })
        model.start()

        environment.changePower(to: .external)
        environment.changePower(to: nil)
        environment.changePower(to: .external)
        #expect(calls == 0)

        environment.changePower(to: .battery)
        environment.changePower(to: nil)
        environment.changePower(to: .external)
        #expect(calls == 1)
    }

    @Test func resamplingAfterWakeSkipsPastWindowsAndUsesTheCurrentTimeZone() throws {
        let environment = TestAutomationEnvironment(date: try testDate(11, 23, 8), powerSource: .external)
        var calls = 0
        let model = AutomationModel(
            store: TestAutomationStore([powerRule(schedule: daytime([.monday, .tuesday]))]), environment: environment,
            readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { _, _ in calls += 1 })
        model.start()

        environment.changeTime(to: try testDate(11, 23, 20))
        #expect(calls == 0)

        environment.changeTime(to: try testDate(11, 24, 8))
        #expect(calls == 0)
        environment.calendar = testCalendar(in: try #require(TimeZone(secondsFromGMT: 3600)))
        environment.changeTime(to: environment.date)
        #expect(calls == 1)
        #expect(environment.nextCheck == (try testDate(11, 24, 17)))
    }

    @Test func simultaneousBuiltInActionsFollowListOrder() throws {
        var off = powerRule()
        off.actions = [.setKeepAwake(.preventIdleSleep, enabled: false)]
        let store = TestAutomationStore([powerRule(), off])
        let environment = TestAutomationEnvironment(date: try testDate(11, 23), powerSource: .battery)
        var values: [Bool] = []
        let model = AutomationModel(
            store: store, environment: environment,
            readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { _, enabled in
                values.append(enabled)
            })
        model.start()
        environment.changePower(to: .external)

        #expect(values == [true, false])
        #expect(store.document.entries.compactMap(\.lastRun?.outcomes) == [[.succeeded], [.succeeded]])
    }

    @Test func manualRunOfADisabledRuleRecordsActionFailureAndRecovery() throws {
        var rule = powerRule()
        rule.isEnabled = false
        rule.actions.append(.setKeepAwake(.displayAwake, enabled: false))
        let store = TestAutomationStore([rule])
        let environment = TestAutomationEnvironment(date: try testDate(11, 23), powerSource: .battery)
        var actionFails = true
        let model = AutomationModel(
            store: store, environment: environment,
            readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { setting, _ in
                if setting == .preventIdleSleep, actionFails { throw AutomationTestError.actionFailed }
            })
        model.start()

        let beforeRun = Date.now
        model.runNow(rule.id)
        let lastRun = try #require(store.document.entries.first?.lastRun)
        #expect(lastRun.outcomes == [.failed("Fixture action failed."), .succeeded])
        #expect(lastRun.trigger == .manual)
        #expect(lastRun.startedAt >= beforeRun)

        actionFails = false
        model.runNow(rule.id)
        #expect(store.document.entries.first?.lastRun?.outcomes == [.succeeded, .succeeded])
        #expect(model.entries.first?.rule.isEnabled == false)
    }

    @Test func writeFailureKeepsTheSavedRuleAndReportsAnUnpersistedResult() throws {
        let rule = powerRule()
        let store = TestAutomationStore([rule])
        let environment = TestAutomationEnvironment(date: try testDate(11, 23), powerSource: .battery)
        let model = AutomationModel(
            store: store, environment: environment, readKeepAwake: unexpectedSettingRead, setKeepAwake: { _, _ in })
        model.start()

        store.allowsWrites = false
        #expect(throws: AutomationEditError.saveFailed) { try model.setEnabled(false, for: rule.id) }
        #expect(model.entries.first?.rule == rule)
        environment.changePower(to: .external)
        #expect(model.entries.first?.lastRun?.outcomes == [.succeeded])
        #expect(model.runSaveError != nil)
        #expect(store.document.entries.first?.lastRun == nil)

        store.allowsWrites = true
        try model.setEnabled(false, for: rule.id)
        #expect(model.runSaveError == nil)
        #expect(store.document.entries.first?.lastRun?.outcomes == [.succeeded])
    }

    @Test func mixedActionsRunInOrderAndContinueAfterATimeoutWithoutOverlapping() async throws {
        enum Call: Equatable {
            case setting(KeepAwakeSetting, Bool)
            case shortcut(UUID)
        }

        let shortcut = AutomationShortcut(id: UUID(), name: "Test Shortcut")
        let laterShortcut = AutomationShortcut(id: UUID(), name: "Second Test Shortcut")
        var rule = powerRule()
        rule.actions.append(contentsOf: [
            .runShortcut(shortcut), .setKeepAwake(.displayAwake, enabled: true), .runShortcut(laterShortcut),
        ])
        let store = TestAutomationStore([rule])
        let environment = TestAutomationEnvironment(date: try testDate(11, 23), powerSource: .battery)
        let (wait, finish) = AsyncStream<Void>.makeStream()
        var calls: [Call] = []
        let model = AutomationModel(
            store: store, environment: environment,
            readKeepAwake: unexpectedSettingRead,
            setKeepAwake: { setting, enabled in
                calls.append(.setting(setting, enabled))
            },
            runShortcut: { id in
                calls.append(.shortcut(id))
                if id == shortcut.id {
                    for await _ in wait {}
                    throw AutomationShortcutError.timedOut
                }
            })
        model.start()
        environment.changePower(to: .external)
        #expect(model.isRunning(rule.id))
        #expect(calls == [.setting(.preventIdleSleep, true)])

        model.runNow(rule.id)
        environment.changePower(to: .battery)
        environment.changePower(to: .external)
        finish.finish()
        let deadline = ContinuousClock.now + .seconds(2)
        while model.isRunning(rule.id), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(
            calls == [
                .setting(.preventIdleSleep, true), .shortcut(shortcut.id), .setting(.displayAwake, true),
                .shortcut(laterShortcut.id),
            ])
        #expect(!model.isRunning(rule.id))
        #expect(store.document.entries.first?.lastRun?.outcomes == [.succeeded, .timedOut, .succeeded, .succeeded])
        #expect(store.document.entries.first?.lastRun?.trigger == .conditions)
    }

    private func powerRule(schedule: AutomationSchedule? = nil) -> AutomationRule {
        var conditions: [AutomationCondition] = [.powerSource(.external)]
        if let schedule { conditions.append(.timeWindow(schedule)) }
        return AutomationRule(
            name: "Use external power", conditions: conditions,
            actions: [.setKeepAwake(.preventIdleSleep, enabled: true)]
        )
    }

    private func daytime(_ days: Set<AutomationWeekday>) -> AutomationSchedule {
        AutomationSchedule(weekdays: days, hours: .init(startMinute: 9 * 60, endMinute: 18 * 60))
    }
}

private enum AutomationTestError: LocalizedError {
    case actionFailed
    var errorDescription: String? { "Fixture action failed." }
}

@MainActor
@Suite("Automation storage")
struct AutomationStoreTests {
    @Test func roundTripsRulesAndTheirLatestOutcome() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store = FileAutomationStore(fileURL: folder.appending(path: "AutomationRules.json"))
        #expect(try store.load().entries.isEmpty)
        let now = try testDate(11, 23)
        let rule = AutomationRule(
            name: "Fixture",
            conditions: [
                .applicationRunning(AutomationApplication(bundleIdentifier: "test.fixture", name: "Fixture")),
                .timeWindow(AutomationSchedule(weekdays: [.monday], hours: nil)), .powerSource(.external),
            ],
            actions: [.setKeepAwake(.displayAwake, enabled: true)],
            exit: .custom([
                .runShortcut(AutomationShortcut(id: UUID(), name: "Fixture Shortcut")),
                .setKeepAwake(.displayAwake, enabled: false),
            ])
        )
        let run = AutomationRun(startedAt: now, trigger: .exit, outcomes: [.failed("Fixture failure"), .succeeded])
        let entry = AutomationEntry(rule: rule, lastRun: run)
        try store.save(AutomationDocument(entries: [entry]))
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }

        #expect(try store.load().entries == [entry])
        let environment = TestAutomationEnvironment(date: now)
        let model = AutomationModel(
            store: store, environment: environment, readKeepAwake: unexpectedSettingRead, setKeepAwake: { _, _ in })
        model.start()
        #expect(model.entries == [entry])
        #expect(!model.isRunning(rule.id))
        try model.remove(rule.id)
        #expect(try store.load().entries.isEmpty)
    }

    @Test func upgradesTheOriginalRuleAndItsLatestRunOnTheNextSave() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        let file = folder.appending(path: "AutomationRules.json")
        let contents = Data(
            """
            {
              "version": 1,
              "entries": [{
                "rule": {
                  "id": "9D01768F-7F95-4DA9-87C1-56B05EBF18BB",
                  "name": "Saved rule",
                  "isEnabled": false,
                  "schedule": {"weekdays": [2], "hours": {"startMinute": 540, "endMinute": 1080}},
                  "powerSource": "external",
                  "action": {"setKeepAwake": {"_0": "displayAwake", "enabled": true}}
                },
                "lastRun": {"startedAt": 0, "trigger": "conditions", "outcome": {"failed": {"_0": "Saved failure"}}}
              }]
            }
            """.utf8)
        try contents.write(to: file)
        let store = FileAutomationStore(fileURL: file)
        let document = try store.load()
        let entry = try #require(document.entries.first)

        #expect(entry.id.uuidString == "9D01768F-7F95-4DA9-87C1-56B05EBF18BB")
        #expect(entry.rule.name == "Saved rule")
        #expect(!entry.rule.isEnabled)
        #expect(
            entry.rule.conditions == [
                .timeWindow(AutomationSchedule(weekdays: [.monday], hours: .init(startMinute: 540, endMinute: 1080))),
                .powerSource(.external),
            ])
        #expect(entry.rule.actions == [.setKeepAwake(.displayAwake, enabled: true)])
        #expect(
            entry.lastRun
                == AutomationRun(
                    startedAt: Date(timeIntervalSinceReferenceDate: 0), trigger: .conditions,
                    outcomes: [.failed("Saved failure")]))
        #expect(try Data(contentsOf: file) == contents)

        try store.save(document)
        let saved = try JSONDecoder().decode(AutomationDocument.self, from: Data(contentsOf: file))
        #expect(saved.version == 3)
        #expect(try store.load().entries == [entry])
    }

    @Test func readsVersionTwoWithoutAddingExitActionsOrLosingHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        let store = FileAutomationStore(fileURL: folder.appending(path: "AutomationRules.json"))
        let rule = AutomationRule(
            name: "Version two",
            conditions: [.powerSource(.external)],
            actions: [.setKeepAwake(.displayAwake, enabled: true), .setKeepAwake(.preventIdleSleep, enabled: true)]
        )
        let run = AutomationRun(
            startedAt: try testDate(11, 23), trigger: .conditions, outcomes: [.succeeded, .succeeded])
        let entry = AutomationEntry(rule: rule, lastRun: run)
        let original = try JSONEncoder().encode(AutomationDocument(version: 2, entries: [entry]))
        try original.write(to: store.fileURL)

        let migrated = try store.load()
        #expect(migrated.version == AutomationDocument.currentVersion)
        #expect(migrated.entries == [entry])
        #expect(try Data(contentsOf: store.fileURL) == original)
    }

    @Test(arguments: ["{", #"{"version":99,"entries":[]}"#])
    func preservesUnreadableFileAndKeepsSchedulingPaused(_ contents: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        let file = folder.appending(path: "AutomationRules.json")
        let bytes = Data(contents.utf8)
        try bytes.write(to: file)
        let store = FileAutomationStore(fileURL: file)
        let environment = TestAutomationEnvironment(date: try testDate(11, 23), powerSource: .external)
        let model = AutomationModel(
            store: store, environment: environment, readKeepAwake: unexpectedSettingRead, setKeepAwake: { _, _ in })
        model.start()

        #expect(!model.isReady)
        #expect(model.loadError != nil)
        #expect(!environment.isObserving)
        let rule = AutomationRule(
            name: "Fixture", conditions: [.powerSource(.external)],
            actions: [.setKeepAwake(.displayAwake, enabled: true)])
        #expect(throws: AutomationEditError.unavailable) { try model.save(rule) }
        #expect(try Data(contentsOf: file) == bytes)

        try store.save(AutomationDocument(entries: [AutomationEntry(rule: rule)]))
        model.start()
        #expect(model.isReady)
        #expect(model.loadError == nil)
        #expect(environment.isObserving)
        #expect(model.entries.first?.lastRun == nil)
    }
}
