# T057 — `host-v1` rig design

The host is built from an asymmetrical hair sweep, chin-pinned round face, compact shoulders, and a four-point enamel pin. Soft corners, plum ink, and single flat shadow planes keep the silhouette and face readable at small sizes. The prototype `cartoon_v2.png` set the legibility target, not the silhouette, paths, or palette. [Provenance and rights](../../../Sources/StudioMedia/CharacterRigProvenance.md).

## Anchors and fixed traits

Coordinates are design units in a 240 × 320 box, origin top-left, x right and y down. Left and right mean the viewer’s sides. `rise = 78 × (1 − legLength)` shifts the torso, head and joint roots as the legs change length; the idle soles stay on nearly the same baseline.

| Anchor | Position or transform |
|---|---|
| Chin | `(120, 130 + rise)`; head and all face marks scale about the default chin `(120, 130)` before the vertical shift. |
| Shoulders | `(120 ± 37 × shoulderWidth, 148 + rise)`; the top widens about x = 120 with the shoulders. |
| Hips | `(120 ± 19, 209 + rise)`; hip spacing does not change with shoulder width. |
| Elbow → wrist | Two arm links, 31 and 27 units. Hand and cuffs follow the wrist or sleeve endpoint. |
| Knee → ankle | Two leg links, `38 × legLength` and `40 × legLength`. Shoes attach at the ankle and stay level. |

`Angles.upper` and `.lower` are both absolute angles, measured from down: 0 is down, +90 is right, −90 is left. Legs and far arms paint behind the torso and head; set the near-arm flags to paint those arms in front. The offset for a link is `(length × sin(angle), length × cos(angle))`.

The approved definition owns all traits. `skin` colors the head, hands and exposed limbs; `hair` colors the swept hair; `top` colors the shirt and sleeves; `trousers` colors either bottom; `accent` colors pins, apron and shoe trim. Tee, jacket and apron change neckline and sleeve/torso details; skirt and trousers change the silhouette and exposed-leg fill. No pose or face name overrides these slots.

## Adding poses and expressions

Use `try CharacterRig(definition:)` with the definition resolved from approved canon. The string overload `geometry(pose:expression:)` verifies that both names are approved; T057 provides only `idle` and `neutral`. Approved but unimplemented names fail instead of drawing a substitute. `Geometry.draw(in:bounds:)` fits the box uniformly into a caller-supplied y-down Core Graphics context and leaves the background untouched.

- **T058:** add named `CharacterRig.Pose` values with absolute link angles and optional front-arm flags; dispatch the approved name, then pass the pose to the typed overload. Check all poses at proportion extremes and with both bottoms. The base has no body rotation, finger articulation, or prop anchors.
- **T059:** build marks in default head coordinates and pass paths through `rig.facePart`. Neutral landmarks: eye centers `(98, 91.5)` and `(140, 91.5)`, brow line near y = 80, mouth near `(120, 112)`. Use `rig.faceInk` for contrast; `shape`, `stroke`, and `oval` build fillable paths. Keep head, hair and cheeks in `fixedTraits`. Enable the T054 3 × 3 rig test once both catalogs land.

Example internal pose sketch (raised viewer-left arm; no new public pose name):

```swift
let idle = try rig.geometry(pose: "idle", expression: "neutral")
let anchors = CharacterRig.idle
let raisedArm = CharacterRig.Pose(
    leftArm: .init(upper: -75, lower: -125), rightArm: anchors.rightArm,
    leftLeg: anchors.leftLeg, rightLeg: anchors.rightLeg, leftArmInFront: true
)
rig.geometry(pose: raisedArm, expression: idle.expression).draw(in: context, bounds: bounds)
```

## Owner review

| Sample (480 × 640 PNG) | Head / leg / shoulder | Outfit |
|---|---|---|
| [Orchard](T057-host-orchard.png) | 1.10 / 0.90 / 0.90 | Teal jacket, slate trousers |
| [Tide](T057-host-tide.png) | 0.90 / 1.10 / 1.10 | Coral tee, indigo skirt |
| [Marigold](T057-host-marigold.png) | 1.00 / 1.00 / 1.00 | Amber apron, olive trousers |

These are idle/neutral samples with a backdrop drawn by the test, not by the rig. The rig tests verify all five palette slots, all six outfit combinations, proportion bounds, independent pose and face layers, and identical sRGB bitmap bytes on repeated renders. The 3 × 3 named-catalog test remains gated on T058 and T059.

To regenerate from the repository root:

```sh
CAMSTUDIO_T057_EVIDENCE_DIR="$PWD/specs/002-scene-dsl/evidence" \
  swift test --filter CharacterRigBehaviourTests/samples
```
