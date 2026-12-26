import RealityKit
import XCTest

@testable import Bina

@MainActor
final class CharacterWardrobeTests: XCTestCase {
    func testProfileRejectsCrossedAssetsAndWrongReference() throws {
        let profile = CharacterWardrobeProfile(schemaVersion: 1, referenceSHA256: "source",
                                               pajamasSHA256: "sleep", refinedSHA256: "body")
        try profile.validate(.pajamas, reference: "source", digest: "sleep")
        try profile.validate(.unclothed, reference: "source", digest: "body")
        XCTAssertThrowsError(try profile.validate(.pajamas, reference: "source", digest: "body"))
        XCTAssertThrowsError(try profile.validate(.unclothed, reference: "other", digest: "body"))
        XCTAssertThrowsError(try profile.validate(.original, reference: "source", digest: "body"))
    }

    func testWardrobePreservesPlacementPlaybackFaceAndFootwear() async throws {
        try requireAssets()
        let placement = SavedPlacement(anchorID: UUID(), alignment: .soleContact)
        let store = GroundTestStore(placement)
        let prototype = SpatialPrototype(store: store)
        await prototype.loadCharacter()
        let motion = try XCTUnwrap(prototype.characterIdle)
        let original = try XCTUnwrap(CharacterAsset.skinnedModels(in: prototype.contentEntity).first)
        XCTAssertEqual(motion.appearanceDescription, "原装 · 水球高跟")
        let face = try XCTUnwrap(motion.face)
        let parent = prototype.speechEmitter.parent
        prototype.characterHeight = 1.85
        prototype.headingDegrees = 57
        motion.setOutfit(.simple)
        prototype.setFootwearMode(.barefoot)
        XCTAssertEqual(motion.appearanceDescription, "简装 · 裸足")
        face.eyeState = .uncoveredOpen
        face.mouthPose = .open
        face.automaticBlink = false
        for _ in 0..<30 { motion.advance(by: 0.02, isVisible: true) }
        let originalMesh = try XCTUnwrap(original.model?.mesh)
        for choice in [CharacterWardrobe.pajamas, .unclothed, .pajamas] {
            let time = motion.cycleTime
            let sample = face.sample
            await prototype.setWardrobe(choice)
            XCTAssertEqual(motion.wardrobe, choice, motion.wardrobeMessage ?? "")
            let description = choice == .pajamas ? "月夜睡衣 · 裸足" : "全裸 · 裸足"
            XCTAssertEqual(motion.appearanceDescription, description)
            XCTAssertNil(motion.pendingWardrobe)
            XCTAssertFalse(motion.canChangeFootwear)
            XCTAssertFalse(motion.canChangeOutfit)
            XCTAssertFalse(original.isEnabled)
            XCTAssertEqual(motion.cycleTime, time)
            XCTAssertEqual(face.sample, sample)
            XCTAssertTrue(prototype.speechEmitter.parent === parent)
            let models = CharacterAsset.skinnedModels(in: prototype.contentEntity)
            XCTAssertEqual(models.count, 2)
            let active = try XCTUnwrap(models.first { $0 !== original })
            XCTAssertTrue(active.isEnabled)
            let geometry = try FootGeometry(active)
            XCTAssertEqual(try XCTUnwrap(geometry.worldPoints().map(\.y).min()), 0, accuracy: 0.0001)
            XCTAssertEqual(try weight("Face_0000", on: active), 0.35, accuracy: 0.0001)
            XCTAssertEqual(try weight("Face_0021", on: active), 0, accuracy: 0.0001)
            for side in ["L", "R"] {
                XCTAssertEqual(try weight("Body_Release_Lower_" + side, on: active), 0, accuracy: 0.001)
            }
            motion.advance(by: 0.04, isVisible: true, attentionTarget: [0.5, 1.4, -1.5])
            XCTAssertEqual(active.jointTransforms[38].matrix, original.jointTransforms[38].matrix)
            XCTAssertEqual(try XCTUnwrap(geometry.worldPoints().map(\.y).min()), 0, accuracy: 0.0001)
            prototype.toggleIdlePlayback()
            await prototype.setWardrobe(.original)
            XCTAssertEqual(motion.wardrobe, choice)
            prototype.toggleReferencePose()
            XCTAssertEqual(motion.appearanceDescription, "参考姿势 · 原装 · 水球高跟")
            XCTAssertTrue(original.isEnabled)
            XCTAssertEqual(motion.footwearGroundContact, motion.footwear?.contact(for: .waterHeels))
            await prototype.setWardrobe(.original)
            XCTAssertEqual(motion.wardrobe, choice)
            prototype.toggleReferencePose()
            XCTAssertEqual(motion.appearanceDescription, description)
            XCTAssertFalse(original.isEnabled)
            XCTAssertEqual(try weight("Body_Release_Lower_L", on: active), 1, accuracy: 0.001)
            for _ in 0..<50 { motion.advance(by: 0.02, isVisible: true) }
            XCTAssertEqual(try weight("Body_Release_Lower_L", on: active), 0, accuracy: 0.001)
        }
        await prototype.setWardrobe(.original)
        XCTAssertTrue(original.isEnabled)
        XCTAssertEqual(CharacterAsset.skinnedModels(in: prototype.contentEntity).count, 1)
        XCTAssertTrue(original.model?.mesh === originalMesh)
        XCTAssertEqual(motion.wardrobe, .original)
        XCTAssertEqual(motion.outfit, .simple)
        XCTAssertEqual(motion.appearanceDescription, "简装 · 裸足")
        XCTAssertEqual(motion.footwearMode, .barefoot)
        XCTAssertEqual(prototype.characterHeight, 1.85)
        XCTAssertEqual(prototype.headingDegrees, 57)
        XCTAssertEqual(prototype.savedPlacement, placement)
        XCTAssertEqual(store.saveCount, 0)
    }

    func testMissingResourceAndInterruptedLoadKeepSelectionAndAllowRetry() async throws {
        try requireAssets()
        let root = try await CharacterAsset.load()
        let motion = try await CharacterAsset.loadIdleMotion(for: root)
        await motion.setWardrobe(.pajamas)
        let contact = motion.footwearGroundContact
        let face = try XCTUnwrap(motion.face)
        face.setConversationCue(.speaking, mouth: 0.25)
        motion.presentFace()
        let pajamas = try XCTUnwrap(root.findEntity(named: "ColumbinaPajamas"))
        let active = try XCTUnwrap(CharacterAsset.skinnedModels(in: pajamas).first)
        XCTAssertEqual(try weight("Face_0000", on: active), 0.25, accuracy: 0.0001)
        await motion.setWardrobe(.unclothed, in: Bundle(for: Self.self))
        XCTAssertNotNil(motion.wardrobeMessage)
        XCTAssertEqual(motion.wardrobe, .pajamas)
        XCTAssertEqual(motion.footwearGroundContact, contact)
        let task = Task { await motion.setWardrobe(.unclothed) }
        for _ in 0..<100 where motion.pendingWardrobe == nil { await Task.yield() }
        XCTAssertEqual(motion.pendingWardrobe, .unclothed)
        motion.pause()
        motion.resume()
        let changed = await task.value
        XCTAssertFalse(changed)
        XCTAssertNil(motion.pendingWardrobe)
        XCTAssertEqual(motion.wardrobe, .pajamas)
        await motion.setWardrobe(.unclothed)
        XCTAssertNil(motion.wardrobeMessage)
        XCTAssertEqual(motion.wardrobe, .unclothed)
        let stale = Task { await motion.setWardrobe(.pajamas) }
        for _ in 0..<100 where motion.pendingWardrobe == nil { await Task.yield() }
        XCTAssertEqual(motion.pendingWardrobe, .pajamas)
        await motion.setWardrobe(.original)
        let staleCommit = await stale.value
        XCTAssertFalse(staleCommit)
        XCTAssertEqual(motion.wardrobe, .original)
        XCTAssertNil(motion.wardrobeMessage)
        XCTAssertEqual(CharacterAsset.skinnedModels(in: root).count, 1)
    }

    private func weight(_ name: String, on model: ModelEntity) throws -> Float {
        let data = try XCTUnwrap(model.components[BlendShapeWeightsComponent.self]?.weightSet.first)
        return data.weights[try XCTUnwrap(data.weightNames.firstIndex(of: name))]
    }

    private func requireAssets() throws {
        guard CharacterAsset.resourceURL("ColumbinaWardrobe", extension: "json", in: .main) != nil else {
            throw XCTSkip("The local wardrobe is not prepared in this checkout.")
        }
    }
}
