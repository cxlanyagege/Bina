import Foundation

struct AutomationRun: Codable, Equatable {
    enum Trigger: String, Codable {
        case conditions
        case manual
        case exit
    }

    enum Outcome: Codable, Equatable {
        case succeeded
        case failed(String)
        case timedOut
    }

    let startedAt: Date
    let trigger: Trigger
    /// Results share the order of the actions in the rule that ran.
    let outcomes: [Outcome]
    /// Automatic restorations produce a runtime subset of the rule's settings.
    var restoredSettings: [KeepAwakeSetting]? = nil
}

struct AutomationEntry: Identifiable, Codable, Equatable {
    var rule: AutomationRule
    var lastRun: AutomationRun?

    var id: UUID { rule.id }

    var isValid: Bool {
        guard rule.isValid else { return false }
        guard let lastRun else { return true }
        let count = lastRun.outcomes.count
        if lastRun.trigger != .exit {
            return lastRun.restoredSettings == nil && count == rule.actions.count
        }
        switch rule.exit {
        case .custom(let actions): return lastRun.restoredSettings == nil && count == actions.count
        case .restoreSettings: return count > 0 && lastRun.restoredSettings?.count == count
        case nil: return false
        }
    }
}

struct AutomationDocument: Codable {
    static let currentVersion = 3
    var version = currentVersion
    var entries: [AutomationEntry] = []

    func validate() throws {
        guard version == Self.currentVersion else { throw AutomationFileError.unsupportedVersion }
        guard entries.allSatisfy(\.isValid), Set(entries.map(\.id)).count == entries.count else {
            throw AutomationFileError.invalidRules
        }
    }
}

enum AutomationFileError: Error {
    case unsupportedVersion
    case invalidRules
}

@MainActor
protocol AutomationPersisting {
    func load() throws -> AutomationDocument
    func save(_ document: AutomationDocument) throws
}

/// Stores rules per app bundle identifier so local test builds use their own rule file.
struct FileAutomationStore: AutomationPersisting {
    let fileURL: URL

    init(
        fileURL: URL = URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "cxlanyagege.Bina.Mac", directoryHint: .isDirectory)
            .appending(path: "AutomationRules.json", directoryHint: .notDirectory)
    ) {
        self.fileURL = fileURL
    }

    func load() throws -> AutomationDocument {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return AutomationDocument()
        }
        let decoder = JSONDecoder()
        let document: AutomationDocument
        switch try decoder.decode(AutomationFileHeader.self, from: data).version {
        case AutomationDocument.currentVersion:
            document = try decoder.decode(AutomationDocument.self, from: data)
        case 2:
            var upgraded = try decoder.decode(AutomationDocument.self, from: data)
            upgraded.version = AutomationDocument.currentVersion
            document = upgraded
        case 1:
            document = try decoder.decode(AutomationDocumentV1.self, from: data).upgraded()
        default:
            throw AutomationFileError.unsupportedVersion
        }
        try document.validate()
        return document
    }

    func save(_ document: AutomationDocument) throws {
        try document.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}

private struct AutomationFileHeader: Decodable {
    let version: Int
}

/// Reads the original single-action format. The next successful save writes the current format.
private struct AutomationDocumentV1: Decodable {
    struct Entry: Decodable {
        struct Rule: Decodable {
            let id: UUID
            let name: String
            let isEnabled: Bool
            let schedule: AutomationSchedule?
            let powerSource: AutomationPowerSource?
            let action: AutomationAction
        }

        struct Run: Decodable {
            let startedAt: Date
            let trigger: AutomationRun.Trigger
            let outcome: AutomationRun.Outcome
        }

        let rule: Rule
        let lastRun: Run?

        func upgraded() -> AutomationEntry {
            let conditions = [
                rule.schedule.map(AutomationCondition.timeWindow),
                rule.powerSource.map(AutomationCondition.powerSource),
            ]
            .compactMap { $0 }
            let updatedRule = AutomationRule(
                id: rule.id, name: rule.name, isEnabled: rule.isEnabled, conditions: conditions, actions: [rule.action])
            let updatedRun = lastRun.map {
                AutomationRun(startedAt: $0.startedAt, trigger: $0.trigger, outcomes: [$0.outcome])
            }
            return AutomationEntry(rule: updatedRule, lastRun: updatedRun)
        }
    }

    let entries: [Entry]

    func upgraded() -> AutomationDocument {
        AutomationDocument(entries: entries.map { $0.upgraded() })
    }
}
