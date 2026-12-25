import RealityKit

nonisolated enum CharacterOutfit: String, CaseIterable {
    case original, light, simple
}

/// Only these seven materials belong to the outfit switch. The eye cover and
/// footwear can change independently on the same ModelComponent.
@MainActor
final class CharacterOutfitBinding {
    enum BindingError: Error {
        case missingModel
        case invalidMaterial(String)
    }

    private static let outerLayers = [
        "CharacterMaterial_05", "CharacterMaterial_06",  // Shoulder cape and trim
        "CharacterMaterial_07", "CharacterMaterial_08",  // Back cloak and trim
    ]
    private static let ribbonsAndSleeves = [
        "CharacterMaterial_04", "CharacterMaterial_16", "CharacterMaterial_17",
    ]

    private struct Layer {
        let index: Int
        let original: PhysicallyBasedMaterial
        let hidden: PhysicallyBasedMaterial
        let hiddenInLight: Bool

        func isHidden(in outfit: CharacterOutfit) -> Bool {
            outfit == .simple || (outfit == .light && hiddenInLight)
        }

        func matches(_ material: PhysicallyBasedMaterial, in outfit: CharacterOutfit) -> Bool {
            // RealityKit can return an unnamed, opaque alpha-tested material after
            // masking. Accept it only where the last successful switch hid a layer.
            material.name == original.name
                || (isHidden(in: outfit) && material.name == nil
                    && material.opacityThreshold == hidden.opacityThreshold)
        }
    }

    private let model: ModelEntity
    private let layers: [Layer]
    private var displayed = CharacterOutfit.original

    init(model: ModelEntity) throws {
        guard let component = model.model else { throw BindingError.missingModel }
        self.model = model
        // Import order differs from the numeric suffixes in the exported names.
        layers = try (Self.outerLayers + Self.ribbonsAndSleeves).map { name in
            let indices = component.materials.indices.filter { component.materials[$0].name == name }
            guard indices.count == 1, let index = indices.first,
                let material = component.materials[index] as? PhysicallyBasedMaterial
            else {
                throw BindingError.invalidMaterial(name)
            }
            var hidden = material
            hidden.blending = .transparent(opacity: .init(scale: 0))
            hidden.opacityThreshold = 0.5
            return Layer(
                index: index, original: material, hidden: hidden, hiddenInLight: Self.outerLayers.contains(name))
        }
    }

    func apply(_ outfit: CharacterOutfit) throws {
        guard var component = model.model else { throw BindingError.missingModel }
        for layer in layers {
            guard component.materials.indices.contains(layer.index),
                let current = component.materials[layer.index] as? PhysicallyBasedMaterial,
                layer.matches(current, in: displayed)
            else {
                throw BindingError.invalidMaterial(layer.original.name ?? "Unnamed layer")
            }
            component.materials[layer.index] = layer.isHidden(in: outfit) ? layer.hidden : layer.original
        }
        model.model = component
        displayed = outfit
    }
}
