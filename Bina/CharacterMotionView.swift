import SwiftUI

struct CharacterMotionView: View {
    nonisolated static let windowID = "characterMotion"
    let prototype: SpatialPrototype

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CharacterPanelHeader(title: "动作", windowID: Self.windowID, doneID: "motion.done")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let motion = prototype.characterIdle {
                        playbackControls(motion)
                        Divider()
                        behaviorControls(motion)
                    } else {
                        CharacterModelStatus(prototype: prototype)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(28)
        .frame(width: 460, height: 440)
    }

    @ViewBuilder private func playbackControls(_ motion: CharacterIdleMotion) -> some View {
        HStack {
            Text(prototype.idleDescription)
                .font(.headline)
                .accessibilityIdentifier("motion.status")
            Spacer()
            if motion.mode != .reference {
                Button(motion.mode == .paused ? "继续待机" : "暂停待机") {
                    prototype.toggleIdlePlayback()
                }
                .fixedSize()
                .accessibilityIdentifier("motion.playback")
            }
        }
        if motion.mode == .reference {
            Text("请在「角色与空间」的「开发调试」中恢复自然待机。")
                .font(.callout).foregroundStyle(.secondary)
        } else if motion.mode == .paused {
            Text("继续待机后，注视和头发物理设置生效。")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func behaviorControls(_ motion: CharacterIdleMotion) -> some View {
        Toggle("看向我", isOn: Bindable(motion).isAttentionEnabled)
            .accessibilityIdentifier("character.attention")
        Toggle("头发物理", isOn: Bindable(motion).isHairPhysicsEnabled)
            .disabled(!motion.isHairPhysicsAvailable)
            .accessibilityIdentifier("character.hairPhysics")
        if let message = motion.hairPhysicsMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
        if let face = motion.face {
            Toggle("表情跟随对话", isOn: Bindable(face).followsDialogue)
                .disabled(motion.mode != .playing)
                .accessibilityIdentifier("character.dialogueExpression")
            Text("关闭后，可在「外观」的「面部」中手动选择表情。")
                .font(.caption).foregroundStyle(.secondary)
        } else if let message = motion.faceMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
    }
}
