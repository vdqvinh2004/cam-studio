# HANDOFF — T066 (App scene package compatibility tests)

## Task ID and spec lines
- T066 (App): package tests in `Tests/CamStudioTests/ScenePackageCompatTests.swift` (FR-019, FR-020; R-08 outcome).

## Done
- Added `pre002PackageOpensAndExportsUnchanged`: saves a pre-002 fixture package (format 1, productCard/photoMotion), reopens offline, compares all records/media, exports EN and verifies the package files are byte-identical before/after open and export.
- Added `pre002ReaderRefusesSceneTemplateFixtureWithoutWriting`: hand-edits the fixture episode templates to `scene` as in R-08, verifies the pre-002 reader throws a `DecodingError` at `template` mentioning `scene`, and every package byte is unchanged.
- Disabled the scene-template-dependent part with reason: `scenePackageRoundTripsOfflineAfterMove` needs T017 (`ShotVisual.Template.scene` and scene shot validation). Also the pre-002 reader test auto-disables with a T017 reason once `ShotVisual.Template(rawValue: "scene")` exists.
- Ticked T066 in `specs/002-scene-dsl/tasks.md`.

## Verification / next
- Focused `swift test --filter ScenePackageCompatTests`: 3 tests, 2 passed, 1 disabled (T017).
- Next: full foreground `swift build` + `swift test`, remove HANDOFF, fetch/rebase origin/main, push HEAD:main, worker_done.
- No production files edited. No live calls.

## WIP commit
- pending checkpoint commit
