# Handoff — T063

Task ID: T063. US4 join after T060 and T062: run T054, T055, T056 and the two-episode check (SC-008); record in `specs/002-scene-dsl/evidence/join-us4.md`. No live calls (count: 0).

## Done
- Added App two-episode test `episodeTwoSceneDrawsApprovedCharacterIdenticallyWithoutANewCall` to `Tests/CamStudioTests/CharacterCanonFlowTests.swift` (3 poses x 3 expressions, same rig fixed traits, identical `ShotRenderer` pixels across episode-one approved canon and episode-two pinned canon, no extra provider call, unapproved pose/trait-override refusal, episode one unchanged).
- Ran targeted offline tests in foreground: T054 (`CharacterRig`, 10 tests/2 suites), T055 (`CharacterProposeTests`, 6/1), T056/T063 (`CharacterCanonFlowTests`, 6/1), T060 (`SceneCharacterRendererTests`, 5/1); all passed.
- Recorded run and defect report in `specs/002-scene-dsl/evidence/join-us4.md`.
- Ticked T063 in `specs/002-scene-dsl/tasks.md`.

## Next step
- Run full foreground `swift build` and `swift test`; remove `HANDOFF.md`; commit/amend; fetch/rebase origin/main; push `origin HEAD:main`; send `worker_done` (two lines, include Media defect report).

## Defect reported (Media lane)
`Sources/StudioMedia/PortraitMovie.swift` (`FrameSource`) and `Sources/StudioMedia/ReviewExport.swift` (`export`, `renderShot`) do not accept/forward approved characters to `ShotRenderer.prepare`; export of a character scene fails `badReference`. App `ReviewExportCommands.swift` needs Media API then wiring; not fixed here (App lane only).

## Decisions
- Join test uses direct `ShotRenderer.prepare(... characters:)` public path from episode-two pinned canon; export path defect left for Media lane and recorded in evidence.
