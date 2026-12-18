# US1 join run (T037)

Date: 2026-12-18 (UTC)

Baseline and tested tree: `9f990e3` (`fix(providers): bind scene qualification digest to spec and parser revision`), which includes T035 (`e5ae69c`) and T036 (`c89a468`). Host: Apple Silicon (`arm64`), macOS. No live provider call was made; all fixture-provider paths use stored replies or the existing fake child/stub.

## Commands and results

All commands ran in the foreground from the repo root in this worktree.

| Check | Command | Result |
|---|---|---|
| T024 fixture flow | `swift test --filter SceneShotFlowTests` | exit 0; 6 tests in 1 suite passed after 73.022 s (includes parameterized 4-style draft/validation/candidate/accept and both-edition export cases, plus T035 fixture-provider document commit flow) |
| Full build | `swift build` | exit 0; build complete (0.58 s) |
| Full tests | `swift test` | exit 0; all targets passed: StudioProvidersTests 67 tests/5 suites, StudioMediaTests 97/17, StudioLoudnessTests 1/0, StudioCoreTests 86/8, CamStudioTests 109/22 |

## Checkpoint confirmation

- Offline fixture flow covers all four styles (`pixel`, `flat`, `motion`, `review`) and both language editions in T024; `SceneShotFlowTests` passes including the T035 scene-generation, validation, candidate and document-commit flow.
- Export contains the styled scene frames in both editions in T024's `exportedSceneContainsStyledFramesInBothEditions` case; the full suite's photo-motion and product-card output tests remain green without pixel changes.
- No App integration gap was found at this tree, so no App source file was edited for T037. No Core, Providers or Media defect was found; no other-lane fix was required.

## Residual note

`Tests/CamStudioTests/SceneFailureStateTests.swift` still contains the T040 placeholder `failedSceneKeepsPriorAcceptedScenePicture` disabled with a stale `T029 pending` note; it is a US2/T040 test placeholder, not an US1 fixture-flow failure (the active T040/T044 rendered failure tests pass in the full run). No live provider calls were used.
