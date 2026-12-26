import SwiftUI

struct CharacterPanelHeader: View {
    let title: String
    let windowID: String
    let doneID: String
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.largeTitle)
                Text("哥伦比娅").foregroundStyle(.secondary)
            }
            Spacer()
            Button("完成") { dismissWindow(id: windowID) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier(doneID)
        }
    }
}

struct CharacterModelStatus: View {
    let prototype: SpatialPrototype

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prototype.characterIdleMessage ?? prototype.characterMessage ?? prototype.characterDescription)
                .foregroundStyle(.secondary)
            if prototype.characterState == .loading {
                ProgressView()
            } else if prototype.characterState == .failed || prototype.characterState == .notLoaded {
                Button("重新载入模型") { Task { await prototype.loadCharacter() } }
            }
        }
    }
}
