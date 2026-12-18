# Implementation Plan: Scene DSL (SceneV1)

**Branch**: `main` (Spec Kit feature `002-scene-dsl`) | **Date**: 2026-12-18 | **Spec**: [spec.md](spec.md)

**Input**: [Feature specification](spec.md), [R4 report](../../docs/research/R4-code-rendered-visuals.md),
[prototype findings](../../prototypes/scene-dsl/README.md) and [owner decisions](../../docs/research/DECISIONS.md)

## Summary

Add a fourth kind of shot to the 001 cut plan: a **scene shot** whose picture is plain, validated data written
by the user's qualified text CLI and drawn by CamStudio's own renderer. One typed scene format (SceneV1)
covers pixel, flat cartoon, motion graphics and product-review layouts, with keyframes, parallax, a fixed
lint plus a text-only critic loop, and reusable parametric characters approved into series canon. Nothing
model-written ever runs. Styles ship one at a time behind the owner's 80%/95% live-trial gate (OD-3).
The work extends the existing four lanes; it adds no package, target or third-party dependency.

## Technical Context

- **Language/Version**: Swift 6 language mode in the existing SwiftPM package (001 plan); no new target.
- **Primary Dependencies**: Apple Core Graphics, Core Text, Core Image, ImageIO only (already used by
  `ShotRenderer`). No SVG/Lottie/web renderer, no new package, no third-party art (OD-1).
- **Storage**: Scenes are inline, canonicalised JSON inside the accepted shot snapshot (cap 64 KiB each);
  character definitions are approved canon facts; the accepted rendered media stays a hashed asset
  (`Shot.renderAssetDigest`). Drafts, candidates and lint results are not accepted history.
- **Testing**: Swift Testing per lane with stored model replies (no live call): validator corpus (at least 20
  refusal cases), renderer golden pixels per style, determinism x10, deadline abort, scoped-edit
  byte-identity, EN/VI text fit, older-app refusal of scene packages. Live style trials are separate,
  user-approved evidence (OD-3), recorded under `specs/002-scene-dsl/evidence/`.
- **Target Platform**: Apple Silicon macOS 27.0+ (001).
- **Project Type**: Extension of the regular document app; no new app or helper (a helper only if deadline
  research R-03 requires it).
- **Performance Goals**: Typical frame (<= 200 elements) under 0.5 s; 5 s shot export typically under 60 s (target, not a cap; hard per-shot draw limit 90 s); prototype
  baseline was 73-128 ms per 1080x1920 frame at 45-165 nodes. Measure on target Mac per style; no claim
  before measurement.
- **Constraints**: Limits in [contracts/scene-schema.md](contracts/scene-schema.md); draw allowances 1 s
  per element / 5 s per frame / 90 s per shot (hard limits; 60 s export is the typical-case target, decision 2026-12-18 from R-03 numbers: 150 frames x 80-130 ms base); at most 3 provider calls per shot request; one live cloud
  attempt at a time app-wide; text and label sources restricted (FR-010); no network, no file paths in scenes.
- **Scale/Scope**: Up to 5 scene shots per episode, 2 episodes in feature 001's proof; one shipped base
  character; four styles.

## Constitution Check

| Gate | Before research | After design |
|---|---|---|
| I. Native/CamKit/en+vi | Pass: preview and approval in the document window, EN/VI strings and descriptions | Pass: scene review pane, findings list, call-count sheet and character approval have keyboard/VoiceOver paths (contract) |
| II. User-owned providers | Pass: only the qualified text route; model output is data | Pass: no new route; scene operation reuses stdin/schema/no-tools rules; one user approval covers the shown, capped batch of up to 3 calls (Constitution 2.1.0 II(b)); each call re-checks route state; no retry of uncertain outcomes |
| III. Rights-clean media | Pass: no third-party art in v1 (OD-1) | Pass: base character and every shipped asset is our own work with provenance recorded; user photos only through admitted assets |
| IV. Package and canon | Pass: scenes and characters travel in the package | Pass: character changes only via user-approved canon; older episodes keep their canon revision; scoped edits preserve other shots |
| V. Testable claims | Pass: every FR has an offline test | Pass: quickstart separates stored-reply proof, measured Mac proof and live style trials |
| Release | Pass | Style gate (OD-3) is a release check; no style ships without recorded evidence |

No violations; Complexity Tracking is empty. Two points need verification during implementation, not waivers:
the exact consent wording must be confirmed against the 001 exact-operation consent wording (research R-04;
the batch reading is recorded in Constitution 2.1.0), and the
deadline guarantee must be proven by measurement (R-03). Decided: scene operations use a separate
`ProviderCapability.scene` with a 240 s deadline (measured 40-132 s); `ProviderCapability.text` stays at 120 s (R-04, T030).

## Project Structure

### Documentation (this feature)

```text
specs/002-scene-dsl/
├── spec.md
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── checklists/requirements.md
├── contracts/
│   ├── scene-schema.md
│   ├── authoring-and-critic.md
│   └── render-and-integration.md
└── tasks.md            # later, /speckit.tasks
```

### Source Code (extends the 001 layout; lanes unchanged)

```text
Sources/StudioCore/          # Core lane
├── Scene.swift              # SceneV1 values, strict decode, limits
├── SceneValidator.swift     # schema, bounds, caps, cost estimate, reference + text-source rules
├── CharacterDefinition.swift# parametric character values and bounds
├── CutPlan.swift            # edit: ShotVisual.Template.scene + ShotLayer.scene(SceneV1)
└── Canon.swift              # edit: CanonValue.character, ApprovedCanon.characters
Sources/StudioProviders/     # Providers lane
└── SceneAuthoring.swift     # scene/repair/critic text operations over the existing text runner
Sources/StudioMedia/         # Media lane
├── SceneRenderer.swift      # draw nodes, effects, lowres upscale, deadlines
├── SceneMotion.swift        # keyframes, easing, camera, parallax
├── SceneLint.swift          # text fit, contrast, margins, overlap, empty shot
├── CharacterRig.swift       # original procedural base character
└── ShotRenderer.swift       # edit: dispatch scene shots
Sources/CamStudio/           # App + scripts lane
├── SceneShotView.swift      # preview, findings, candidate accept/discard
├── SceneApprovalSheet.swift # call cap, data sent, consent
├── CharacterCanonView.swift # propose/approve characters
└── (edits to ReviewWorkspace, SeriesView, strings en/vi)
Tests/{StudioCoreTests,StudioProvidersTests,StudioMediaTests,CamStudioTests}/  # per lane
Tests/StudioCoreTests/Fixtures/Scenes/   # reference scenes and bad-reply corpus (Core-owned, T007)
Tests/StudioMediaTests/Fixtures/Scenes/  # golden PNGs and stored replies (Media-owned)
scripts/scene-trial.sh       # live style-trial driver (App lane), user-approved only
specs/002-scene-dsl/evidence/# trial results per style and route
prototypes/scene-dsl/        # reference only; never compiled into the app
```

**Structure Decision**: Same lane ownership as 001 `tasks.md`: Core owns scene and character values plus all
validation (pure, no rendering, no process APIs); Providers owns the text operations; Media owns drawing,
motion, lint and the rig; App/scripts owns UI, consent, canon workflow and trials. Core never imports Media;
Media consumes validated `SceneV1` values only. The prototype renderer is a reference, not shipped.

**Lane write ownership for 002**: unchanged from 001 (Core: `Sources/StudioCore/`, `Tests/StudioCoreTests/`;
Providers; Media; App + scripts incl. `Package.swift`). `CutPlan.swift` and `Canon.swift` edits belong to Core.

**Dependency order**: Core values and validator first (all lanes need them) -> Media renderer/lint and
Providers operation in parallel against fixtures -> App UI/consent/canon workflow -> live style trials.

## Complexity Tracking

None.
