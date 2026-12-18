# Handoff — task_b3422f895a18

- Task: perf-audit item 9 (`specs/002-scene-dsl/evidence/perf-audit.md`) — unchanged package assets must be reused by `clonefile` instead of re-admitted and rewritten; keep atomic publish, reopen/scoped edits, deterministic archive behavior.
- Scope: `Sources/CamStudio/ProjectPackageIO.swift`, `Tests/CamStudioTests/PackageIOTests.swift`, `specs/002-scene-dsl/evidence/perf-audit.md`. Stay out of `SceneRenderer.swift`/`SceneEffects.swift`.

## Done

- Timed before fix on `abb19b1` with temporary release harness (50 WAV assets, 2 episodes, existing-package save + reopen, 5 repeats median): save 90.82 ms, reopen 40.88 ms.
- Implemented in `ProjectPackageIO.swift`: metadata-only old package read (scan/layout/metadata validation, no media read/admit); unchanged assets (same `Asset` record and digest in previous package) cloned with `clonefile` (copyfile data fallback on EXDEV/ENOTSUP); only new/changed assets run `validateMedia` and bytes write; conflict check reads `manifestCoordinated` token; staging + `renamex_np` atomic publish unchanged; added internal `onAssetWrite` test hook.
- Added tests in `PackageIOTests.swift`: `secondSaveWithNoChangesWritesNoAssets` (expects 0 writes, reopen equality) and `assetFailureMidSaveLeavesOldPackageIntact` (hook throws mid asset write, old manifest/media intact, no partial sibling).
- Timed after fix with same harness (release, load 20-30): save median 38.66 ms, reopen median 62.94 ms (second repeat save 34.81 ms, reopen 50.57 ms; host noise noted). Appended both results to perf-audit.md; temporary harness deleted.
- `swift test --filter PackageIOTests` passed 16 tests in 1 suite; `swift test --filter "PackageIOTests|PromptEditTests"` passed earlier 19 tests/2 suites.

## Next

1. Run full `swift build` and full `swift test` in foreground.
2. Rebase latest `origin/main`; remove `HANDOFF.md`; amend/keep single Conventional Commit; push `HEAD:main`.
3. Send one `worker_done` for task `task_b3422f895a18`, dispatch `ctx_933299815b6e`, with before/after times in two lines.

## Decisions / open

- Reused asset = same digest + equal `Asset` record in old package metadata; changed metadata/digest goes through normal admission and write.
- `clonefile` chosen over hardlink because hardlinks leave `st_nlink == 2` until old staging cleanup, which could make the published package fail reopen after a crash (scan requires `nlink == 1`).
- No live provider calls used.
