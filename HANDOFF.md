# T017 handoff

- Task: spec 003 T017 — route app-approved candidates through the existing scoped accept path in `Sources/CamStudio/ReviewSession.swift`, with final live guard at actual document apply; keep native undo and normal save; report applied/no-change, not a disk receipt.
- Done: added `acceptApprovedScene(_:in:undo:activity:studioActivity:isLive:)` in `ReviewSession.swift`, routed through `acceptSceneShot`, added live guard at the commit apply boundary and no-op boundary, expected saved-token check, recomputed live validation, `AcceptanceResult` outcome metadata; added two tests in `Tests/CamStudioTests/AgentSceneAcceptanceTests.swift`; ticked T017 in tasks.md.
- Next: run foreground `swift build` and full `swift test`; record any unrelated T019 failure/hang test name and stack in report, do not fix T019; remove HANDOFF, amend final commit, rebase on origin/main, push HEAD:main.
- Decisions: no parallel apply path; `isLive` callback returns a `CommandCode?` rejection (nil = live) and runs synchronously inside `StudioDocument.commit`'s apply closure or at the no-op return boundary. Existing in-app callers use the default no-op guard.
- Live provider calls used: 0.
