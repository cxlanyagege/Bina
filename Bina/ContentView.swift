import SwiftUI

struct ContentView: View {
    @Bindable var prototype: SpatialPrototype
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @State private var showsForgetConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                characterHeader
                Divider()
                spaceControls
                if let message = prototype.message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("spatialPrototype.message")
                }
                placementControls
                if let motion = prototype.characterIdle {
                    CharacterDebugControls(prototype: prototype, motion: motion)
                }
                if prototype.hasSavedPlacement || prototype.storageNeedsReset {
                    Button("忘记保存的位置", role: .destructive) {
                        showsForgetConfirmation = true
                    }
                    .disabled(prototype.isBusy || prototype.isTransitioning)
                }
            }
            .padding(28)
        }
        .frame(width: 540, height: 760)
        .task { await prototype.loadCharacter() }
        .confirmationDialog("忘记保存的位置？", isPresented: $showsForgetConfirmation, titleVisibility: .visible) {
            Button("忘记位置", role: .destructive) {
                Task { await prototype.forgetPlacement() }
            }
        } message: {
            Text("这只会清除空间原型的位置记录。之后需要重新放置替身。")
        }
    }

    private var characterHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("哥伦比娅").font(.largeTitle)
                    Text(prototype.characterIdle?.appearanceDescription ?? prototype.characterDescription)
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("character.appearanceSummary")
                }
                Spacer()
                if prototype.characterState == .loading {
                    ProgressView().controlSize(.small)
                }
                Button {
                    openWindow(id: CharacterAppearanceView.windowID)
                } label: {
                    Label("外观", systemImage: "tshirt")
                }
                .accessibilityIdentifier("character.openAppearance")
                Button {
                    openWindow(id: CharacterMotionView.windowID)
                } label: {
                    Label("动作", systemImage: "figure.walk")
                }
                .accessibilityIdentifier("character.openMotion")
            }
            if let message = prototype.characterMessage {
                Text(message).font(.callout).foregroundStyle(.orange)
            }
            if let message = prototype.characterIdleMessage {
                Text(message).font(.callout).foregroundStyle(.orange)
            }
            if prototype.characterState == .failed || prototype.characterState == .notLoaded {
                Button("重新载入模型") { Task { await prototype.loadCharacter() } }
            }
        }
    }

    private var spaceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(prototype.trackingDescription, systemImage: "viewfinder")
                    .font(.headline)
                Spacer()
                Button(prototype.spaceState == .closed ? "进入空间" : "退出空间") {
                    Task { await toggleSpace() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(prototype.isTransitioning)
            }
            Text(prototype.placementDescription)
                .font(.callout).foregroundStyle(.secondary)
            if prototype.canRestartTracking {
                Button("重试定位") { Task { await prototype.restartTracking() } }
            }
        }
    }

    private var placementControls: some View {
        GroupBox(prototype.usesTemporaryPlacement ? "手动高度" : "下一次放置") {
            VStack(alignment: .leading, spacing: 12) {
                if !prototype.usesTemporaryPlacement {
                    Picker("放置方式", selection: $prototype.placementMode) {
                        Text("站到地板").tag(SpatialPrototype.PlacementMode.floor)
                        Text("手动高度").tag(SpatialPrototype.PlacementMode.manualHeight)
                    }
                    .pickerStyle(.segmented)
                    .disabled(prototype.isBusy)
                }
                SpatialValueSlider(title: "水平距离", value: $prototype.placementDistance, range: 0.75...3, unit: "米")
                    .disabled(prototype.isBusy)
                if prototype.placementMode == .floor {
                    FloorPlacementControls(prototype: prototype)
                } else {
                    SpatialValueSlider(title: "脚底低于头显", value: $prototype.feetBelowHead, range: 0...2, unit: "米")
                        .disabled(prototype.isBusy)
                    Button(manualPlacementTitle) {
                        Task { await prototype.placeInFront() }
                    }
                    .disabled(!prototype.canPlace)
                    .accessibilityIdentifier("placement.manual")
                }
            }
        }
    }

    private var manualPlacementTitle: String {
        if prototype.usesTemporaryPlacement {
            return prototype.hasTemporaryPlacement ? "重新放置" : "临时放置"
        }
        return prototype.hasSavedPlacement ? "重新放置并保存" : "放置并保存"
    }

    private func toggleSpace() async {
        if prototype.spaceState == .closed {
            guard prototype.beginOpening() else { return }
            switch await openImmersiveSpace(id: SpatialPrototype.spaceID) {
            case .opened: break
            case .userCancelled: prototype.openingDidFail(message: nil)
            case .error: prototype.openingDidFail(message: "无法进入空间，请稍后重试。")
            @unknown default: prototype.openingDidFail(message: "空间未能打开，请重试。")
            }
        } else if prototype.beginClosing() {
            await dismissImmersiveSpace()
        }
    }
}
