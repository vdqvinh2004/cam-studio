# T015 — Agent scene acceptance tests

Task ID: `task_bc2c5b7266e4` (spec 003, T015).

Spec lines: tasks.md T015; FR-006–FR-008, FR-011, SC-003–SC-005; confirmation contract; data-model `AcceptanceResult`.

## Done

- Added `Tests/CamStudioTests/AgentSceneAcceptanceTests.swift`: synthetic two-episode package with 2-frame target shot; covers scoped identity (one revision, only target shot/episode, preserved media, mismatched shot refusal), no-op outcome/head/epoch/media, reused stored shot-render asset on acceptance commit, stale/dirty base refusal preserving unsaved local edit and disk, busy provider/active acceptance refusal, cancellation before apply with held commit (document, disk and leases), Undo/Redo history, and saved `SceneProjectContext` before/after normal app save plus unchanged other episode.
- Ticked T015 in `specs/003-agent-cli-scenes/tasks.md`.
- Used existing app acceptance/save path; added no writer and changed no production code.

## Next step

Run foreground `swift build` and full `swift test`, remove this file, rebase on `origin/main`, push `HEAD:main`.

## Decisions / open questions

- Reused media is tested by committing an already stored identical shot-render asset after Undo; a fresh re-render through AVFoundation produced a different byte digest in this environment, so asserting deterministic movie bytes would be a false product requirement.
- Focused `AgentSceneAcceptanceTests` passed (8 tests). Full suite not yet run.

## Live provider calls

None.
