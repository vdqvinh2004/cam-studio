# Quickstart: validating Scene DSL

Run order: offline proof, measurements, native QA, then live trials. Run commands from the repository root.
In a shell with the live opt-ins unset, the tests below make no vendor calls or charges. Contracts:
[scene-schema](contracts/scene-schema.md),
[authoring](contracts/authoring-and-critic.md), [render](contracts/render-and-integration.md).

## 1. Offline proof (stored replies)

```sh
unset CAMSTUDIO_LIVE CAMSTUDIO_LIVE_PROVIDER CAMSTUDIO_LIVE_EVIDENCE CAMSTUDIO_LIVE_CODEX_STILL_EVIDENCE
unset CAMSTUDIO_RAW_RUN CAMSTUDIO_DUMP_LAUNCH CAMSTUDIO_SCENE_TRIAL_HARNESS
swift build
```

Reference scenes and the refusal corpus are in `Tests/StudioCoreTests/Fixtures/Scenes/`. Render pins and
bilingual text inputs are in `Tests/StudioMediaTests/Fixtures/Scenes/`. Provider tests use stored replies and
fake children, including the repair and trial paths. A filter that selects zero tests is not a pass.

| Check | Command | Expected |
|---|---|---|
| Validator corpus and schema | `swift test --filter 'SceneValidatorTests\|SceneSchemaTests\|SceneFixtureTests'` | Each bad reply is refused with its listed reason and path; all reference scenes pass |
| Limits and cost | `swift test --filter 'SceneDeadlineFixtureTests\|costOverBudgetRefusesBeforeDrawing\|calibratedCostModelPreservesR03Gate\|tightenedCapsLeave64CommandPathLegal'` | Over-cap and over-budget fixtures are refused before drawing |
| Renderer goldens | `swift test --filter 'fullReferenceGolden\|finalReferenceGoldenHashes\|referenceTextFits\|SceneTextTests'` | Reference PNG hashes match; EN and VI text fit |
| Determinism | `swift test --filter 'fullReferencesRepeat\|combinedDeterminism\|SceneRenderByteStabilityTests'` | Ten reference draws agree; shipping byte-stability checks pass |
| Deadline | `swift test --filter SceneDeadline` | A slow node or frame is refused within the test watchdog bounds |
| Motion | `swift test --filter SceneMotion` | Keyframes, easing and parallax match expected positions |
| Characters | `swift test --filter 'CharacterCanonFlowTests\|CharacterRigBehaviourTests\|SceneCharacterRendererTests'` | Repeat the approved rig over poses and expressions; episode two preserves approved traits and rejects unapproved changes |
| Scoped edit | `swift test --filter 'SceneScopedEditTests\|SceneSelectiveRenderTests\|SceneFailureStateTests\|Review4FollowUpTests'` | Only the target shot changes; stale, failed and cancelled work cannot publish |
| Compatibility | `swift test --filter ScenePackageCompatTests` | Pre-002 data opens/exports; scene packages round-trip after moving. Old reader refusal needs the archived reader in [R-08](evidence/R-08-compat.md); its test is skipped on current source |
| Provider fake | `swift test --filter 'SceneAuthoringTests\|SceneBudgetTests\|SceneReplyTests\|SceneTrialTests'` | One draft plus at most two follow-ups; cancellation, route loss and uncertainty block further calls; wrapper decline launches no child |

## 2. Measurements on the target Mac

Run the shipping render/export drivers in [T083 measurements](evidence/measurements.md#reproduction-scripts)
for frame median/worst, 5 s exports and per-process peak RSS. Run `swift test --filter SceneEffectsTests`
for effect equality with the default and software-option Core Image contexts; this is not CPU-only proof.
The deadline fixture exercises the current 64-command cap and cost gate. Run
`sh prototypes/scene-dsl/tests/calibration/run.sh --stress-only` for the separate fixed stress cases in
[R-03 calibration](evidence/R-03-calibration.md). Do not treat the fixture maximum as a bound for every legal
scene. Mark any measurement that did not run as unverified.

## 3. Native UI checks

Run `swift test --filter 'SceneShotEntryTests\|SceneShotFlowTests\|SceneCriticFlowTests\|SceneFailureStateTests\|CharacterCanonFlowTests\|SceneShotAccessibilityTreeTests\|AccessibilityTests'`
for offline controller and native AX tree regression checks. They do not launch the staged app or replace the desktop matrix.

On a clean, dedicated Mac profile use the [T084 native QA plan](evidence/T084/qa-plan.md), a disposable fixture
package, and an isolated QA host with fake provider replies. The shipping app does not expose test providers or
unreleased styles. Add a scene shot, preview, accept, regenerate one shot, approve a character, decline the
call-count approval, and force a failure. Check EN/VI × Light/Dark, keyboard, VoiceOver, and small/large windows.
Do not operate an existing app instance or reuse a shared profile. Compare against the
[T084 AX findings and retest](evidence/ui-qa.md) and record any blocked or unchecked interaction.

## 4. Live style trials (user-approved)

The `SceneTrialTests` filter above runs the fake-child trial and decline gate offline. That evidence must never
be used to ship a style.

For a live trial, qualify the exact route after any scene schema or prompt change. Only with user approval, run
`sh scripts/scene-trial.sh <pixel|flat|motion|review> <claude|codex>` and approve the displayed total. It writes
`evidence/<style>-<route>.json`. For the 20-prompt set, a release requires at least 16 first-try passes and 19
within-cap passes (OD-3). Verify the catalog and keep styles without passing live evidence hidden.

## Done when

All offline checks pass, measurements are recorded, UI checks are recorded, and each style to ship has passing
trial evidence. Anything skipped is listed as unverified.
