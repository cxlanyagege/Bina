import RealityKit
import XCTest

@testable import Bina

@MainActor
final class CharacterOutfitTests: XCTestCase {
    private let outer = ["05", "06", "07", "08"]
    private let extras = ["04", "16", "17"]

    func testNamedLayersRestoreOriginalTransparencyAndLeaveOtherMaterialsAlone() async throws {
        let character = try await loadCharacter()
        let model = try FootGeometry(character).model
        let binding = try CharacterOutfitBinding(model: model)
        let original = try XCTUnwrap(model.model)
        for _ in 0..<3 {
            try binding.apply(.simple)
            try check(model, against: original, hidden: outer + extras)
            try binding.apply(.light)
            try check(model, against: original, hidden: outer)
            try binding.apply(.original)
            try check(model, against: original, hidden: [])
        }
    }

    func testMissingDuplicateAndChangedSlotsDoNotPartiallyApplyAnOutfit() async throws {
        let character = try await loadCharacter()
        let model = try FootGeometry(character).model
        let binding = try CharacterOutfitBinding(model: model)
        var changed = try XCTUnwrap(model.model)
        let sleeve = try XCTUnwrap(changed.materials.firstIndex { $0.name == "CharacterMaterial_17" })
        let cloak = try XCTUnwrap(changed.materials.firstIndex { $0.name == "CharacterMaterial_07" })
        changed.materials[sleeve] = changed.materials[cloak]
        model.model = changed
        XCTAssertThrowsError(try CharacterOutfitBinding(model: model))
        XCTAssertThrowsError(try binding.apply(.simple))
        try check(model, against: changed, hidden: [])
        changed.materials[sleeve] = PhysicallyBasedMaterial()
        model.model = changed
        XCTAssertThrowsError(try CharacterOutfitBinding(model: model))
        XCTAssertThrowsError(try binding.apply(.light))
        try check(model, against: changed, hidden: [])
    }

    func testBundledOutfitsPreserveFaceFootwearAndPoseAcrossPlaybackModes() async throws {
        let character = try await loadCharacter()
        let motion = try await CharacterAsset.loadIdleMotion(for: character)
        let model = try FootGeometry(character).model
        XCTAssertEqual(motion.outfit, .original)
        XCTAssertTrue(motion.canChangeOutfit, motion.outfitMessage ?? "")
        let covered = try XCTUnwrap(model.model)
        let face = try XCTUnwrap(motion.face)
        face.eyeState = .uncoveredOpen
        for _ in 0..<60 { motion.advance(by: 1.0 / 60, isVisible: true) }
        let original = try XCTUnwrap(model.model)
        let pose = model.jointTransforms
        let time = motion.cycleTime
        motion.setOutfit(.light)
        try check(model, against: original, hidden: outer)
        XCTAssertEqual(motion.cycleTime, time)
        XCTAssertEqual(model.jointTransforms.map(\.matrix), pose.map(\.matrix))

        motion.setFootwearMode(.barefoot)
        let barefoot = try XCTUnwrap(model.model)
        XCTAssertFalse(barefoot.mesh === original.mesh)
        try check(model, against: original, hidden: outer)
        motion.setOutfit(.simple)
        motion.advance(by: 1.0 / 60, isVisible: true)
        motion.pause()
        motion.setOutfit(.original)
        XCTAssertFalse(motion.canChangeOutfit)
        XCTAssertEqual(motion.outfit, .simple)
        XCTAssertTrue(model.model?.mesh === barefoot.mesh)
        try check(model, against: original, hidden: outer + extras)

        motion.showReference()
        motion.setOutfit(.light)
        XCTAssertEqual(motion.outfit, .simple)
        XCTAssertTrue(model.model?.mesh === original.mesh)
        try check(model, against: covered, hidden: [])
        motion.showNatural()
        XCTAssertTrue(model.model?.mesh === barefoot.mesh)
        // The outfit returns immediately. Eye uncovering follows its own transition.
        try check(model, against: covered, hidden: outer + extras)
        for _ in 0..<60 { motion.advance(by: 1.0 / 60, isVisible: true) }
        try check(model, against: original, hidden: outer + extras)
        motion.setOutfit(.original)
        try check(model, against: original, hidden: [])
    }

    private func loadCharacter() async throws -> Entity {
        guard CharacterAsset.resourceURL("Columbina", extension: "usdz", in: .main) != nil else {
            throw XCTSkip("The local-only character asset is not bundled in this checkout.")
        }
        return try await CharacterAsset.load()
    }

    private func check(_ model: ModelEntity, against baseline: ModelComponent, hidden: [String]) throws {
        let current = try XCTUnwrap(model.model)
        XCTAssertEqual(current.materials.count, baseline.materials.count)
        let names = hidden.map { "CharacterMaterial_" + $0 }
        for (material, source) in zip(current.materials, baseline.materials) {
            let value = try XCTUnwrap(material as? PhysicallyBasedMaterial)
            let original = try XCTUnwrap(source as? PhysicallyBasedMaterial)
            if names.contains(original.name ?? "") {
                XCTAssertEqual(value.opacityThreshold, 0.5)
                if case .transparent(let opacity) = value.blending { XCTAssertEqual(opacity.scale, 0) }
            } else {
                XCTAssertEqual(value.name, original.name)
                XCTAssertEqual(value.blending, original.blending, original.name ?? "Unnamed material")
                XCTAssertEqual(value.opacityThreshold, original.opacityThreshold)
            }
        }
    }
}
