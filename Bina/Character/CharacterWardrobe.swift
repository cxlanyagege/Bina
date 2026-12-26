import CryptoKit
import Foundation
import RealityKit
import simd

/// Original garment layers remain a separate selection on the source rig.
nonisolated enum CharacterWardrobe: String, CaseIterable {
    case original, pajamas, unclothed

    var title: String {
        switch self {
        case .original: "原始服装"
        case .pajamas: "其他服装"
        case .unclothed: "全裸"
        }
    }
}

nonisolated struct CharacterWardrobeProfile: Decodable {
    let schemaVersion: Int
    let referenceSHA256: String
    let pajamasSHA256: String
    let refinedSHA256: String

    func validate(_ choice: CharacterWardrobe, reference: String, digest: String) throws {
        guard choice != .original, schemaVersion == 1, referenceSHA256 == reference,
              pajamasSHA256 != refinedSHA256, digest == (choice == .pajamas ? pajamasSHA256 : refinedSHA256)
        else { throw CharacterIdleError.mismatchedAsset }
    }

    static func verify(_ choice: CharacterWardrobe, reference: String, profileURL: URL, modelURL: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let profile = try JSONDecoder().decode(Self.self, from: Data(contentsOf: profileURL))
            let data = try Data(contentsOf: modelURL, options: .mappedIfSafe)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            try profile.validate(choice, reference: reference, digest: digest)
        }.value
    }
}

/// A second native import follows the source pose without replacing its mesh or
/// restarting attention, facial playback, or the spring simulation.
@MainActor
final class CharacterWardrobeBinding {
    let root: Entity
    let contact: CharacterGroundContact
    private let model: ModelEntity
    private let feet: [(Int, Transform)]
    private let shoulders: [Shoulder]
    private let channels: [String: Int]
    private var weights: BlendShapeWeightsComponent

    private struct Shoulder {
        let joint: Int
        let reference: simd_quatf
        let sign: Float
        let release: Int
        let lift: Int
        let lowered: Float

        // Both exports bake the lowered pose. The release shape removes that
        // offset before the independent lift shape moves above the bind pose.
        func corrections(for rotation: simd_quatf) -> (Float, Float) {
            let delta = reference.inverse * rotation
            let angle = 2 * atan2(delta.imag.x, delta.real) * sign
            let swing = angle.remainder(dividingBy: 2 * .pi)
            return (min(1, max(0, 1 + swing * 2.20368383 / lowered)),
                    min(1, max(0, swing * 1.97571653 / 1.15)))
        }
    }

    static func load(_ choice: CharacterWardrobe, reference: String, in bundle: Bundle) async throws -> Entity {
        let name = choice == .pajamas ? "ColumbinaPajamas" : "ColumbinaRefined"
        guard choice != .original,
              let modelURL = CharacterAsset.resourceURL(name, extension: "usdz", in: bundle),
              let profileURL = CharacterAsset.resourceURL("ColumbinaWardrobe", extension: "json", in: bundle)
        else { throw CharacterAssetError.missingResource }
        try await CharacterWardrobeProfile.verify(choice, reference: reference, profileURL: profileURL, modelURL: modelURL)
        try Task.checkCancellation()
        let root = try await Entity(contentsOf: modelURL)
        try Task.checkCancellation()
        root.name = name
        CharacterAsset.configureMaterials(in: root)
        return root
    }

    init(_ choice: CharacterWardrobe, root: Entity, source: ModelEntity, reference: [Transform],
         faceChannels: [String: String], scale: Float) throws {
        let models = CharacterAsset.skinnedModels(in: root)
        let skin = choice == .pajamas ? "Base_Clean_Body" : "Refined_Body"
        guard models.count == 1, let model = models.first, let component = model.model,
              model.jointNames == source.jointNames, model.jointNames.count == reference.count,
              model.jointTransforms.count == reference.count,
              component.materials.contains(where: { $0.name == skin }),
              component.materials.contains(where: { $0.name == "Sleep_Periwinkle" }) == (choice == .pajamas)
        else { throw CharacterIdleError.mismatchedAsset }

        let weights = model.components[BlendShapeWeightsComponent.self]
            ?? BlendShapeWeightsComponent(weightsMapping: BlendShapeWeightsMapping(meshResource: component.mesh))
        guard weights.weightSet.count == 1, let data = weights.weightSet.first,
              data.weights.count == data.weightNames.count, Set(data.weightNames).count == data.weightNames.count
        else { throw CharacterFaceError.invalidBinding("Unexpected wardrobe shape mapping.") }
        func shape(_ name: String) throws -> Int {
            guard let index = data.weightNames.firstIndex(of: name) else {
                throw CharacterFaceError.invalidBinding("Missing wardrobe shape \(name).")
            }
            return index
        }
        let names = model.jointNames.map { $0.split(separator: "/").last }
        func joint(_ name: String) throws -> Int {
            guard let index = names.firstIndex(of: Substring(name)) else { throw CharacterIdleError.missingJoint(name) }
            return index
        }

        let rest = model.jointTransforms
        feet = try ["Joint_0017", "Joint_0018", "Joint_0033", "Joint_0034"].map {
            let index = try joint($0)
            return (index, rest[index])
        }
        shoulders = try ["L", "R"].map { side in
            let index = try joint(side == "L" ? "Joint_0177" : "Joint_0320")
            return try Shoulder(joint: index, reference: reference[index].rotation, sign: side == "L" ? 1 : -1,
                                release: shape("Body_Release_Lower_" + side), lift: shape("Body_Lift_" + side),
                                lowered: side == "L" ? 0.99978757 : 0.99978739)
        }
        channels = try faceChannels.mapValues(shape)
        self.root = root
        self.model = model
        self.weights = weights
        // The normalized parent's scale is shared. Measure before attaching to
        // avoid including the user's height, heading or world transform twice.
        let measured = try CharacterGroundContact.measure(in: root, footwear: .barefoot, skinMaterial: skin)
        contact = CharacterGroundContact(center: measured.center * scale, radius: measured.radius * scale)
    }

    func present(_ pose: [Transform], face: CharacterFacePlayback.Sample?) {
        var transforms = pose
        for (index, transform) in feet { transforms[index] = transform }
        model.jointTransforms = transforms
        var data = weights.weightSet[0]
        for shoulder in shoulders {
            let (release, lift) = shoulder.corrections(for: pose[shoulder.joint].rotation)
            data.weights[shoulder.release] = release
            data.weights[shoulder.lift] = lift
        }
        weights.weightSet[0] = data
        presentFace(face)
    }

    func presentFace(_ face: CharacterFacePlayback.Sample?) {
        var data = weights.weightSet[0]
        for (name, index) in channels { data.weights[index] = face?.channels[name] ?? 0 }
        weights.weightSet[0] = data
        model.components.set(weights)
    }
}
