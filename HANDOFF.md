# HANDOFF: 002-scene-dsl T038

Task ID: T038 (Media deadline tests). Spec lines: `specs/002-scene-dsl/tasks.md` line 93; FR-005, FR-006,
SC-003; decision in `specs/002-scene-dsl/evidence/R-03-decision.md` (in-process cooperative cancel, pre-draw
cost gate, 64 path commands, 250 ms node, 400 ms frame, 90 s shot hard limit).

## Done
- `Tests/StudioMediaTests/SceneDeadlineTests.swift`:
  - active fixture checks (`Scene deadline fixtures (T038)`): legal worst scenes D/F/H/L stay within tightened
    caps (nodes, 64-command path, points, particles/size, effects) and cross the R-03 cost gate; 64-command
    full-canvas path is the legal boundary; 65-command fixture is over the cap.
  - red behaviour tests behind `#if SCENE_DEADLINE` with `.disabled("T041 pending: SceneDeadline not
    implemented (also needs T012/T015/T025)")`: policy numbers, slow node stops at allowance, `costOverBudget`
    refuses before drawing, late result never commits, main-thread responsiveness probe.
- Ticked T038 only in `specs/002-scene-dsl/tasks.md`.

## Decisions
- Red tests compile out with `SCENE_DEADLINE` and disabled traits, following the T008 pattern
  (`SCENE_VALIDATOR` in `Tests/StudioCoreTests/SceneValidatorTests.swift`), because `SceneV1`, `SceneCost`,
  `SceneDeadline` and `SceneRenderer` do not exist yet (T012/T015/T025/T041).
- Expected `SceneDeadline` seam for T041 (inside the gated block; adjust spelling to T012/T041 types if
  needed): `SceneDeadline.Policy.{pathCommandLimit,nodeEstimateMilliseconds,frameEstimateMilliseconds,
  frameEstimateSafetyFactor,allowances}`, `SceneDeadline.Issue.{costOverBudget,deadlineExceeded(node:),
  cancelled}`, `SceneDeadline.runFrame(scene:draw:)` with `Checkpoint.beginNode(_:)`; injected draw closure
  simulates an uninterruptible node so the caller must abandon the worker at the allowance.
- Per-shot hard limit encoded as 90 s (coordinator/R-03 open-issue recommendation), not the older 30 s text
  in the contract.

## Next
- Run `swift build` and full `swift test` in the foreground, remove HANDOFF.md, final commit, rebase onto
  origin/main, push HEAD:main, send worker_done.
- T041 worker: remove `SCENE_DEADLINE` flag and disabled traits, implement `SceneDeadline` to satisfy the
  gated tests, and keep the active fixture suite green.

## Live provider calls used
- 0 (offline tests only).
