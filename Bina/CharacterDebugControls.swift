import SwiftUI

struct CharacterDebugControls: View {
    let prototype: SpatialPrototype
    @Bindable var motion: CharacterIdleMotion
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 14) {
                Button(motion.mode == .reference ? "恢复自然待机" : "还原参考姿势") {
                    prototype.toggleReferencePose()
                }
                .disabled(prototype.isBusy)
                .accessibilityIdentifier("debug.reference")
                if motion.isHairPhysicsAvailable {
                    Divider()
                    physicsControls
                } else if let message = motion.hairPhysicsMessage {
                    Text(message).font(.callout).foregroundStyle(.orange)
                }
                if let face = motion.face {
                    Divider()
                    faceControls(face)
                } else if let message = motion.faceMessage {
                    Text(message).font(.callout).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } label: {
            HStack {
                Text("开发调试")
                if !isExpanded && motion.hasActiveDebugControls {
                    Text("调试中").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .accessibilityIdentifier("character.developerDebug")
    }

    @ViewBuilder private var physicsControls: some View {
        Toggle("显示发束骨骼与碰撞范围", isOn: $motion.showsPhysicsDebug)
            .disabled(motion.mode == .reference)
            .accessibilityIdentifier("debug.hairOverlay")
        if motion.showsPhysicsDebug {
            Text("绿色为发束骨骼，橙色为碰撞范围。参考姿势下暂时隐藏。")
                .font(.caption).foregroundStyle(.secondary)
        }
        Button("记录物理计算耗时") { motion.recordPhysicsTiming() }
            .accessibilityIdentifier("debug.physicsTiming")
        if let timing = motion.physicsTimingDescription {
            Text(timing).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func faceControls(_ face: CharacterFaceMotion) -> some View {
        Text("口型预览").font(.headline)
        Picker("口型预览", selection: Bindable(face).mouthPose) {
            Text("放松").tag(CharacterFacePlayback.MouthPose.relaxed)
            Text("张口").tag(CharacterFacePlayback.MouthPose.open)
            Text("圆口").tag(CharacterFacePlayback.MouthPose.round)
        }
        .pickerStyle(.segmented)
        .disabled(motion.mode != .playing)
        .accessibilityIdentifier("debug.mouthPose")
        Button("眨眼预览") { face.previewBlink() }
            .disabled(motion.mode != .playing || face.eyeState != .uncoveredOpen)
            .accessibilityIdentifier("debug.blink")
        if motion.mode != .playing {
            Text("恢复自然待机后可预览口型和眨眼。")
                .font(.caption).foregroundStyle(.secondary)
        } else if face.eyeState != .uncoveredOpen {
            Text("在「外观」的「面部」中选择睁眼后可预览眨眼。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension CharacterIdleMotion {
    var hasActiveDebugControls: Bool {
        mode == .reference || (isHairPhysicsAvailable && showsPhysicsDebug)
            || (face?.mouthPose ?? .relaxed) != .relaxed
    }
}
