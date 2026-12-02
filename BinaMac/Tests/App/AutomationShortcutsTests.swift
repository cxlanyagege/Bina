import Foundation
import Testing

@testable import BinaMac

@Suite("Automation Shortcuts")
struct AutomationShortcutsTests {
    @Test func parsesDuplicateNamesAndParenthesesUsingTheTrailingIdentifier() throws {
        let first = UUID()
        let second = UUID()
        let shortcuts = try AutomationShortcuts.parseList(
            """
            Daily (Office) (\(first.uuidString))
            Daily (Office) (\(second.uuidString))
            """)

        #expect(shortcuts.count == 2)
        #expect(Set(shortcuts.map(\.id)) == [first, second])
        #expect(shortcuts.allSatisfy { $0.name == "Daily (Office)" })
        #expect(try AutomationShortcuts.parseList("").isEmpty)
        #expect(throws: AutomationShortcutError.unreadableList) { try AutomationShortcuts.parseList("Invalid listing") }
    }

    @Test func invokesTheCLIByIdentifierAndDetectsFailureAndTimeout() async throws {
        let successfulID = UUID()
        let failedID = UUID()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        let executable = folder.appending(path: "shortcuts-fixture")
        let script = """
            #!/bin/sh
            if [ "$1" = "list" ] && [ "$2" = "--show-identifiers" ]; then
                printf '%s\\n' 'Test shortcut (\(successfulID.uuidString))'
                exit 0
            fi
            if [ "$1" != "run" ]; then exit 9; fi
            if [ "$2" = "\(successfulID.uuidString)" ]; then exit 0; fi
            if [ "$2" = "\(failedID.uuidString)" ]; then exit 7; fi
            exec /bin/sleep 30
            """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let shortcuts = AutomationShortcuts(executable: executable)
        #expect(try await shortcuts.list() == [AutomationShortcut(id: successfulID, name: "Test shortcut")])
        try await shortcuts.run(id: successfulID)
        await #expect(throws: AutomationShortcutError.unsuccessful(7)) { try await shortcuts.run(id: failedID) }

        let limited = AutomationShortcuts(executable: executable, runTimeout: .milliseconds(50))
        await #expect(throws: AutomationShortcutError.timedOut) { try await limited.run(id: UUID()) }
    }
}
