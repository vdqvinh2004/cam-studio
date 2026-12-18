# Quickstart: validating Scene DSL

Run order: offline proof first, measurements second, live trials last. Default tests make no vendor call,
download or charge. Contracts: [scene-schema](contracts/scene-schema.md),
[authoring](contracts/authoring-and-critic.md), [render](contracts/render-and-integration.md).

## 1. Offline proof (stored replies)

Prerequisites: a built workspace; fixtures under `Tests/StudioMediaTests/Fixtures/Scenes/` (reference scenes
for pixel, flat, motion, review adapted from `prototypes/scene-dsl/scenes/`; a bad-reply corpus of at least 20
cases; stored repair/critic replies).

| Check | Command (per lane) | Expected |
|---|---|---|
| Validator corpus | `swift test --filter SceneValidator` | Every bad reply refused with the listed reason and path; every reference scene passes |
| Limits and cost | `swift test --filter SceneLimits` | Over-cap and over-budget scenes refused before drawing |
| Renderer goldens | `swift test --filter SceneRenderer` | Each style matches its golden image; both EN and VI text fit |
| Determinism | `swift test --filter SceneDeterminism` | 10 draws of one scene are identical |
| Deadline | `swift test --filter SceneDeadline` | A scene engineered to be slow ends within the allowance and the test process stays responsive |
| Motion | `swift test --filter SceneMotion` | Keyframes, easing and parallax match expected positions at sampled t |
| Characters | `swift test --filter CharacterCanon` | Same traits in episode 2 over 3 poses x 3 expressions; unapproved or overridden trait refused |
| Scoped edit | `swift test --filter SceneScopedEdit` | Only the changed shot's media differs; failed/late/cancelled results change nothing |
| Compatibility | `swift test --filter SceneCompatibility` | Package without scenes opens as before; scene package refused unmodified by the pre-002 decoder |
| Provider fake | `swift test --filter SceneAuthoring` | 3-call cap enforced; no call after cancel, uncertain outcome or route loss; zero unapproved calls |

## 2. Measurements on the target Mac

Record per style: frame draw time (median, worst), 5 s shot export time, peak memory, worst legal node time
under the caps (R-03), GPU vs software effect equality (R-06). Mark anything not measured as unverified.

## 3. Native UI checks

Using the native QA flow: add a scene shot, preview, accept, regenerate one shot, approve a character, decline a
call-count approval, force a failure. Check EN/VI x Light/Dark, keyboard and VoiceOver, small and large windows.

## 4. Live style trials (user-approved)

For each style and each qualified route: review the call total shown by `scripts/scene-trial.sh`, approve, run.
Expected: `evidence/<style>-<route>.json` with first-try and within-cap counts. A style is released only if
first-try >= 80% and within-cap >= 95% (OD-3); otherwise the app hides it and the report says so.

## Done when

All offline checks pass, measurements are recorded, UI checks are recorded, and each style to ship has passing
trial evidence. Anything skipped is listed as unverified.
