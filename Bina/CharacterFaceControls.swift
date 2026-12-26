import SwiftUI

struct CharacterFaceControls: View {
    @Bindable var face: CharacterFaceMotion
    let isPlaying: Bool
    let hasEyeCover: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("眼部状态", selection: $face.eyeState) {
                Text(hasEyeCover ? "眼罩 · 闭眼" : "闭眼").tag(CharacterFacePlayback.EyeState.coveredClosed)
                Text(hasEyeCover ? "无眼罩 · 睁眼" : "睁眼").tag(CharacterFacePlayback.EyeState.uncoveredOpen)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("character.eyeState")
            Toggle("自然眨眼", isOn: $face.automaticBlink)
                .disabled(face.eyeState == .coveredClosed)
            Text("手动表情").font(.headline)
            Picker("手动表情", selection: $face.expression) {
                Text("中性").tag(CharacterFacePlayback.Expression.neutral)
                Text("轻微微笑").tag(CharacterFacePlayback.Expression.gentleSmile)
                Text("好奇").tag(CharacterFacePlayback.Expression.curious)
            }
            .pickerStyle(.segmented)
            .disabled(face.followsDialogue)
            if face.followsDialogue {
                Text("在「动作」中关闭「表情跟随对话」后，可手动选择表情。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("还原面部设置") { face.resetAppearance() }
        }
        .disabled(!isPlaying)
    }
}
