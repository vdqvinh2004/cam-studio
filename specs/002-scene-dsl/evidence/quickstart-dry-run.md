# T087 quickstart dry run

2026-12-19 (+07:00), Apple M5 (`Mac17,3`, 16 GiB), arm64, macOS 27.0.1 (`26A434`), macOS SDK 27.2, Swift 6.4.2. Work started at `cf4c93e`; the dry run ran on the `19d5000` tree, then after rebasing onto the review-6 fixes the foreground `swift build`, full `swift test` and all quickstart filters were rerun on the `8ef33ba` tree with this task's two fixes. CamKit `0.10.0` / `ed620057d267f8927200fc60a059e72e2a4628d3`. No live provider calls, app installation, or release publishing. All packages and synthetic trial output were disposable; nothing was written to the shipping style catalog.

**Verdict counts:** Scene DSL 4 sections: 2 passed, 1 failed, 1 needs live call. Foundation 11 checks: 7 passed, 3 failed (blocked), 1 needs live call.

**Counting:** one verdict per numbered Scene DSL section and per Foundation row. `Failed` includes a required check blocked by missing inputs or isolation; it does not imply an app defect. The completion headings are release gates, not additional test runs. An automated pass does not cover any separately listed manual or live check.

## Scene DSL (002)

| Section | Verdict | Dry-run result |
|---|---|---|
| 1. Offline proof | **Passed** | All ten fixture filters selected tests and passed. The historical reader was exercised separately, as it cannot run in the current target. |
| 2. Target Mac measurements | **Passed** | T083 frame/export drivers, `SceneEffectsTests`, the deadline/cost filter and the fixed `scripts/scene-dsl/tests/calibration/run.sh --stress-only` driver passed. The stress driver exits 0, matches every R-03-calibration.md estimate and gate decision, and its confirmation run measured all worst draws inside the documented 1.5× margin. Detail below. |
| 3. Native UI | **Failed (blocked)** | Cua `list_apps` reported `running: true` for bundle `com.camstudio.CamStudio` launched from a different Orca worktree (`/Users/vinhvu/orca/workspaces/cam-studio/cs-ax/.build/app/CamStudio.app`, pid 30629); no dedicated clean profile was available. Stopped before launch; no action targeted that process. On `19d5000`, the build and both real AX-tree regression cases (approved and refused fake replies) passed, and both AX cases still pass in the final full suite; the staged-app journey, spoken VoiceOver, keyboard, appearance/language and window-size matrix were not rerun here. The prior D1 crash and successful separate retest are in [T084 UI QA](ui-qa.md#d1-fix-retest). |
| 4. Live style trials | **Needs live call** | Exercised `scripts/scene-trial.sh pixel codex` offline using `CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD` and a scratch output path. The fixed successful reply produced `prompts=20 firstTryValid=20 withinCapValid=20 calls=20 stopped=none`, all fake; the decline fixture checks that zero children launch. No creative claim or release can use those numbers. The release checker held pixel, flat, motion and review (no passing `StyleRelease` records). Requalify Claude for the new digest before any separately approved live trial. |

## Foundation (001)

| Section/check | Verdict | Dry-run result |
|---|---|---|
| Prerequisites, build and staging | **Passed** | Spec Kit prerequisite JSON resolved spec 001; `swift package resolve`, foreground `swift build`, foreground `swift test`, ad-hoc `scripts/build-app.sh` and both repeated CamKit checks succeeded. The staged bundle was 0.1.0, `CamAppKind=document`, arm64, min macOS 27.0, SDK 27.2 (`vtool`). The final full run reported 447 tests across 59 suites, including existing opt-in skips. |
| Verify-only release archive | **Passed** | The clean checkout first stopped with `RELEASE_FAIL: missing /Users/vinhvu/orca/workspaces/cam-studio/cs-tf/build/music-pack/camstudio-fluidr3-gm-subset-0-32-48-73.tar.gz (build it first)`. Retried with private copies of the already-pinned full/subset packs and signed helper (`MUSIC_PACK_OUT`, `VOICE_RUNTIME_OUT`, `UV_OFFLINE=1`): exit 0, `RELEASE: verified; nothing published`. ZIP and DMG staged; CamKit checks passed before/after ZIP extraction. Synthetic scene release checks and all five release-trust refusal checks also passed with their required inputs. The app itself was ad-hoc; no replacement or restart verified. |
| US1 / SC-001–002: fixture plan/export | **Passed** | 9 reported tests. Plan/save/reopen, native preview, both MP4/SRT pairs, cancellation and safety rejection passed. Both 30 s movies were 1080×1920 at 30 fps; decoded AAC EN: −22.9997 LUFS / −22.0443 dBTP / 439 Hz, VI: −22.9993 LUFS / −22.1066 dBTP / 659 Hz. The distinct tones verify edition selection, not spoken words. |
| US2 / SC-003: scoped edits | **Passed** | 40 reported tests on the final tree (36 at `19d5000` plus four added PackageIO save-cancellation/volume cases): grade/narrator scope, undo/redo, save/reopen, stale and cancelled delivery. |
| US3 / SC-004: canon and reopen | **Passed** | 43 reported tests on the final tree (39 at `19d5000` plus four added PackageIO save-cancellation/volume cases): typed canon/episode-two flow, portable reopen and preservation of earlier accepted data, plus package refusal fixtures. |
| US4 / SC-005–007: provider/update guard fixtures | **Passed** | 95 reported tests plus the 6-test standalone update filter: fake-child admission and uncertainty, settings/consent, mock clock, refusal and trust checks. Not proof of a real same-signer update. |
| Resource proof / SC-008 | **Passed** | `sh scripts/measure-fixture.sh` exit 0 on the 16 GiB M5 build: cold/warm app stage, fixture timing/realtime factor and peak RSS are recorded below. The RSS readings are test-runner/child readings, not a simultaneous production GUI process-tree measurement. |
| Native Mac QA | **Failed (blocked)** | Same Cua preflight (`running: true` for another worktree's bundle, `/Users/vinhvu/orca/workspaces/cam-studio/cs-ax/.build/app/CamStudio.app`) and no isolated Mac profile. No staged-app launch, first-run interaction, keyboard/VoiceOver, multiple-window/appearance matrix or native playback claimed. [T048](../../001-camstudio-foundation/evidence/T048/README.md) is earlier evidence, not this run. |
| Real-provider terms/authorization and route qualification | **Needs live call** | Only injected settings/authorization and fake-child fixtures. No text/still route was qualified or called. |
| VieNeu activation and human EN/VI playback | **Failed (blocked)** | Signed helper archive verified offline, not the separately delivered weight pack, real inference/activation, or bilingual listener proof. The default fixture exports synthetic tones; no approved speech/listeners were available for this run. Keep the optional voice route unqualified. |
| Same-signer update, restart and rollback | **Failed (blocked)** | The update fixture exercises the intentional `installationNotQualified` gate and refusal paths. A real signed replacement was not attempted. The ad-hoc bundle is rejected by the release probe with `RELEASE_FAIL: extracted app must be signed by the Cam Group release certificate (not ad-hoc)`. A pinned same-signer candidate and isolated install/rollback run are still needed. |

## Detailed command results

All documented filters ran with the live opt-ins unset; the reported counts are the test runner's counts,
which may include an explicitly skipped case. These runs do not add to the full-suite count.

| Scene DSL filter (see quickstart for commands) | Tests reported | Result |
|---|---:|---|
| Validator/schema/fixture corpus | 15 | Passed |
| Structural caps and render cost | 5 | Passed |
| Reference hashes and EN/VI text | 7 | Passed |
| Repeat and byte stability | 4 | Passed |
| Deadline | 10 | Passed |
| Motion | 8 | Passed |
| Character rig and canon | 20 | Passed |
| Scoped edit, failure and follow-up | 16 | Passed; the stale placeholder skip was deleted |
| Current package compatibility | 5 | Passed, including pre-pairing reopen/resave, new-reader reopen/export and moved scene round-trip. The pre-002-only case is skipped on current source (`T017 adds ShotVisual.Template.scene; this fixture covers the pre-002 reader only`). |
| Provider and trial fake children | 26 | Passed, including one skipped direct harness test that was exercised separately through `scripts/scene-trial.sh` |
| Effects and default/software-option equality | 6 | Passed, including byte equality of all shippable effects in the fixture. This does not prove CPU-only behavior. |
| Scene UI controller and native AX contract | 34 | Passed, including two actual AX-tree reads against the test host, not the staged app. |

The separate R-08 replay used a scratch export of `f34609a` (CamKit 0.9.0). Its `ReviewFixture` first
reopened normally. A scratch-only test replaced `productCard` with `scene` in two episode files, then the old
`ProjectPackageIO.read` refused with `shots.Index 0.visual.template: Cannot initialize Template from invalid String value scene`.
The post-refusal package-file byte snapshot was identical. No test or source file was changed in the worktree.

## Defects fixed

1. **Removed stale inert skip:** deleted `failedSceneKeepsPriorAcceptedScenePicture` from
   `Tests/CamStudioTests/SceneFailureStateTests.swift`. The active
   `refusedOrFailedSceneKeepsAcceptedPictureAndProductCardFallback` covers the prior accepted picture and
   product-card fallback. The full run has no remaining `T029 pending` skip; Scoped edit reports 16 and
   Scene UI controller reports 34 tests.
2. **Updated calibration stress driver:** `prototypes/scene-dsl/tests/calibration/measure.swift` now
   passes the current `scene` and a `RenderCache` to `Raster`, lets `Raster.draw(node, at:index:)` own
   per-node camera/motion/opacity drawing, and calls the batch `SceneEffects.apply([effect], ...)` API.
   `sh prototypes/scene-dsl/tests/calibration/run.sh --stress-only` exits 0 on the final tree.

## Measurements

### Scene DSL (fresh T083 driver runs)

The six T083 drivers ran on the same host on the `19d5000` source tree (driver commits stamped `b36c495`),
before the final review-6 rebase onto `8ef33ba`; those later fixes are outside scene rendering. Host load
averages were 10.65–34.28 during the export runs, so timings are single contended runs. The earlier
[T083 record](measurements.md) remains the historical measurement at `acbedc1`.

| Style | Edition | Frame samples | Frame median (ms) | Frame worst (ms) | 5 s shot export (s) | Peak RSS (bytes) | Peak RSS (MiB) |
|---|---|---|---:|---:|---:|---:|---:|
| Pixel | EN | 10 repeats | 36.092 | 45.165 | 3.2512 | 144,457,728 | 137.8 |
| Flat | EN | 10 repeats | 48.267 | 53.957 | 2.2931 | 125,943,808 | 120.1 |
| Motion | EN | 150-frame sweep | 49.118 | 108.438 | 7.4266 | 365,215,744 | 348.3 |
| Review | EN | 10 repeats | 64.405 | 72.775 | 1.9070 | 138,641,408 | 132.2 |
| Review | VI | 10 repeats | 69.054 | 80.683 | 3.9810 | 128,876,544 | 122.9 |

- `swift test --filter SceneEffectsTests`: 6 reported tests passed, including byte equality of all shippable
  effects in the fixture with default and software-option Core Image contexts. This is not CPU-only proof.
- Deadline/cost fixture: 10 reported tests passed; the current 64-command cap and cost gate are exercised.
- Calibration stress: `sh prototypes/scene-dsl/tests/calibration/run.sh --stress-only` exits 0 on the
  final tree (14 clipped-prefix cases, base and five effect cases, GPU and software-option modes).
  Estimates and gate decisions match R-03-calibration.md exactly. The confirmation run at load averages
  9.70/7.93 measured worst draws at 0.35–0.68× the R-03 recorded values, inside the 1.5× margin; earlier
  runs under concurrent load 14–68 varied up to 3.6× as R-03 warns. Timings are not bounds.

| Stress case | New GPU / software worst (ms) | R-03 recorded GPU / software worst (ms) | Estimated frame with margin (ms) | Gate |
|---|---:|---:|---:|---|
| 1 dense stroked 64-command path | 24.12 / 23.80 | 63.34 / 37.90 | 313.66 | admit |
| 16 full-frame rects | 55.35 / 55.23 | 146.04 / 88.35 | 459.00 | refuse |
| 16 full-frame ellipses | 55.74 / 57.77 | 127.02 / 89.45 | 555.00 | refuse |
| Dense path mix (10) | 210.97 / 210.83 | 471.61 / 324.65 | 2,461.56 | refuse |
| 128 × 128 grid | 16.22 / 16.35 | 34.62 / 26.03 | 111.86 | admit |
| 2,000 particles at cap | 43.43 / 43.24 | 91.48 / 67.77 | 459.00; 256.00 per node | refuse |
| 16 full-frame gradients | 101.51 / 101.36 | 230.62 / 150.33 | 555.00 | refuse |
| 2 dense 256-vertex polygons | 101.36 / 104.18 | 287.74 / 152.90 | 430.20 | refuse |

### Foundation resource proof (SC-008)

`sh scripts/measure-fixture.sh` exit 0, source revision `9a50ac572410df29287ee36b972f715f48b42279`
(the `19d5000` tree plus docs-only branch commits, before the final review-6 rebase), on macOS 27.0.1 /
SDK 27.2 / Swift 6.4.2. Final build and full test passed on the `8ef33ba` tree with the two fixes
(447 tests across 59 suites); fixture coverage is unchanged.

- Resolved dependency inputs: `.build/checkouts` 356 KiB, `.build/repositories` 612 KiB.
- Bundle stage: cold `real 46.29` s, warm `real 6.02` s; staged bundle 15,116 KiB; local `.build` tree
  263,424 KiB; `.build` with test harness 433,732 KiB.
- Fixture `.camstudio` package: 24,969,090 bytes; cold stage 10.949 s, warm 0.123 s; fixture peak RSS
  104,562,688 bytes; export peak RSS 176,455,680 bytes; owned children peak RSS 0 bytes.
- EN fixture export: 6.735 s for 30.000 encoded seconds (4.455× realtime), 411,788 movie bytes, 147 caption bytes.
- VI fixture export: 7.481 s for 30.000 encoded seconds (4.010× realtime), 410,550 movie bytes, 149 caption bytes.
- These are local fixture measurements, not a simultaneous production GUI process-tree reading. Human
  playback/listening and live routes remain unverified as listed above.
