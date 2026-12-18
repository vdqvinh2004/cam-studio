# HANDOFF — task_04ef03469b73 (review-7a finding 1)

Spec: review-7a finding 1 — CanonRevision.continuing(with:in:) / SeriesStore.startEpisodeTwo strict new-plan pairing for populated scene episodes; legacy reads/re-saves relaxed.

Done:
- Added regression `preplannedEpisodeTwoRejectsUnpairedSceneEditions` in Tests/CamStudioTests/CharacterCanonFlowTests.swift; verified it failed before the fix (startEpisodeTwo accepted fresh VI product-line UUID).
- Restored `requirePairedScriptLines: episode.hasSceneShot` in Sources/StudioCore/Canon.swift; filtered tests pass.

Next: foreground `swift build` and full `swift test`, append `Fixed in <sha>` under review-7a finding 1, delete HANDOFF, rebase origin/main, push HEAD:main.

Decisions: strict gate only in Canon.continuing (new admission); ProjectPackageIO legacy validation untouched. No live provider calls.
