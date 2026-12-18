# HANDOFF — T024, T040 (App scene flow and failure-state tests)

## Task IDs and spec lines
- T024 (App): fixture-provider flow test in `Tests/CamStudioTests/SceneShotFlowTests.swift` (FR-001, FR-002, FR-010, SC-001).
- T040 (App): failure-state tests in `Tests/CamStudioTests/SceneFailureStateTests.swift` (FR-014, SC-009).

## Done
- `SceneShotFlowTests.swift`: enabled tests load the four Core reference scenes, run approval -> stored-reply draft decode -> candidate -> accept for both EN and VI, check cap 3 with 2 follow-ups and canonical digest, and check another route/vendor, new data and cancelled batches are refused. Disabled with reasons: T014 (SceneValidator), T029 (scene renderer/export dispatch), T035 (ReviewSession/ReviewWorkspace generation and commit; also notes T017).
- `SceneFailureStateTests.swift`: enabled tests cover refused candidate (`validationFailed`) and failed `SceneAttempt` leaving prior accepted render digest/media/cut unchanged plus product-card fallback frame rendering (1080x1920), and stale/late candidate dropping (`discardStale`, `staleBase`) with document unchanged. Disabled with reasons: T014 (validator refusal), T029 (scene renderer, also T017), T035 (app wiring, also T017), T044 (SceneShotView failure state and EN/VI reason strings).
- Ticked T024 and T040 in `specs/002-scene-dsl/tasks.md`.

## Verification / next
- Focused `swift test --filter "SceneShotFlowTests|SceneFailureStateTests"`: 11 tests passed (4 disabled with reasons).
- Next: full foreground `swift build` + `swift test`, remove HANDOFF, rebase origin/main, push HEAD:main, worker_done.
- Only the two test files, tasks.md and HANDOFF were touched. No live provider calls.

## WIP commit
- pending checkpoint commit
