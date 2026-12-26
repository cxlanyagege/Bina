//
//  BinaApp.swift
//  Bina
//
//  Created by 沈赫 on 2026/10/19.
//

import SwiftUI

@main
struct BinaApp: App {
    @State private var prototype: SpatialPrototype
    @State private var conversation: ConversationModel
    @State private var speech: SpeechSession
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let prototype = SpatialPrototype()
        let conversation = ConversationModel()
        let audioSession = SpeechAudioSession()
        let player = SpeechAudioPlayer(session: audioSession, target: { [weak prototype] in
            guard let prototype, prototype.canPresentSpeech else { return nil }
            return prototype.speechEmitter
        })
        _prototype = State(initialValue: prototype)
        _conversation = State(initialValue: conversation)
        _speech = State(initialValue: SpeechSession(conversation: conversation, player: player, audioSession: audioSession,
            present: { [weak prototype] presentation in prototype?.presentConversation(presentation) }))
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            BinaRootView(prototype: prototype, conversation: conversation, speech: speech)
        }
        .defaultSize(width: 620, height: 940)
        .windowResizability(.contentSize)
        .onChange(of: scenePhase) {
            if scenePhase == .background { conversation.cancel() }
        }

        Window("外观", id: CharacterAppearanceView.windowID) {
            CharacterAppearanceView(prototype: prototype)
        }
        .characterPanel(on: .trailing)

        Window("动作", id: CharacterMotionView.windowID) {
            CharacterMotionView(prototype: prototype)
        }
        .characterPanel(on: .leading)

        ImmersiveSpace(id: SpatialPrototype.spaceID) {
            SpatialPrototypeView(prototype: prototype, speech: speech)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}

private extension Scene {
    /// Give each editor its own side so both can stay open during spatial preview.
    func characterPanel(on side: HorizontalEdge) -> some Scene {
        defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .windowResizability(.contentSize)
            .defaultWindowPlacement { _, context in
                guard let main = context.windows.first(where: { $0.id == "main" }) else {
                    return WindowPlacement(.utilityPanel)
                }
                return WindowPlacement(side == .leading ? .leading(main) : .trailing(main))
            }
    }
}
