import AppKit
import SwiftUI
import Testing

@testable import BinaMac

@MainActor
@Suite("Automation rule presentation")
struct AutomationRuleFlowTests {
    private let schedule = AutomationSchedule(weekdays: Set(AutomationWeekday.allCases), hours: nil)
    private let application = AutomationApplication(bundleIdentifier: "test.bina.editor", name: "Editor")
    private let shortcut = AutomationShortcut(id: UUID(), name: "Focus")

    @Test func configuredConditionsAndActionsUseDistinctAvailableSymbols() {
        let conditions: [AutomationCondition] = [
            .timeWindow(schedule), .applicationRunning(application), .powerSource(.external), .powerSource(.battery),
        ]
        let actions: [AutomationAction] =
            KeepAwakeSetting.allCases.map { .setKeepAwake($0, enabled: true) }
            + [.runShortcut(shortcut)]
        let names = conditions.map(\.systemImage) + actions.map(\.systemImage) + [AutomationSymbol.restoreSettings]

        #expect(Set(names).count == names.count)
        for name in names {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil)
        }
    }

    @Test func longNamesAndRepeatedStepsFitInANarrowDetailColumn() throws {
        let longShortcut = AutomationShortcut(id: UUID(), name: String(repeating: "Long shortcut name ", count: 8))
        let rule = AutomationRule(
            name: "Focus",
            conditions: [.timeWindow(schedule), .powerSource(.external), .applicationRunning(application)],
            actions: [
                .runShortcut(longShortcut), .setKeepAwake(.displayAwake, enabled: true), .runShortcut(longShortcut),
            ])

        let narrow = try render(rule, width: 270)
        let wide = try render(rule, width: 900)

        #expect(narrow.width <= 270)
        #expect(narrow.height > wide.height)
    }

    @Test func configuredExitsAddASeparateBranch() throws {
        var rule = AutomationRule(
            name: "Focus", conditions: [.timeWindow(schedule)], actions: [.setKeepAwake(.displayAwake, enabled: true)])
        let entry = try render(rule, width: 600)

        rule.exit = .restoreSettings
        let restore = try render(rule, width: 600)
        #expect(restore.height > entry.height)

        rule.exit = .custom([.runShortcut(shortcut), .setKeepAwake(.displayAwake, enabled: false)])
        let custom = try render(rule, width: 600)
        #expect(custom.height > entry.height)
    }

    private func render(_ rule: AutomationRule, width: CGFloat) throws -> CGImage {
        let renderer = ImageRenderer(content: AutomationRuleFlow(rule: rule))
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return try #require(renderer.cgImage)
    }
}
