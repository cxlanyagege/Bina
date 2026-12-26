# Columbina wardrobe

Open the [Appearance window](spatial-prototype.md#character-and-space-controls) from the character tab and select Clothing to choose among three categories and five looks. The app starts with Original and remembers the selection during the current app session, including immersive re-entry.

## Outfit categories

| Category | Choices | Local asset |
| --- | --- | --- |
| Original outfits | Original, Light, Simple | `Columbina.usdz` with independent water heels or barefoot and eye cover controls |
| Other outfits | Moonlight pajamas | `ColumbinaPajamas.usdz` from the Phase 08 clean body and fitted garment |
| Unclothed | Refined body | `ColumbinaRefined.usdz` from Phase 07 |

Both additional looks include the original face, hair and ornaments. Both use a calibrated barefoot stance and have no eye cover. Their eye control selects closed or open lids. The current eye intent carries across categories. Returning to the original model restores its cover when the eyes are set to closed, along with the previous clothing layers and foot form.

## Prepare local resources

Start with the [local character resources](characters/columbina-model.md) and the completed studies in `LocalAssets/Columbina/`. The script expects the Phase 06 wardrobe manifest, the Phase 07 USDZ and pose samples, and the Phase 08 packed Blender file and inspection record. Run from the repository root using Blender 5.3.1 with its USD Python bindings.

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --disable-autoexec --python-exit-code 1 --python scripts/prepare-columbina-wardrobe.py
usdchecker --arkit Bina/Resources/Characters/ColumbinaPajamas.usdz
usdchecker --arkit Bina/Resources/Characters/ColumbinaRefined.usdz
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --disable-autoexec --python-exit-code 1 --python scripts/tests/test_prepare_columbina_wardrobe.py
```

The preparation script checks input hashes, compares the Phase 08 joint order, bind transforms and frame 1 pose with Phase 07, and exports the fitted garment with its packed textures. It bakes hair and collar clearance, preserves 60 facial targets and converts four sleeve corrections to the same release and lift convention as the refined shoulders. The studio and motion tests stay in Blender. The script copies the verified refined USDZ unchanged and writes `ColumbinaWardrobe.json` alongside both packages in `Bina/Resources/Characters/`. The visionOS target bundles all three generated files. Keep these files local and regenerate them together after revalidating authoring changes.

The Blender tests compare topology, UVs, material coverage and facial targets with the source. They also check the packaged skin weights and sleeve corrections against 13 frames of the fitted action with a 0.01 mm tolerance.

## Why keep the current asset for original outfits?

[CharacterOutfitBinding](../Bina/Character/CharacterOutfit.swift) changes the visibility of seven named materials on the imported model. Original restores all seven. Light hides the shoulder cape, back cloak, and their trim (05–08). Simple also hides the ribbon and sleeve layers (04, 16, 17). All three retain the dress, which covers the missing torso surface.

| Consideration | Current export | Phase 02 fitted body |
| --- | --- | --- |
| Appearance | Preserves the current character and garment layers. | Adds a reconstructed torso and skin texture beneath the dress. |
| Garment fit | Existing intersections provide the baseline. | The 65-frame Blender comparison found no additional intersections. Existing sleeve, cape, and lower garment contacts remained. |
| Changing the dress | Removing it exposes gaps. | The completed torso supports garments with different coverage. |
| Integration | Uses the existing idle, face, hair physics, and footwear resources. | A new export requires matching configuration files and runtime checks. |

The completed torso offers little visible benefit while the dress stays on. Keep the existing export for these three choices. Revisit the decision if a new variation exposes the torso or a shared replacement passes the same appearance and motion checks. Intersection counts measure triangle pairs, including contacts hidden under clothing. Check visible clipping separately.

## Garment studies

The Phase 02 fitted and clean-skin bodies each have 5,324 vertices and 10,338 faces. Their vertex positions, topology, UVs, and joint weights match. The fitted version uses three material slots and the clean version uses two. Phase 06 unified the material layout for the two skin options. Switching the skin pattern is separate from hiding the original outfit's ribbon geometry.

| Candidate | Suggested skin and footwear | Fit checks |
| --- | --- | --- |
| Pajamas | Clean skin, barefoot | Loose sleeves, cuffs, neckline, and hem during bending |
| School uniform (JK) | Clean or ribbon-patterned skin, uniform shoes | Pleated skirt, socks, and transitions at the shoes |
| Suit | Clean skin, dress shoes or heels | Shoulders, jacket overlap, and trouser legs |

Phase 08 fitted the pajamas on the clean body with a 185-frame Blender action. The school uniform and suit remain future options. Uniform shoes and dress shoes would need their own assets and contact calibration. For each garment, identify body regions that remain fully covered throughout its supported poses. Hide only those regions and check that no gaps appear at openings as the character moves.

## Refined body

Phase 03 introduced the higher-density mesh and seven body shape controls. Phase 04 refined UVs, skin color, and roughness. Phase 05 retained those controls, adjusted shoulder weights, and added four corrective shapes driven by left and right upper-arm rotation.

With both arms lowered at frame 1, the minimum shoulder triangle area improved from 21.8% to 77.3% of rest area. Across 137 sampled Blender frames, peak stretch reached 149.7% at frame 89. The sample excludes overhead reaches and simulated hair motion. Use these poses as references when checking the exported shape targets and reproducing the corrective weights in RealityKit.

The refined body has 49,246 vertices, about 9.25 times the base body's vertex count. Measure actual rendering and memory costs on the headset. Phase 07 calibrated the ankle and forefoot independently of the [original footwear layer](footwear.md).

## Switching behavior

[CharacterIdleMotion](../Bina/Character/CharacterIdleMotion.swift) retains the original import as the motion source. [CharacterWardrobeBinding](../Bina/Character/CharacterWardrobe.swift) checks the selected package digest against the source pairing, imports it through RealityKit and validates the ordered joints, skin material and shape channels. The source profiles stay bound to the original. The active second import receives the same pose including attention and hair motion, with its four calibrated foot transforms and shoulder or sleeve corrections. It also receives the current semantic facial sample, including speech.

The current character remains visible while loading. Only the latest valid request can commit. A failed request leaves the selection unchanged and the same option can be retried. Returning to the original releases the additional import. Pause and reference comparison invalidate pending requests and disable switching. Reference temporarily shows Original with water heels. Natural playback restores the selection.

Changing categories keeps the presentation parent, world anchor, heading, user scale and idle phase. The app measures each imported sole band before attachment and cancels an unconfirmed floor preview when the category changes. Switching layers on the original leaves the contact point and preview intact. Bare feet lower the head relative to water heels at the same scale.

Run `CharacterWardrobeTests` and `CharacterOutfitTests` on a visionOS simulator with the local packages present. Check the test report for skipped resource tests. On the headset, inspect the shirt collar, hair, sleeves, eye states and sole contact during repeated switches, speech and head turns. The Blender fit study did not include runtime hair simulation.

## Evidence and next steps

The local study records are under `LocalAssets/Columbina/`. Compare `body-study-02/Fit-Review.md`, the `body-study-02-clean-skin/` project, and `body-study-05/Rig-review.md`. Keep source files, derived meshes, textures, and renders local. The [supplied notice](characters/columbina-model.md#supplied-notice) limits modifications and prohibits redistribution and adult-only works. Packaging for a local build grants no additional permissions.

See the [Phase 06–10 plan](milestones.md#columbina-wardrobe) for the remaining device checks.
