# HANDOFF — T034, T032 (App lane)

## Task IDs and spec lines
- T034 (App): scene approval sheet in `Sources/CamStudio/SceneApprovalSheet.swift` (FR-011, OD-2, SC-010; Constitution 2.1.0 II(b); R-04 consent wording).
- T032 (App): shipped style-release record reader in `Sources/CamStudio/SceneStyleRelease.swift` and `Tests/CamStudioTests/SceneStyleReleaseTests.swift` (OD-3, FR-002).

## Done
- `SceneApprovalSheet.swift`: `SceneApprovalInputs` (canonical SHA-256 fingerprint), `SceneApprovalRequest`, `SceneApprovalBatch` (cap 3 = 1 draft + max 2 follow-ups; claimCall refuses/closes on route or vendor or data change and refuses past cap), and `SceneApprovalSheet` shows route, cap 3, follow-up possibility, exact data sent, no attachments, subscription-only notice; decline calls only `onDecline` and returns no batch.
- `SceneStyleRelease.swift`: `StyleRelease` with style, route, prompts, firstTryValid, afterFollowUpsValid, promptSetDigest, released; OD-3 gate >=80% first try AND >=95% after follow-ups, min 10 prompts; shipped claim cannot bypass failing counts; reader for `StyleReleases.json` (array or one object) in `Bundle.module`, missing/malformed hides all styles; `StyleRelease.$override` TaskLocal is the test-only override.
- `SceneStyleReleaseTests.swift`: 8 tests covering 16/20 + 19/20 pass, 15/20 fail, 18/20 fail, <10 prompts fail, bogus shipped claim rejected, array/single/missing/malformed loading, route filtering, test override.
- Ticked T032 and T034 in `specs/002-scene-dsl/tasks.md`.

## Next step
- None for these IDs. `swift build` passed; focused `swift test --filter SceneStyleReleaseTests` passed (8/8). Still to run before final push: full foreground `swift test`.
- T036 must add EN/VI translations for the `studioText` keys in `SceneApprovalSheet.swift` (`Sources/CamStudio/Resources/Localizable.xcstrings` not touched here to avoid concurrent writer conflict).
- T035 can build `SceneApprovalRequest`, show `SceneApprovalSheet`, keep the `SceneApprovalBatch`, and call `claimCall` before each of the at most 3 calls.
- T074 writes `StyleReleases.json` (array of `StyleRelease` records) as a bundled resource; T032 reader loads it from `Bundle.module`.

## Decisions / open questions
- Style type is nested `StyleRelease.Style` (pixel/flat/motion/review) in App to avoid colliding with Core's future style type.
- Record resource name: `StyleReleases.json`; Package.swift resource addition belongs to T074/App integration (not edited here per file scope).
- No live provider calls used (cap untouched).

## WIP commit
- pending checkpoint commit
