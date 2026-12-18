# HANDOFF

Task: `task_3a14705d2b11` — review-6 finding 2 (High): export and accepted shot renders prepare scenes in draft mode, allowing `exportUse: .unknown` photos to reach published movies or `.cleared` shot renders. Use `.export` before producing export or accepted shot-render bytes; regression-test `ReviewExport` and `renderShot`.

## Done

- Read `AGENTS.md`, `specs/002-scene-dsl/evidence/review-6.md` finding 2, and relevant sources.
- Root cause: `SceneRenderer.validate` calls `SceneValidator.validate` without `mode:`, defaulting to `.draft`; production `ReviewExport.export` and `ReviewExport.renderShot` both flow through `PortraitMovie.FrameSource` -> `ShotRenderer.prepare` -> `SceneRenderer.Prepared` -> `SceneRenderer.validate`.
- Added regression tests in `Tests/StudioMediaTests/ReviewExportTests.swift`:
  - `exportRefusesScenePhotoWithoutExportRights` (production `ReviewExport.export`)
  - `shotRenderRefusesScenePhotoWithoutExportRights` (production `ReviewExport.renderShot`)
  - Fixture `unclearedSceneFixture()`: complete bilingual EN/VI editions with cleared narration/mix and a static scene image node referencing a valid admitted PNG with `exportUse: .unknown`.

## Next

- Baseline confirmed: both new tests failed before fix (`exportRefusesScenePhotoWithoutExportRights`: export published; `shotRenderRefusesScenePhotoWithoutExportRights`: renderShot succeeded).
- Applied `.export` mode in `SceneRenderer.validate` (one-line fix).
- Re-run new tests, then foreground `swift build` and full `swift test`.
- Verify golden PNG hashes unchanged.
- Append "Fixed in <sha>" under finding 2 in `specs/002-scene-dsl/evidence/review-6.md`.
- Commit, rebase on `origin/main`, push `HEAD:main`, delete HANDOFF.md.

## Decisions / open questions

- Fix at `SceneRenderer.validate` (the prepared raster check shared by both production entrypoints) rather than changing draft plan validation or per-caller checks.
- No live provider calls used: 0.
