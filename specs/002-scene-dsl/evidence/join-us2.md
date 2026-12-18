# US2 join run (T045)

Date: 2026-12-18 (UTC)

Initial baseline: `acbedc1` (`feat(media): enforce scene deadline cost gate and cooperative watchdog (T041)`).
Final tree rerun: `b9731cb` (upstream App fix landed during the join) on `d1e3e78`.

Scope: run T040 (App failure-state tests), T008 (Core validator over the refusal corpus) and T038
(Media deadline tests); confirm SC-002 (whole refusal corpus refused with a readable reason, 0 draws,
previous accepted shot unchanged) and SC-003 (no slow or bad reply takes the app out of responsiveness).

## Commands and results

All commands ran in the foreground in this worktree. The final-tree rerun exited 0 for every command.

| Check | Command | Result |
|---|---|---|
| T040 failure states | `swift test --filter SceneFailureState` | exit 0; final tree: 5 tests in 1 suite passed (3 active, 2 disabled/skipped); initial baseline: 6 tests passed (4 active, 2 disabled) |
| T008 validator corpus | `swift test --filter SceneValidator` | exit 0; 7 tests in 2 suites passed; 30 corpus refusal cases + 3 export cases + 4 reference cases passed |
| T038 deadline | `swift test --filter SceneDeadline` | exit 0; 7 tests in 2 suites passed |
| Full build | `swift build` | exit 0; build complete |
| Full tests | `swift test` | exit 0; final tree target summaries: 63/5, 94/17, 86/8 and 95/17 tests/suites passed, no failures |

## SC-002 confirmation

- The refusal corpus has 30 JSON files (`Tests/StudioCoreTests/Fixtures/Scenes/corpus`). T008 parameterized
  `corpusRefused` over all 30 draft manifest entries; each was refused with the listed closed reason and
  path (for example `unknownKey` at `shadow`, `unsupportedVersion` at `version`, `tooManyNodes` at `nodes`,
  `badKeyframe` at `nodes[0].anim[0].keys[0]`). Zero corpus files pass draft validation, so none reaches
  candidate construction or a draw call.
- T040's active refusal tests confirm a failed/refused report cannot become a candidate
  (`Candidate.Failure.validationFailed`), the `Candidate.Store` stays empty, and the accepted package keeps
  the exact prior shot `renderAssetDigest` and media bytes; the product-card fallback shot still prepares and
  renders at 1080x1920.
- T040's active stale test confirms a candidate built on the old head is discarded and cannot replace the
  accepted cut; its media bytes and active episode remain unchanged.
- T038's pre-draw cost gate test runs four over-budget legal fixtures (D/F/H/L plus combined effects); each
  returns `costOverBudget` before the draw closure runs, with the draw counter at `0`. Its late-result test
  confirms a result discarded after the deadline never commits over the accepted digest (`"previous"`).
- Residual App gap at the final tree: the two T040 placeholder tests remain disabled (one with a stale
  `T029 pending` note even though T029 landed, one pending T035), so the rendered prior-scene path and the
  review-session late-result path are still not directly exercised by T040. This is reported for the App
  lane and was not edited here.

## SC-003 confirmation

- T038's slow-node test blocks an uninterruptible node for 2.5 s and expects `deadlineExceeded(node: "slow")`
  between 900 ms and 2 s; it passed (test duration ~1.0 s).
- T038's main-thread probe sampled at least 5 times during four node draws, with maximum gap under 400 ms;
  it passed (test duration ~1.0 s).
- T038's over-budget fixtures returned before drawing and the late-result test completed after the deadline
  without replacing the accepted picture. Policy assertions matched R-03: 64-command path cap, 250/400 ms
  gate, 1.5 safety factor, 1/2/90 s allowances, no helper process.

## Out-of-lane findings (reported, not edited)

1. **Residual App test gap:** `Tests/CamStudioTests/SceneFailureStateTests.swift:215` and `:220` still
   disable `failedSceneKeepsPriorAcceptedScenePicture` (stale `T029 pending` reason, placeholder body) and
   `lateSceneResultFromReviewSessionIsDropped` (pending T035, still unchecked). `SceneShotFlowTests.swift`
   also still has the disabled T035 placeholder. T040 needs its rendered prior-scene and review-session
   late-result paths implemented when T035 lands.
2. **Resolved upstream during the join:** at initial baseline `acbedc1`, review-2 findings 2, 3 and 16 were
   present in the App pane (`SceneShotModel.completeCall` could publish a context-invalid reply when the
   draft validation defaulted to pass, `discardStale` did not revoke an in-flight ticket/Accept used the
   stored base head, and the failure tests were disconnected from the rendered path). Upstream commit
   `b9731cb` (`fix(app): bind scene pane approvals and reuse media motion (review-2 findings 2, 3, 8, 12,
   16)`) landed these App fixes while the join was running; the final tree rerun above includes that fix.
   No App, Core or Providers files were edited by this join.

No Media or Core gap was found in the T008/T038 runs; no Media fix was required.
