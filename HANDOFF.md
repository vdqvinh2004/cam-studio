# HANDOFF — cs-003-T011

- Task: T011 [P] [US1] (Project) After T007 and T008, implement shared strict candidate validation and lint context in `Sources/StudioProject/SceneCandidate.swift`; reuse `SceneValidator`, `SceneSchema` and `SceneLint`. Exercise the hostile-input corpus, exact reference binding, advisory lint and draft/export rights separation in `Tests/StudioProjectTests/SceneCandidateTests.swift` (FR-003, FR-004, FR-010, SC-002; `data-model.md`: `SceneCandidate.bytes`, `SceneCandidate.sceneDigest`, `SceneCandidate.validation`).
- Spec lines followed: `specs/003-agent-cli-scenes/tasks.md` T011, `contracts/cli.md` strict input/validate/lint, `data-model.md` candidate, constitution 2.2.0.
- Done so far (WIP):
  - Wrote `Tests/StudioProjectTests/SceneCandidateTests.swift` first (red compile/failure), then added `Sources/StudioProject/SceneCandidate.swift` with `SceneCandidate` (`scene`, canonical `bytes`, `sceneDigest`, passing draft `validation`, `Failure(report:)`, strict `validate(_:context:)` / `validate(_:in:)`, advisory `findings(with:)` / `findings(in:)`) plus `SceneProjectContext.lintInput`.
  - Reused `SceneSchema.maxReplyBytes` (128 KiB raw cap before parsing), `SceneV1.decode` + `SceneValidator` draft report, `SceneCost` admission (`costOverBudget` path `$`), `SceneLint` with selected saved slots/product name/admitted photo metadata; export rights remain separate.
  - Exposed `SceneProjectContext.photos` from `private` to `package` for lint image metadata.
  - `swift test --filter StudioProjectTests` passed (17 tests, 3 suites).
- Next step: run foreground `swift build` and full `swift test`, tick T011 in `specs/003-agent-cli-scenes/tasks.md`, remove this HANDOFF, fetch/rebase `origin/main`, push to `main`.
- Decisions: `SceneCandidate.bytes` is Core canonical bytes of the decoded scene (one stable identity for digest/broker); candidate validation adds cost refusal after a passing draft report; `SceneCandidate.Failure.report` carries Core issues for CLI sanitization adaptation in T012.
- Live provider calls used: 0.
