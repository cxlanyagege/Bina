import SwiftUI

private extension CharacterOutfit {
    var title: String {
        switch self {
        case .original: "原装"
        case .light: "轻装"
        case .simple: "简装"
        }
    }
}

private extension CharacterFootwearMode {
    var title: String { self == .waterHeels ? "水球高跟" : "裸足" }
}

extension CharacterIdleMotion {
    /// Describe the visible model, including the temporary reference override.
    var appearanceDescription: String {
        if mode == .reference { return "参考姿势 · 原装 · 水球高跟" }
        switch wardrobe {
        case .original: return "\(outfit.title) · \(footwearMode.title)"
        case .pajamas: return "月夜睡衣 · 裸足"
        case .unclothed: return "全裸 · 裸足"
        }
    }
}

struct CharacterWardrobeControls: View {
    let prototype: SpatialPrototype
    let motion: CharacterIdleMotion

    var body: some View {
        Text("服装类别").font(.headline)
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
        } else if motion.mode != .reference && motion.wardrobe == .original {
            originalControls
        } else {
            LabeledContent("当前外观", value: motion.appearanceDescription)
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
                 ? "切换足部形态时，角色会保持原来的落点。"
                 : "当前形态固定为裸足、无眼罩。切回原始服装后恢复之前的款式和足部形态。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var originalControls: some View {
        Text("款式").font(.headline)
        Picker("服装", selection: Binding(
            get: { motion.outfit },
            set: { motion.setOutfit($0) }
        )) {
            ForEach(CharacterOutfit.allCases, id: \.self) { outfit in
                Text(outfit.title).tag(outfit)
            }
        }
        .pickerStyle(.segmented)
        .disabled(!motion.canChangeOutfit)
        .accessibilityIdentifier("character.outfit")
        if let message = motion.outfitMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
        Text("足部形态").font(.headline)
        Picker("足部形态", selection: Binding(
            get: { motion.footwearMode },
            set: { prototype.setFootwearMode($0) }
        )) {
            ForEach(CharacterFootwearMode.allCases, id: \.self) { footwear in
                Text(footwear.title).tag(footwear)
            }
        }
        .pickerStyle(.segmented)
        .disabled(!prototype.canChangeFootwear)
        .accessibilityIdentifier("character.footwear")
        if let message = motion.footwearMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
    }
}
