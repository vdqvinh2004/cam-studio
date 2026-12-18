---
description: "Implementation tasks for Scene DSL (SceneV1)"
---

# Tasks: Scene DSL (SceneV1)

**Input**: [spec](spec.md), [plan](plan.md), [research](research.md), [data model](data-model.md),
[scene schema](contracts/scene-schema.md), [authoring and critic](contracts/authoring-and-critic.md),
[render and integration](contracts/render-and-integration.md), [quickstart](quickstart.md).

**Tests**: Write each phase's tests first and prove they fail for the intended reason; then make the same fixtures pass. Default tests use stored model replies: no live call, download or charge. Live work is limited to the marked trial tasks, each user-approved.

## Format: `[ID] [P?] [Story] (Lane) Description`

`[P]` means the task can run in the stated wave beside other `[P]` tasks: different files, and every task it names after "After" is done. A task that joins lanes or needs an unfinished task is not `[P]`. Each agent gets at most two task IDs per session; tasks are sized for one sitting.

## Path Conventions

Same lanes and exclusive write ownership as feature 001 (`specs/001-camstudio-foundation/tasks.md`).

| Lane | Exclusive write ownership |
|---|---|
| Core | `Sources/StudioCore/`, `Tests/StudioCoreTests/` |
| Providers | `Sources/StudioProviders/`, `Tests/StudioProvidersTests/` |
| Media | `Sources/StudioMedia/`, `Sources/StudioLoudness/`, `Tests/StudioMediaTests/`, and `prototypes/scene-dsl/` for spike work |
| App + scripts | `Sources/CamStudio/`, `Tests/CamStudioTests/`, `Package.swift`, `Package.resolved`, `scripts/`, `README.md`, `SECURITY.md` |

One writer per lane per file. No worker edits another lane's files. `specs/002-scene-dsl/evidence/` files are owned by the one task that names each file; `contracts/authoring-and-critic.md` is edited only by the Providers tasks that name it. `specs/001-camstudio-foundation/` is never edited here. If three workers are used, combine Core + Providers on one worker and run those tasks serially.


## Phase 1: Risk Spikes (open risks first)

Four open risks from [research.md](research.md) are settled before any dependent implementation. Each spike writes only its own evidence file under `specs/002-scene-dsl/evidence/` and throwaway code under `prototypes/scene-dsl/` (Media) or a scratch checkout (Core, Providers); no `Sources/` change. Each result is one of: confirmed, tightened caps, or an owner question. T-numbers after this phase must follow the recorded outcome.

- [x] T001 [P] (Media) Measure the worst legal node under the planned caps (256-command full-canvas fill and stroke with alpha, 400 nodes, 128x128 grid at full resolution, 2,000 particles, each effect) on the target Apple Silicon Mac by extending `prototypes/scene-dsl/` with generated worst-case scenes in `prototypes/scene-dsl/tests/worst/`; record median and worst per case and the machine in `specs/002-scene-dsl/evidence/R-03-worst-node.md` (R-03, FR-005, SC-003, SC-004).
- [x] T002 (Media) After T001, decide in `specs/002-scene-dsl/evidence/R-03-decision.md`: keep in-process drawing with a watchdog, or use a killable render helper; fit the cost-budget constants to the measurements; list any cap that must be tightened in `contracts/scene-schema.md` terms (R-03, FR-005, FR-006).
- [x] T003 [P] (Providers) Compare the grouped 3-call approval in [contracts/authoring-and-critic.md](contracts/authoring-and-critic.md) with the 001 exact-operation consent wording in `specs/001-camstudio-foundation/contracts/provider.md` and the consent types in `Sources/StudioProviders/`; write verdict, exact proposed wording and any needed 001 amendment in `specs/002-scene-dsl/evidence/R-04-consent.md`. Do not edit `specs/001-camstudio-foundation/`; an amendment is an owner question (R-04, OD-2, FR-011).
- [x] T004 (Providers) After T003, read-only inspect the installed `claude` and `codex` structured-output options and `Sources/StudioProviders/TextCLICommand.swift` argument building (no live call) and record in `specs/002-scene-dsl/evidence/R-04-structured-output.md` whether a bare-JSON reply schema can be enforced for a scene, plus a 240 s deadline check against `ProviderProcess` limits; then update `specs/002-scene-dsl/contracts/authoring-and-critic.md` with the confirmed consent and output wording (R-04, FR-011).
- [x] T005 [P] (Media) Determinism spike in `prototypes/scene-dsl/`: draw each reference scene 10 times and compare hashes; compare Core Image output on GPU versus the software renderer for vignette, bloom and posterize; check Vietnamese diacritic fallback in the explicit font list; record results and the chosen effect path in `specs/002-scene-dsl/evidence/R-06-determinism.md` (R-06, FR-007, SC-005).
- [x] T006 [P] (Core) Check that the last pre-002 commit (record its SHA) refuses a package whose shot has template `scene`: decode a hand-edited fixture with the pre-002 `ShotVisual` and package reader in a scratch checkout, confirm refusal without any write, and record the result and error text in `specs/002-scene-dsl/evidence/R-08-compat.md` (R-08, FR-020).

**Checkpoint**: Four evidence files exist. Foundational tasks that depend on them say so; if a spike finds a blocker, stop and report it to the coordinator before dependent work.

## Phase 2: Foundational (Blocking Prerequisites)

Freeze Core values and the validator first; other lanes build against them with fixtures. Red tests come first and fail for the intended reason; the same fixtures turn green. TDD order: T007 and the three test tasks, then the implementation tasks.

- [x] T007 [P] (Core) Create the bad-reply corpus (at least 20 JSON files, one defect each: unknown version, key, kind, link, path, embedded code, bad colour, non-finite number, out-of-range, duplicate ID, bad palette index, unknown asset, character, pose, expression or slot ID, literal text, over-long path, too many nodes, points, grid cells, particles, effects, oversized scene) and good reference scenes for the four styles in `Tests/StudioCoreTests/Fixtures/Scenes/` (slot-based text, no literal strings; adapted from `prototypes/scene-dsl/scenes/`; this is the only copy) (FR-002, FR-004, FR-005, FR-010, SC-002).
- [x] T008 [P] (Core) Add validator tests that load every corpus file and assert the exact refusal reason and path from the closed list, plus all reference scenes pass, in `Tests/StudioCoreTests/SceneValidatorTests.swift` (FR-003, FR-004, FR-005, SC-002; `Scene.version`, `Scene.nodes`, `Node.kind`, `Node.id`, `path.d`, `poly.pts`, `pixelGrid`, `particles`, `Totals`), plus an `image` node whose asset is not admitted or whose `exportUse` is not `cleared` is refused for export (FR-022, constitution V).
- [x] T009 [P] (Core) Add character tests for bounds, unique names, unapproved use refused, scene trait override refused, one canon slot per name, approval and older-revision isolation in `Tests/StudioCoreTests/CharacterDefinitionTests.swift` (FR-015, FR-016; `Character.name`, `Character.base`, `Character.proportions`, `Character.palette`, `Character.outfit`, `Character.poses`, `Character.expressions`, Canon rule).
- [x] T010 [P] (Core) Add scene-shot tests: `ShotVisual.template` scene has exactly one scene layer, existing templates unchanged, text slots resolve against the episode, camera track converts to frame-based `CameraKeyframe`s, canonical bytes are stable and at most 64 KiB, in `Tests/StudioCoreTests/SceneShotPlanTests.swift` (FR-001, FR-008, FR-010; `ShotVisual.template`, `ShotVisual.layers`, `Shot.renderAssetDigest`, `Validation`, `Scene.canonicalBytes`, `Scene.camera`).
- [x] T011 [P] (Core) Add tests for `SceneAttempt` (call cap 3, calls used 0-3, terminal outcome), `ValidationReport` content limits, `Finding` and `Candidate` (one per shot, discarded when base head changes) in `Tests/StudioCoreTests/SceneAttemptTests.swift` (FR-011, FR-013, FR-014; `SceneAttempt`, `ValidationReport`, `Finding`, `Candidate`).
- [x] T012 (Core) After T008 and T010: implement `SceneV1` values, strict decoder (unknown keys and kinds refused), canonical JSON and the limits table in `Sources/StudioCore/Scene.swift` (FR-003, FR-005; `Scene.style`, `Scene.palette`, `Scene.background`, `Scene.lowres`, `Scene.effects`, `Node.depth`, `Node.anim`, `Geometry`, `text`, `image`, `character`).
- [x] T013 [P] (Core) Add the fixed bilingual label list (price, pros, cons, rating and others needed by the four styles) with EN and VI text in `Sources/StudioCore/SceneLabels.swift` (FR-010).
- [x] T014 (Core) After T012 and T013: implement `SceneValidator` returning a `ValidationReport` with the closed refusal reasons, bounds, caps, reference resolution (assets, characters, poses, expressions, text slots, palette indices) and style-release check hook in `Sources/StudioCore/SceneValidator.swift` (FR-004, FR-005, SC-002; all `Node.*` and `Totals` rows). Make T008 green.
- [x] T015 (Core) After T012 and T002: implement the pure cost estimate and budget (points x covered area plus effect weights, constants from the R-03 decision) and apply any tightened caps in `Sources/StudioCore/SceneCost.swift`; add its tests in `Tests/StudioCoreTests/SceneCostTests.swift` first (FR-005, SC-003).
- [x] T016 [P] (Core) After T009: implement `CharacterDefinition`, `CanonValue.character`, slot and validation rules and `ApprovedCanon.characters` in `Sources/StudioCore/CharacterDefinition.swift` and `Sources/StudioCore/Canon.swift` (FR-015, FR-016; character rows of [data-model.md](data-model.md)).
- [x] T017 (Core) After T012 and T014: add `ShotVisual.Template.scene`, `ShotLayer.scene(SceneV1)`, scene-shot validation against the episode and camera-to-keyframe conversion in `Sources/StudioCore/CutPlan.swift` without changing existing templates (FR-001, FR-008; `ShotVisual.template`, `ShotVisual.layers`, `Scene.camera`). Make T010 green.
- [x] T018 [P] (Core) After T011: implement `SceneAttempt` (cap 3), `Finding` and `Candidate` in `Sources/StudioCore/SceneAttempt.swift` (FR-011, FR-013, FR-014).
- [x] T019 [P] (Core) After T012: implement the structured-output JSON schema and the short scene spec text (from `prototypes/scene-dsl/prompts/spec.md` and [contracts/scene-schema.md](contracts/scene-schema.md)) in `Sources/StudioCore/SceneSchema.swift` with a test that the schema accepts every reference scene in `Tests/StudioCoreTests/SceneSchemaTests.swift` (FR-003, SC-006).
- [x] T020 [P] (Media) After T012: load the four reference scenes written by T007 from `Tests/StudioCoreTests/Fixtures/Scenes/` (no copies; Media writes no scene JSON) and confirm each uses slot-based text only; add only Media-specific golden inputs under `Tests/StudioMediaTests/Fixtures/Scenes/` (FR-002, FR-010).

**Checkpoint**: Core values and validator compile, corpus and shot-plan tests are green in the Core lane, and other lanes can import `SceneV1`. Run the full Core tests before US phases start.

## Phase 3: User Story 1 - Get a styled shot from a prompt (Priority: P1) MVP

**Goal**: A stored model reply becomes a validated, drawn, animated scene shot that previews and exports in 1080x1920. **Independent Test**: With stored replies and a fixture provider, add one scene shot per style, preview, accept and export; the export shows the picture and motion; drawing twice is identical; EN and VI editions both show correct text. TDD order: tests T-first, then Media drawing, Providers draft and App flow in parallel, then the join.

- [x] T021 [P] [US1] (Media) After T020: add renderer tests for the four reference scenes (golden hash recorded after owner review of the picture), EN and VI text fit, pixel upscale without smoothing and identical output over 10 draws in `Tests/StudioMediaTests/SceneRendererTests.swift` (FR-002, FR-007, FR-009, FR-010, SC-001, SC-005). Base tests active; EN/VI layout waits for T026 and the six full reference pictures are [owner-approved 2026-12-18](evidence/T021-final/README.md) with pinned PNG hashes after T029.
- [x] T022 [P] [US1] (Media) After T012: add motion tests for easing, node tracks, camera and depth parallax at sampled times in `Tests/StudioMediaTests/SceneMotionTests.swift` (FR-008; `Scene.camera`, `Node.anim`, `Node.depth`).
- [x] T023 [P] [US1] (Providers) After T019: add `sceneDraft` tests with the fake child: stdin only and at most 64 KiB, schema argument, stored reply decodes through Core, 240 s deadline, no tools, one live attempt at a time, in `Tests/StudioProvidersTests/SceneAuthoringTests.swift` (FR-011).
- [x] T024 [P] [US1] (App) After T018: add the fixture-provider flow test (request, approval, draft, validate, candidate, accept, export contains the styled frames) for one scene per style and both language editions in `Tests/CamStudioTests/SceneShotFlowTests.swift` (FR-001, FR-002, FR-010, SC-001).
- [x] T025 [US1] (Media) After T021, T014: implement `SceneRenderer` shapes, gradients, paths, polygons, strokes, background, low-resolution canvas with nearest upscale and the node-order loop in `Sources/StudioMedia/SceneRenderer.swift` (FR-002, FR-009; `Scene.lowres`, `Scene.background`, `Node.kind`, `Geometry`).
- [x] T026 [P] [US1] (Media) After T025: draw text slots from the chosen edition with the explicit font list and metric-based fitting, and the admitted-photo `image` node, in `Sources/StudioMedia/SceneText.swift` and `Sources/StudioMedia/SceneRenderer.swift` hook (FR-010, FR-022; `text`, `image`).
- [x] T027 [P] [US1] (Media) After T025, T005: draw `pixelGrid`, seeded `particles` and the effect allow-list using the effect path chosen in R-06 in `Sources/StudioMedia/SceneEffects.swift` (FR-007, FR-009; `pixelGrid`, `particles`, `Scene.effects`).
- [x] T028 [P] [US1] (Media) After T022: implement keyframes, easing, camera and depth parallax evaluation in `Sources/StudioMedia/SceneMotion.swift` (FR-008).
- [x] T029 [US1] (Media) After T025, T026, T027, T028, T017: dispatch scene shots from `ShotRenderer` to the scene renderer, leaving photo-motion and product-card output byte-identical (existing tests stay green), in `Sources/StudioMedia/ShotRenderer.swift`; make T021 green and record goldens (FR-001, SC-001, SC-005).
- [x] T030 [P] [US1] (Providers) After T023, T004: implement the `sceneDraft` operation over the existing text runner with Core's schema, strict reply handling and a 240 s deadline in `Sources/StudioProviders/SceneAuthoring.swift` (FR-011; [authoring contract](contracts/authoring-and-critic.md)).
- [x] T031 [P] [US1] (Core) After T012: derive the accessible text description of a scene shot from node kinds and text slots (not model prose), EN and VI, in `Sources/StudioCore/SceneDescription.swift` with tests in `Tests/StudioCoreTests/SceneDescriptionTests.swift` (FR-021).
- [x] T032 [P] [US1] (App) Implement the shipped style-release record reader (`StyleRelease`: `style`, `route`, `prompts`, `firstTryValid`, `afterFollowUpsValid`, `released`) so the app offers only released styles, with a test-only override, in `Sources/CamStudio/SceneStyleRelease.swift` and `Tests/CamStudioTests/SceneStyleReleaseTests.swift` (OD-3, FR-002).
- [x] T033 [P] [US1] (App) After T031: implement the scene shot pane (preview with motion, accessible description, accept and discard, keyboard paths, empty and loading states) in `Sources/CamStudio/SceneShotView.swift` (FR-021).
- [x] T034 [P] [US1] (App) After T004: implement the approval sheet showing route, the call cap (3), follow-up possibility and the data sent, with decline sending nothing; the one batch approval covers the shown cap, and calls beyond it, on another route or vendor, or with new data need a new approval, in `Sources/CamStudio/SceneApprovalSheet.swift` (FR-011, OD-2, SC-010).
- [x] T035 [US1] (App) After T030, T029, T033, T034, T032: wire scene generation, validation, candidate acceptance (new revision with hashed render asset) into the review session and document commit in `Sources/CamStudio/ReviewSession.swift` and `Sources/CamStudio/ReviewWorkspace.swift` (FR-001, FR-014, FR-019; `Shot.renderAssetDigest`).
- [x] T036 [P] [US1] (App) After T033: add complete English and Vietnamese UI strings and accessibility labels for the scene pane and approval sheet in the app's localization resources under `Sources/CamStudio/Resources/` (FR-021, SC-011).
- [x] T037 [US1] (App) Join: after T035 and T036, run T024 and the Core, Providers and Media suites; fix integration gaps only in App files and report any other-lane defect to its owner (FR-001, FR-002, SC-001). Record the run in `specs/002-scene-dsl/evidence/join-us1.md`.

**Checkpoint**: Fixture flow works offline for all four styles; export plays; photo-motion and product-card shots unchanged.

## Phase 4: User Story 2 - Unsafe or oversized scenes are refused (Priority: P2)

**Goal**: Bad, hostile or slow replies are refused or stopped with a readable reason and the last good picture stays. **Independent Test**: Run the bad-reply corpus and a slow-scene fixture; every case is refused or stopped, the window stays responsive, and the previous accepted shot is unchanged.

- [x] T038 [P] [US2] (Media) After T002: add deadline tests: an engineered slow node stops at the allowance, `costOverBudget` refuses before drawing, discarded late results never commit, main-thread responsiveness is measured, in `Tests/StudioMediaTests/SceneDeadlineTests.swift` (FR-005, FR-006, SC-003).
- [x] T039 [P] [US2] (Providers) After T023: add reply-shape tests: code fence, prose around the object, truncated, over 2 MiB, multiple objects, wrong top-level type each refused with a distinct reason in `Tests/StudioProvidersTests/SceneReplyTests.swift` (FR-004, SC-002).
- [x] T040 [P] [US2] (App) After T018: add failure-state tests: refused or failed scene keeps the prior accepted picture or the visible product-card fallback, shows a distinct EN and VI reason, and a stale or late result is dropped, in `Tests/CamStudioTests/SceneFailureStateTests.swift` (FR-014, SC-009).
- [x] T041 [US2] (Media) After T038, T015: implement the cost gate, per-node, per-frame and per-shot allowances, cancellable worker and watchdog in `Sources/StudioMedia/SceneDeadline.swift` and its hook in `Sources/StudioMedia/SceneRenderer.swift` (FR-005, FR-006, SC-003).
- [x] T042 [US2] (Media) Only if `evidence/R-03-decision.md` chose a helper: implement the killable render helper and its pinned launch contract after T041 in `Sources/StudioMedia/SceneRenderHelper/` and make the deadline tests pass through it; otherwise mark this task done with the note 'not needed per R-03' (FR-006). — not needed per R-03.
- [x] T043 [US2] (Providers) After T039, T030: implement strict reply handling and distinct terminal reasons for malformed, truncated and over-limit replies in `Sources/StudioProviders/SceneAuthoring.swift` (FR-004).
- [x] T044 [US2] (App) After T040: implement failure states, EN and VI reason text for every closed refusal reason and recovery actions in `Sources/CamStudio/SceneShotView.swift` and the localization resources (FR-014, SC-011).
- [x] T045 [US2] (App) Join: after T041, T042, T043, T044, run T040, T008 and T038; confirm the corpus gives 0 drawn pictures and the previous shot unchanged (SC-002, SC-003). Record the run in `specs/002-scene-dsl/evidence/join-us2.md`.

**Checkpoint**: All corpus cases refused with reasons; slow scene stops in time; accepted media untouched by failures.

## Phase 5: User Story 3 - Text critic loop (Priority: P3)

**Goal**: Fixed lint findings plus at most two follow-up calls improve a scene; the user accepts or discards. **Independent Test**: A stored faulty scene yields lint findings without a model call; a stored revision becomes a candidate; accept replaces, discard keeps; at most 3 calls per request.

- [x] T046 [P] [US3] (Media) After T020: add lint tests for text overflow in EN and VI, contrast below 4.5:1, margins under 6%, off-canvas, heavy overlap and empty shot in `Tests/StudioMediaTests/SceneLintTests.swift` (FR-012).
- [x] T047 [P] [US3] (Providers) After T023: add `sceneRepair` and `sceneRevise` tests: shared cap of 2 follow-ups, no call after cancel, no call beyond the shown batch cap without a new approval, uncertain outcome, route change or qualification loss, call count matches calls made, in `Tests/StudioProvidersTests/SceneBudgetTests.swift` (FR-011, FR-013, SC-010).
- [x] T048 [P] [US3] (App) After T018: add tests for the findings list, candidate accept and discard, stale-head discard, cancel during a follow-up, and the shown call count versus actual calls in `Tests/CamStudioTests/SceneCriticFlowTests.swift` (FR-013, FR-014, SC-007, SC-010).
- [x] T049 [US3] (Media) After T046, T026: implement text-fit, contrast and safe-margin lint in `Sources/StudioMedia/SceneLint.swift` (FR-012).
- [x] T050 [US3] (Media) After T049: implement off-canvas, overlap and empty-shot lint and EN and VI finding text in `Sources/StudioMedia/SceneLint.swift` (FR-012, SC-007).
- [x] T051 [US3] (Providers) After T047, T030, T004: implement `sceneRepair` and `sceneRevise` and the shared 3-call budget in `Sources/StudioProviders/SceneAuthoring.swift` (FR-011, FR-013, OD-2).
- [x] T052 [US3] (App) After T048, T050, T051, T035: implement findings UI, optional follow-up run, candidate accept and discard and cancellation in `Sources/CamStudio/SceneShotView.swift`, `Sources/CamStudio/ReviewSession.swift` and localization resources (FR-013, FR-014, SC-007).
- [x] T053 [US3] (App) Join: after T052, run T046, T047, T048 and confirm zero unapproved calls in the provider cases (SC-007, SC-010). Record the run in `specs/002-scene-dsl/evidence/join-us3.md`.

**Checkpoint**: Lint without model works; follow-ups never exceed the cap; discarded or late candidates change nothing.

## Phase 6: User Story 4 - Same character in episode two (Priority: P4)

**Goal**: A parametric character approved in episode one looks the same in episode two with new poses and expressions. All art is CamStudio's own original procedural work (OD-1); record provenance. **Independent Test**: Approve a character, create episode two, draw three poses by three expressions, compare fixed traits; a rejected change leaves canon and episode one unchanged.

- [x] T054 [P] [US4] (Media) After T016: add rig tests: same definition gives identical fixed-trait geometry across at least 3 poses and 3 expressions, proportions stay within bounds, output deterministic, in `Tests/StudioMediaTests/CharacterRigTests.swift` (FR-015, FR-016, SC-008).
- [x] T055 [P] [US4] (Providers) After T023, T016: add `characterPropose` tests (one call, values only from bounded choices, out-of-range refused, separate approval) in `Tests/StudioProvidersTests/CharacterProposeTests.swift` (FR-015).
- [x] T056 [P] [US4] (App) After T016: add a canon-flow test: propose, approve, episode two reuses the approved version, rejected or conflicting proposal changes neither canon nor episode one, in `Tests/CamStudioTests/CharacterCanonFlowTests.swift` (FR-015, SC-008).
- [x] T057 [US4] (Media) After T054: draw the original base character (body, head, proportions, palette slots, outfit slots) procedurally in `Sources/StudioMedia/CharacterRig.swift`; add provenance and rights note 'original CamStudio work, no third-party source' in `Sources/StudioMedia/CharacterRigProvenance.md` (FR-017, OD-1; `Character.base`, `Character.proportions`, `Character.palette`, `Character.outfit`).
- [x] T058 [US4] (Media) After T057: add at least 6 poses in `Sources/StudioMedia/CharacterPoses.swift` (FR-016; `Character.poses`).
- [x] T059 [US4] (Media) After T057: add at least 5 expressions (face set) in `Sources/StudioMedia/CharacterFaces.swift` (FR-016; `Character.expressions`).
- [x] T060 [US4] (Media) After T058, T059, T025: render the `character` node (reference, pose, expression, position, size) and draw it in all four styles' reference fixtures in `Sources/StudioMedia/SceneRenderer.swift` and `Tests/StudioMediaTests/Fixtures/Scenes/` (FR-016; `character`).
- [x] T061 [US4] (Providers) After T055: implement `characterPropose` over the text runner and append it to `contracts/authoring-and-critic.md` in `Sources/StudioProviders/SceneAuthoring.swift` (FR-015).
- [x] T062 [US4] (App) After T056, T061: implement character propose, review and approve in the series view with EN and VI strings in `Sources/CamStudio/CharacterCanonView.swift` and `Sources/CamStudio/SeriesView.swift` (FR-015, FR-021).
- [x] T063 [US4] (App) Join: after T060 and T062, run T054, T055, T056 and the two-episode check (SC-008). Record the run in `specs/002-scene-dsl/evidence/join-us4.md`.

**Checkpoint**: Fixed traits identical across episodes; no trait override possible from a scene; provenance recorded.

## Phase 7: User Story 5 - Change one shot, leave the rest (Priority: P5)

**Goal**: Scoped edits and package compatibility for scene shots. **Independent Test**: Regenerate one scene shot in a four-shot mixed cut; every other accepted media file is byte-identical; a package without scenes opens as before; a scene package is refused unmodified by the pre-002 reader.

- [x] T064 [P] [US5] (Core) After T017: add scene-shot scoped-edit tests (only the target shot invalidated, stale base refused) in `Tests/StudioCoreTests/SceneScopedEditTests.swift` (FR-018).
- [x] T065 [P] [US5] (Media) After T029: add selective-render tests that only the changed scene shot's media is rewritten and others stay byte-identical in `Tests/StudioMediaTests/SceneSelectiveRenderTests.swift` (FR-018, SC-009).
- [x] T066 [P] [US5] (App) After T006: add package tests: pre-002 package opens and exports unchanged, scene package round-trips offline after a move, pre-002 reader fixture refuses it unmodified (using the R-08 outcome) in `Tests/CamStudioTests/ScenePackageCompatTests.swift` (FR-019, FR-020).
- [x] T067 [US5] (Core) After T064: extend the scoped-edit model for scene shots in `Sources/StudioCore/ScopedEdit.swift` (FR-018).
- [x] T068 [US5] (Media) After T065, T067: extend selective rendering for scene shots in `Sources/StudioMedia/SelectiveRender.swift` (FR-018).
- [x] T069 [US5] (App) After T066, T067: add the scene shot to the edit sheet scope preview and a clear refusal message for packages this version cannot read in `Sources/CamStudio/PromptEditView.swift` and `Sources/CamStudio/ProjectPackageIO.swift` (FR-018, FR-020).
- [x] T070 [US5] (App) Join: after T068 and T069, run T064, T065, T066 and the four-shot mixed-cut byte-identity check (SC-009). Record the run in `specs/002-scene-dsl/evidence/join-us5.md`.

**Checkpoint**: Mixed cut edits touch only the target; compatibility cases pass.

## Phase 8: Live Style Trials, Polish and Release

The live trials use 20 prompts per style, so the 95% gate (19 of 20) is meaningful. Each trial run is a user-approved live action: show the total call count first (at most 20 x 3 = 60 calls per style and route), run one at a time (one live cloud attempt app-wide), never retry an uncertain outcome. A style ships on a route only if first-try valid is at least 16 of 20 (80%) and valid within the 3-call cap is at least 19 of 20 (95%).

- [x] T071 [P] (App) Write the committed prompt sets, 20 prompts each for pixel and flat, varied subjects and edge briefs, in `scripts/scene-trial/prompts/pixel.txt` and `scripts/scene-trial/prompts/flat.txt` (OD-3, SC-006).
- [x] T072 [P] (App) Write the committed prompt sets, 20 prompts each for motion and review (including EN and VI product facts), in `scripts/scene-trial/prompts/motion.txt` and `scripts/scene-trial/prompts/review.txt` (OD-3, SC-006).
- [x] T073 (App) After T051: implement `scripts/scene-trial.sh` that shows the total call count, requires approval, runs prompts one at a time through the app's provider path, applies the same repair rules and writes per-prompt results and totals to `specs/002-scene-dsl/evidence/<style>-<route>.json` (OD-3, R-10).
- [x] T074 (App) After T073, T032: implement the aggregator that computes the first-try and within-cap counts, writes the shipped `StyleRelease` record, with tests that 16/20 and 19/20 pass and 15/20 or 18/20 fail, in `scripts/scene-trial-summary.sh` and `Tests/CamStudioTests/SceneStyleReleaseTests.swift` (OD-3; `StyleRelease.released`).
- [ ] T075 (App) LIVE, user-approved, after T074, T071, T053: run the pixel trial on the claude route; record evidence in `specs/002-scene-dsl/evidence/pixel-claude.json` and the decision in `evidence/pixel-claude.md` (SC-006). Skip with a recorded reason if the route is not qualified.
- [ ] T076 (App) LIVE, user-approved, after T075: run the pixel trial on the codex route if qualified and enabled; record evidence in `specs/002-scene-dsl/evidence/pixel-codex.json` and the decision in `evidence/pixel-codex.md` (SC-006).
- [ ] T077 (App) LIVE, user-approved, after T076, T071, T063: run the flat trial on the claude route including a character-using subset; record evidence in `specs/002-scene-dsl/evidence/flat-claude.json` and the decision in `evidence/flat-claude.md` (SC-006).
- [ ] T078 (App) LIVE, user-approved, after T077: run the flat trial on the codex route if qualified; record evidence in `specs/002-scene-dsl/evidence/flat-codex.json` and the decision in `evidence/flat-codex.md` (SC-006).
- [ ] T079 (App) LIVE, user-approved, after T078, T072: run the motion trial on the claude route; record evidence in `specs/002-scene-dsl/evidence/motion-claude.json` and the decision in `evidence/motion-claude.md` (SC-006).
- [ ] T080 (App) LIVE, user-approved, after T079: run the motion trial on the codex route if qualified; record evidence in `specs/002-scene-dsl/evidence/motion-codex.json` and the decision in `evidence/motion-codex.md` (SC-006).
- [ ] T081 (App) LIVE, user-approved, after T080, T072: run the review trial on the claude route; record evidence in `specs/002-scene-dsl/evidence/review-claude.json` and the decision in `evidence/review-claude.md` (SC-006).
- [ ] T082 (App) LIVE, user-approved, after T081: run the review trial on the codex route if qualified; record evidence in `specs/002-scene-dsl/evidence/review-codex.json` and the decision in `evidence/review-codex.md` (SC-006).
- [x] T083 [P] (Media) After T070: record per style on the target Mac the frame draw time (median and worst), 5 s shot export time and peak memory in `specs/002-scene-dsl/evidence/measurements.md`; mark unmeasured items unverified (SC-004, SC-005).
- [x] T084 (App) After T070: run the native QA flow (add scene shot, preview, accept, regenerate one, approve a character, decline approval, force a failure) in EN and VI, Light and Dark, keyboard and VoiceOver, small and large windows; record results and gaps in `specs/002-scene-dsl/evidence/ui-qa.md` (SC-011). (Full matrix/keyboard/AX passed on main `8d9ee4d`; D3 no-change re-accept fixed in follow-up with pane regression test; spoken VoiceOver remains an owner manual check, not claimed passed.)
- [x] T085 (App) After T074, T057: extend release checks so a build fails when a shipped style lacks a passing release record, when any shipped asset lacks recorded provenance, or when a third-party art pack is present, in `scripts/release.sh` (OD-1, OD-3, FR-017).
- [x] T086 [P] (App) Document the scene feature, call cap and style availability for users in `README.md` (FR-011, OD-2).
- [ ] T087 (App) Join: after every task above, run all [quickstart](quickstart.md) sections, list the styles that ship and any held back with their trial numbers, and list anything unverified in `specs/002-scene-dsl/evidence/final.md` (SC-001 to SC-011).

## Dependencies and Execution Order

- **Phase 1 first.** T001, T003, T005, T006 start together; T002 follows T001; T004 follows T003. Outcomes feed: R-03 -> T015 and T041; R-04 -> T034 and T051; R-06 -> T027; R-08 -> T066.
- **Phase 2**: red tests (T007, T008, T009, T010, T011) together; then T012 and T013; then T014, T015, T016, T017, T018, T019 and Media T020.
- **Phases 3-7** need only Phase 2 and the named predecessors. Within a phase, lanes work in parallel on disjoint files, then the App join task closes the phase.
- **Join tasks** (App only): T037, T045, T053, T063, T070, T087. Other lanes report defects to the owning lane; nobody edits another lane's files.
- **Live trials** (T075-T082) run serially after their prerequisites because only one live cloud attempt may run at a time; each needs the user's approval of the shown call total.

## Parallel Examples

- Phase 2 red tests: T008, T009, T010, T011 (Core, one writer: serial inside the lane; parallel only with other lanes' `[P]` tasks such as T020).
- Phase 3: Media T025, T028, T027, Providers T030 and App T033 in parallel after their tests.
- Spikes: T001, T005, T006, T006 in different lanes at once.

## Implementation Strategy

### MVP First

Phases 1, 2 and 3: stored replies to a drawn, animated, exported scene shot in all four styles with the offline fixture provider. This is a milestone, not a release: no style ships before its trial record passes OD-3.

### Incremental Delivery

Add refusal and deadlines (US2), the critic loop (US3), characters (US4) and scoped edits and compatibility (US5), then measure, run native QA and run the live trials. Release only the styles whose records pass (16/20 first try, 19/20 within the cap); hold back the rest.

### Parallel Team Strategy

Four lanes: Core, Providers, Media, App + scripts. Land the Core values first; merge at the named join tasks.
