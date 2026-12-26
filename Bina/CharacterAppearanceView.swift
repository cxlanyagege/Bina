import SwiftUI

struct CharacterAppearanceView: View {
    nonisolated static let windowID = "characterAppearance"

    private enum Section: String, CaseIterable {
        case wardrobe = "服装"
        case body = "身体"
        case face = "面部"
    }

    @Bindable var prototype: SpatialPrototype
    @State private var section = Section.wardrobe

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CharacterPanelHeader(title: "外观", windowID: Self.windowID, doneID: "appearance.done")
            Picker("外观分类", selection: $section) {
                ForEach(Section.allCases, id: \.self) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("appearance.section")

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch section {
                    case .wardrobe:
                        if let motion = prototype.characterIdle {
                            CharacterWardrobeControls(prototype: prototype, motion: motion)
                        } else {
                            CharacterModelStatus(prototype: prototype)
                        }
                    case .body:
                        bodyControls
                    case .face:
                        if let motion = prototype.characterIdle {
                            if let face = motion.face {
                                CharacterFaceControls(face: face, isPlaying: motion.mode == .playing,
                                                      hasEyeCover: motion.wardrobe == .original || motion.mode == .reference)
                            } else {
                                Text(motion.faceMessage ?? "面部控制尚未就绪。")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            CharacterModelStatus(prototype: prototype)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(prototype.isBusy)
            }
        }
        .padding(28)
        .frame(width: 500, height: 610)
    }

    @ViewBuilder private var bodyControls: some View {
        SpatialValueSlider(title: "身高", value: $prototype.characterHeight, range: 0.4...1.9, unit: "米")
        SpatialValueSlider(title: "朝向调整", value: $prototype.headingDegrees, range: -180...180, unit: "°", step: 5)
        HStack {
            Button("正面") { prototype.headingDegrees = 0 }
            Button("侧面") { prototype.headingDegrees = 90 }
            Button("背面") { prototype.headingDegrees = 180 }
        }
        Text("身高和朝向会实时更新。切换角度时，角色的落点保持不变。")
            .font(.caption).foregroundStyle(.secondary)
    }
}
