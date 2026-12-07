import SwiftUI

struct AutomationRuleFlow: View {
    let rule: AutomationRule

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            entryFlow
            switch rule.exit {
            case .restoreSettings:
                let summary = "还原 Bina 开关"
                exitFlow(summary: summary) {
                    actionStep(summary, systemImage: AutomationSymbol.restoreSettings, arrow: "arrow.right")
                }
            case .custom(let actions):
                exitFlow(summary: orderedSummary(actions)) {
                    actionSteps(actions, firstArrow: "arrow.right")
                }
            case nil:
                EmptyView()
            }
        }
        .font(.callout)
    }

    private var entryFlow: some View {
        let conditions = rule.conditions.map(\.summary).joined(separator: "，且")
        return RuleFlowLayout {
            ForEach(rule.conditions.indices, id: \.self) { index in
                let condition = rule.conditions[index]
                HStack(spacing: 6) {
                    if index > 0 {
                        Text("且").font(.caption).foregroundStyle(.secondary)
                    }
                    node(condition.summary, systemImage: condition.systemImage, iconColor: .secondary)
                }
            }
            actionSteps(rule.actions, firstArrow: "arrow.right.circle.fill")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("当\(conditions)时，\(orderedSummary(rule.actions))"))
    }

    private func exitFlow<Steps: View>(summary: String, @ViewBuilder steps: () -> Steps) -> some View {
        RuleFlowLayout {
            Label("条件不再满足", systemImage: "arrow.turn.down.right")
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            steps()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("条件不再满足时，\(summary)"))
    }

    private func actionSteps(_ actions: [AutomationAction], firstArrow: String) -> some View {
        ForEach(actions.indices, id: \.self) { index in
            let action = actions[index]
            actionStep(action.summary, systemImage: action.systemImage, arrow: index == 0 ? firstArrow : "arrow.right")
        }
    }

    private func actionStep(_ summary: String, systemImage: String, arrow: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: arrow).foregroundStyle(.secondary)
            node(summary, systemImage: systemImage, iconColor: .accentColor)
        }
    }

    private func node(_ title: String, systemImage: String, iconColor: Color) -> some View {
        Label {
            Text(title).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(iconColor)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 5))
    }

    private func orderedSummary(_ actions: [AutomationAction]) -> String {
        actions.map(\.summary).joined(separator: "，然后")
    }
}

/// Wraps a condition or action together with its preceding connector.
private struct RuleFlowLayout: Layout {
    private let spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(in: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrangement(in: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrangement(in availableWidth: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        var width: CGFloat = 0
        var frames: [CGRect] = []

        for subview in subviews {
            let idealSize = subview.sizeThatFits(.unspecified)
            let size =
                idealSize.width <= availableWidth
                ? idealSize : subview.sizeThatFits(ProposedViewSize(width: availableWidth, height: nil))
            if origin.x > 0, origin.x + size.width > availableWidth {
                origin.x = 0
                origin.y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            width = max(width, origin.x + size.width)
            rowHeight = max(rowHeight, size.height)
            origin.x += size.width + spacing
        }

        return (CGSize(width: width, height: origin.y + rowHeight), frames)
    }
}
