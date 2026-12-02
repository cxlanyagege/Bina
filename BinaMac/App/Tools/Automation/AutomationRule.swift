import Foundation

struct AutomationRule: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var isEnabled: Bool
    var conditions: [AutomationCondition]
    var actions: [AutomationAction]
    var exit: AutomationExit?

    init(
        id: UUID = UUID(), name: String, isEnabled: Bool = true, conditions: [AutomationCondition],
        actions: [AutomationAction], exit: AutomationExit? = nil
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.conditions = conditions
        self.actions = actions
        self.exit = exit
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !conditions.isEmpty && conditions.allSatisfy(\.isValid) && !actions.isEmpty
            && isExitValid
    }

    private var isExitValid: Bool {
        switch exit {
        case .restoreSettings:
            actions.contains { action in
                if case .setKeepAwake = action { return true }
                return false
            }
        case .custom(let actions): !actions.isEmpty
        case nil: true
        }
    }

    var usesPowerSource: Bool {
        conditions.contains { condition in
            if case .powerSource = condition { return true }
            return false
        }
    }

    func hasSameBehavior(as other: Self) -> Bool {
        guard conditions.elementsEqual(other.conditions, by: { $0.hasSameBehavior(as: $1) }),
            actions.elementsEqual(other.actions, by: { $0.hasSameBehavior(as: $1) })
        else { return false }
        if case .custom(let actions) = exit, case .custom(let otherActions) = other.exit {
            return actions.elementsEqual(otherActions) { $0.hasSameBehavior(as: $1) }
        }
        return exit == other.exit
    }

    func nextBoundary(after snapshot: AutomationSnapshot) -> Date? {
        conditions.compactMap { condition in
            guard case .timeWindow(let schedule) = condition else { return nil }
            return schedule.nextBoundary(after: snapshot.date, calendar: snapshot.calendar)
        }.min()
    }

    /// A definite false takes precedence over unavailable condition readings.
    func matches(_ snapshot: AutomationSnapshot) -> Bool? {
        var result: Bool? = true
        for condition in conditions {
            let match = condition.matches(snapshot)
            if match == false { return false }
            if match == nil { result = nil }
        }
        return result
    }
}

enum AutomationCondition: Codable, Equatable, Sendable {
    case timeWindow(AutomationSchedule)
    case powerSource(AutomationPowerSource)
    case applicationRunning(AutomationApplication)

    var isValid: Bool {
        switch self {
        case .timeWindow(let schedule): schedule.isValid
        case .powerSource: true
        case .applicationRunning(let application):
            !application.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func matches(_ snapshot: AutomationSnapshot) -> Bool? {
        switch self {
        case .timeWindow(let schedule): schedule.contains(snapshot.date, calendar: snapshot.calendar)
        case .powerSource(let source): snapshot.powerSource.map { $0 == source }
        case .applicationRunning(let application):
            snapshot.runningApplicationIDs.contains(application.bundleIdentifier.lowercased())
        }
    }

    func hasSameBehavior(as other: Self) -> Bool {
        if case .applicationRunning(let app) = self, case .applicationRunning(let otherApp) = other {
            return app.bundleIdentifier.lowercased() == otherApp.bundleIdentifier.lowercased()
        }
        return self == other
    }
}

struct AutomationSnapshot {
    let date: Date
    let calendar: Calendar
    let powerSource: AutomationPowerSource?
    var runningApplicationIDs: Set<String> = []
}

struct AutomationApplication: Codable, Equatable, Sendable {
    let bundleIdentifier: String
    let name: String
}

enum AutomationPowerSource: String, Codable, CaseIterable, Sendable {
    case external
    case battery
}

enum AutomationExit: Codable, Equatable, Sendable {
    case restoreSettings
    case custom([AutomationAction])
}

enum AutomationAction: Codable, Equatable, Sendable {
    case setKeepAwake(KeepAwakeSetting, enabled: Bool)
    case runShortcut(AutomationShortcut)

    func hasSameBehavior(as other: Self) -> Bool {
        if case .runShortcut(let shortcut) = self, case .runShortcut(let otherShortcut) = other {
            return shortcut.id == otherShortcut.id
        }
        return self == other
    }
}

struct AutomationShortcut: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let name: String
}

enum AutomationWeekday: Int, Codable, CaseIterable, Identifiable, Sendable {
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7
    case sunday = 1

    var id: Self { self }
}
