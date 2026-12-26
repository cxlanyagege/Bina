# Columbina wardrobe

Proposed on 2026-12-26 for the visionOS companion. Bina currently supports Original, Light, and Simple on one character asset. Custom garments and the unclothed body remain design proposals. The body studies have been evaluated in Blender only.

## Outfit categories

Let the user choose an outfit. Each selection determines the body mesh, skin materials, visible garments, and compatible accessories.

| Category | Choices | Recommended asset |
| --- | --- | --- |
| Original outfits | Original, Light, Simple | Keep the current `Columbina.usdz` derived from the supplied model. |
| Other outfits | Pajamas, a school uniform (JK), a suit, and future garments | Use the Phase 02 base mesh with clean skin or the original ribbon pattern, depending on the garment. |
| Unclothed | No garments | Use the Phase 05 refined body with clean skin and the original face, hair, and head ornaments. |

Keep eye cover, head ornaments, and footwear independently selectable where the outfit supports them. The current app already separates eye cover and foot form from outfit selection. Independent head ornament selection is proposed.

## Why keep the current asset for original outfits?

[CharacterOutfitBinding](../Bina/Character/CharacterOutfit.swift) changes the visibility of seven named materials on the imported model. Original restores all seven. Light hides the shoulder cape, back cloak, and their trim (05–08). Simple also hides the ribbon and sleeve layers (04, 16, 17). All three retain the dress, which covers the missing torso surface.

| Consideration | Current export | Phase 02 fitted body |
| --- | --- | --- |
| Appearance | Preserves the current character and garment layers. | Adds a reconstructed torso and skin texture beneath the dress. |
| Garment fit | Existing intersections provide the baseline. | The 65-frame Blender comparison found no additional intersections. Existing sleeve, cape, and lower garment contacts remained. |
| Changing the dress | Removing it exposes gaps. | The completed torso supports garments with different coverage. |
| Integration | Uses the existing idle, face, hair physics, and footwear resources. | A new export requires matching configuration files and runtime checks. |

The completed torso offers little visible benefit while the dress stays on. Keep the existing export for these three choices. Revisit the decision if a new variation exposes the torso or a shared replacement passes the same appearance and motion checks. Intersection counts measure triangle pairs, including contacts hidden under clothing. Check visible clipping separately.

## Other outfits

The Phase 02 fitted and clean-skin bodies each have 5,324 vertices and 10,338 faces. Their vertex positions, topology, UVs, and joint weights match. The fitted version uses three material slots and the clean version uses two. Align the face assignments and texture layouts before sharing one mesh between the two looks. Switching the skin pattern is separate from hiding the original outfit's ribbon geometry.

| Candidate | Suggested skin and footwear | Fit checks |
| --- | --- | --- |
| Pajamas | Clean skin, barefoot | Loose sleeves, cuffs, neckline, and hem during bending |
| School uniform (JK) | Clean or ribbon-patterned skin, uniform shoes | Pleated skirt, socks, and transitions at the shoes |
| Suit | Clean skin, dress shoes or heels | Shoulders, jacket overlap, and trouser legs |

Start with pajamas to exercise a new garment and the existing barefoot option. Uniform shoes and dress shoes would need their own assets and contact calibration. For each garment, identify body regions that remain fully covered throughout its supported poses. Hide only those regions and check that no gaps appear at openings as the character moves.

## Refined body

Phase 03 introduced the higher-density mesh and seven body shape controls. Phase 04 refined UVs, skin color, and roughness. Phase 05 retained those controls, adjusted shoulder weights, and added four corrective shapes driven by left and right upper-arm rotation.

With both arms lowered at frame 1, the minimum shoulder triangle area improved from 21.8% to 77.3% of rest area. Across 137 sampled Blender frames, peak stretch reached 149.7% at frame 89. The sample excludes overhead reaches and simulated hair motion. Use these poses as references when checking the exported shape targets and reproducing the corrective weights in RealityKit.

The refined body has 49,246 vertices, about 9.25 times the base body's vertex count. Measure actual rendering and memory costs on the headset. Check the [barefoot stance and sole contact](footwear.md) separately because the Blender study retained the original foot pose.

## Switching behavior

- Within the original category, retain the existing material switch and [playback rules](spatial-prototype.md). Pause and reference mode disable switching. Reference shows Original and resuming natural playback restores the selection.
- Across assets, reuse joint names, motion definitions, facial controls, and interaction logic where compatible. [CharacterAsset](../Bina/Spatial/CharacterAsset.swift) currently loads a single USDZ. Idle, face, hair physics, and footwear configurations are tied to the model digest. Prepare and validate each asset with its matching resources before changing the visible character.
- Preserve the anchor, position, heading, user-selected height, idle phase, gaze, and expression. Recalculate sole contact for the target footwear. Verify that different garment bounds do not shift or rescale the character.
- If preparation fails, keep the current character and selection visible. Report the unavailable choice and allow another selection. Test repeated changes and interrupted loads for stale results.

## Evidence and next steps

The local study records are under `LocalAssets/Columbina/`. Compare `body-study-02/Fit-Review.md`, the `body-study-02-clean-skin/` project, and `body-study-05/Rig-review.md`. Keep source files, derived meshes, textures, and renders local. The [supplied notice](characters/columbina-model.md#supplied-notice) limits modifications and prohibits redistribution and adult-only works. This proposal records no permission for additional uses.

See the [Phase 06–10 plan](milestones.md#columbina-wardrobe) for the proposed implementation order and acceptance checks.
