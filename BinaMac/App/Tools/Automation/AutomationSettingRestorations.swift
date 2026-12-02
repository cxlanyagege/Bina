import Foundation

/// Tracks temporary writes in their application order so overlapping rules can end independently.
struct AutomationSettingRestorations {
    private struct Override {
        let ruleID: UUID
        let value: Bool
    }

    private struct Stack {
        let originalValue: Bool
        var expectedState: KeepAwakeSettingState
        var overrides: [Override] = []
    }

    private var stacks: [KeepAwakeSetting: Stack] = [:]

    mutating func record(
        _ setting: KeepAwakeSetting, for ruleID: UUID, previous: KeepAwakeSettingState, current: KeepAwakeSettingState
    ) {
        // A newer manual or permanent write becomes the baseline for future temporary writes.
        var stack =
            stacks[setting].flatMap { $0.expectedState == previous ? $0 : nil }
            ?? Stack(originalValue: previous.isEnabled, expectedState: previous)
        stack.overrides.removeAll { $0.ruleID == ruleID }
        stack.overrides.append(Override(ruleID: ruleID, value: current.isEnabled))
        stack.expectedState = current
        stacks[setting] = stack
    }

    mutating func forget(_ setting: KeepAwakeSetting) {
        stacks[setting] = nil
    }

    func settings(for ruleID: UUID) -> [KeepAwakeSetting] {
        KeepAwakeSetting.allCases.filter { setting in
            stacks[setting]?.overrides.contains(where: { $0.ruleID == ruleID }) == true
        }
    }

    mutating func end(_ setting: KeepAwakeSetting, for ruleID: UUID, current: KeepAwakeSettingState) -> Bool? {
        guard var stack = stacks[setting] else { return nil }
        guard stack.expectedState == current else {
            forget(setting)
            return nil
        }

        let wasLatest = stack.overrides.last?.ruleID == ruleID
        stack.overrides.removeAll { $0.ruleID == ruleID }
        stacks[setting] = stack.overrides.isEmpty ? nil : stack
        let target = stack.overrides.last?.value ?? stack.originalValue
        return wasLatest && target != current.isEnabled ? target : nil
    }

    mutating func didRestore(_ setting: KeepAwakeSetting, to state: KeepAwakeSettingState) {
        stacks[setting]?.expectedState = state
    }
}
