# US2 join run (T045)

Date: 2026-12-18 (UTC)
Baseline: `acbedc1` (`feat(media): enforce scene deadline cost gate and cooperative watchdog (T041)`)
Scope: run T040 (App failure-state tests), T008 (Core validator over the refusal corpus) and T038
(Media deadline tests); confirm SC-002 (whole refusal corpus refused with a readable reason, 0 draws,
previous accepted shot unchanged) and SC-003 (no slow or bad reply takes the app out of responsiveness).

## Commands and results

All commands ran in the foreground in this worktree.

| Check | Command | Result |
|---|---|---|
| T040 failure states | `swift test --filter SceneFailureState` | exit 0; 6 tests in 1 suite passed (4 active, 2 disabled/skipped; see defects) |
| T008 validator corpus | `swift test --filter SceneValidator` | exit 0; 7 tests in 2 suites passed; 30 corpus refusal cases + 3 export cases + 4 reference cases passed |
| T038 deadline | `swift test --filter SceneDeadline` | exit 0; 7 tests in 2 suites passed |
| Full build | `swift build` | exit 0; build complete |
| Full tests | `swift test` | exit 0; every test target passed (no failures recorded) |

After rebasing onto `dcd735f` (upstream App/Provider/Media work landed during the join), the same three
filters and the full `swift build` + `swift test` were re-run in the foreground and exited 0.

## SC-002 confirmation

- The refusal corpus has 30 JSON files (`Tests/StudioCoreTests/Fixtures/Scenes/corpus`). T008 parameterized
  `corpusRefused` over all 30 draft manifest entries; each was refused with the listed closed reason and
  path (for example `unknownKey` at `shadow`, `unsupportedVersion` at `version`, `tooManyNodes` at `nodes`,
  `badKeyframe` at `nodes[0].anim[0].keys[0]`). Zero corpus files pass draft validation, so none reaches
  candidate construction or a draw call.
- T040's active refusal tests confirm a failed/refused report cannot become a candidate (`Candidate.Failure.validationFailed`),
  the `Candidate.Store` stays empty, and the accepted package keeps the exact prior shot `renderAssetDigest`
  and media bytes; the product-card fallback shot still prepares and renders at 1080x1920.
- T040's active stale test confirms a candidate built on the old head is discarded and cannot replace the
  accepted cut; its media bytes and active episode remain unchanged.
- T038's pre-draw cost gate test runs four over-budget legal fixtures (D/F/H/L plus combined effects); each
  returns `costOverBudget` before the draw closure runs, with the draw counter at `0`. Its late-result test
  confirms a result discarded after the deadline never commits over the accepted digest (`"previous"`).
- Limit found in the joined App path: see out-of-lane defects below; the active tests cover the validator,
  candidate and deadline layers, while two T040 placeholder tests remain disabled and `SceneShotModel` still
  has the review-2 refusal-publication path. Those are reported for the App lane, not edited here.

## SC-003 confirmation

- T038's slow-node test blocks an uninterruptible node for 2.5 s and expects `deadlineExceeded(node: "slow")`
  between 900 ms and 2 s; it passed (test duration 1.2 s).
- T038's main-thread probe sampled at least 5 times during four node draws, with maximum gap under 400 ms;
  it passed (test duration 1.0 s).
- T038's over-budget fixtures returned before drawing and the late-result test completed after the deadline
  without replacing the accepted picture. Policy assertions matched R-03: 64-command path cap, 250/400 ms
  gate, 1.5 safety factor, 1/2/90 s allowances, no helper process.

## Out-of-lane defects (reported, not edited)

1. **App tests T040 / T035 have stale or missing coverage.**
   `Tests/CamStudioTests/SceneFailureStateTests.swift:130` still disables
   `failedSceneKeepsPriorAcceptedScenePicture` with a stale `T029 pending` reason even though T029 is on main,
   and its body is only an `Issue.record` placeholder. `SceneFailureStateTests.swift:135` disables
   `lateSceneResultFromReviewSessionIsDropped` pending T035 (still unchecked in `tasks.md`), and
   `SceneShotFlowTests.swift:221` is likewise a disabled T035 placeholder. Consequently the rendered scene
   prior-picture path and review-session late-result path are not exercised by T040 yet; the fallback test
   also only checks dimensions (review-2 finding 16).
2. **App pane can still publish a refused candidate (review-2 finding 3).**
   `Sources/CamStudio/SceneApprovalSheet.swift:148-171` computes a validation report and returns `true` for
   the matching operation even when that report is refused, only queuing a repair. In
   `Sources/CamStudio/SceneShotView.swift:294-305`, `present(draft)` is then called with whatever
   `draft.validation` the operation supplied; if it defaults to `.init()` (pass) and the reply decodes to the
   same scene, a context-invalid scene (for example a corpus `badReference` case) can become an acceptable
   candidate. Bind publication to the batch's local validation disposition, not just to operation matching.
3. **App stale acceptance remains (review-2 finding 2).**
   `Sources/CamStudio/SceneShotView.swift:258-266` `discardStale(acceptedHead:)` returns early when there is no
   candidate without revoking an in-flight ticket, and `SceneShotView.swift:528-532` invokes `onAccept` using
   `model.baseRevisionID` rather than the live document head. A held old-head reply can therefore publish a
   candidate through the pane; bind publication and Accept to the current accepted head/edit witness.

No Media or Core gap was found in the T008/T038 runs; no Media fix was required.
