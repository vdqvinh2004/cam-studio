# HANDOFF — task_e07af914b4e2 (review-4 findings 6, 7, 8)

Task: CamStudio review-4 findings 6, 7 and 8 from specs/002-scene-dsl/evidence/review-4.md.

## Status (WIP)
- Starting work on branch vdqvinh2004/cs-r4a, rebased onto origin/main.
- Finding 6: bind session follow-up to exact prior reply + approved batch snapshot; reject unsolicited/substituted text.
- Finding 7: preserve bounded answer-level rejected reply + closed diagnostic for repair; keep transcript/timeout/uncertain closed.
- Finding 8: derive session sceneCallsUsed from ProviderBatchConsent spawned count (currently local increment).

## Next step
Implement edits in Sources/StudioProviders/ProviderRoute.swift, SceneAuthoring.swift, Sources/CamStudio/ReviewSession.swift, update SceneTrial tests, add regression tests, run swift build + full swift test, push to main.

## Decisions / open questions
- ProviderBatchConsent will carry explicit follow-up binding (prior op id, prior reply digest, draft op id) and store exact reply payload for answer-level settle.
- Keep ReviewSession.confirmSceneFollowUp internal but guard due kind + exact stored reply/report/findings so old failing input returns nil without runner call.

## Live provider calls used
- 0 (none).
