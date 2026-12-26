import SwiftUI

struct CharacterWardrobeControls: View {
    let prototype: SpatialPrototype
    let motion: CharacterIdleMotion

    var body: some View {
        Picker("服装类别", selection: Binding(
            get: { motion.pendingWardrobe ?? motion.wardrobe },
            set: { choice in Task { await prototype.setWardrobe(choice) } }
        )) {
            ForEach(CharacterWardrobe.allCases, id: \.self) { choice in
                Text(choice.title).tag(choice)
            }
        }
        .pickerStyle(.segmented)
        .disabled(motion.mode != .playing)
        .accessibilityIdentifier("character.wardrobe")
        if let pending = motion.pendingWardrobe {
            HStack {
                ProgressView().controlSize(.small)
                Text(pending == .pajamas ? "正在加载睡衣…" : "正在加载全裸形态…")
            }
        } else if motion.mode == .reference {
            LabeledContent("当前外观", value: "原装 · 水球高跟")
        } else if motion.wardrobe == .original {
            originalControls
        } else {
            LabeledContent("当前外观", value: motion.wardrobe == .pajamas ? "月夜睡衣 · 裸足" : "全裸 · 裸足")
        }
        if let message = motion.wardrobeMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
        if motion.mode == .reference {
            Text("恢复自然待机后沿用之前的选择。")
                .font(.caption).foregroundStyle(.secondary)
        } else if motion.mode == .paused {
            Text("继续待机后可切换服装和足部形态。")
                .font(.caption).foregroundStyle(.secondary)
        } else if motion.pendingWardrobe == nil {
            Text(motion.wardrobe == .original
                 ? "地板放置时，切换形态会保持落点并重新贴合脚底。"
                 : "当前形态固定为裸足、无眼罩。切回原始服装后恢复之前的款式和足部形态。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var originalControls: some View {
        Picker("服装", selection: Binding(
            get: { motion.outfit },
            set: { motion.setOutfit($0) }
        )) {
            Text("原装").tag(CharacterOutfit.original)
            Text("轻装").tag(CharacterOutfit.light)
            Text("简装").tag(CharacterOutfit.simple)
        }
        .pickerStyle(.segmented)
        .disabled(!motion.canChangeOutfit)
        .accessibilityIdentifier("character.outfit")
        if let message = motion.outfitMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
        Picker("足部形态", selection: Binding(
            get: { motion.footwearMode },
            set: { prototype.setFootwearMode($0) }
        )) {
            Text("水球高跟").tag(CharacterFootwearMode.waterHeels)
            Text("裸足").tag(CharacterFootwearMode.barefoot)
        }
        .pickerStyle(.segmented)
        .disabled(!prototype.canChangeFootwear)
        .accessibilityIdentifier("character.footwear")
        if let message = motion.footwearMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
    }
}
