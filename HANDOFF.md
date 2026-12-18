# HANDOFF — task_e07af914b4e2 (review-4 findings 6, 7, 8)

Task: CamStudio review-4 findings 6, 7 and 8 from specs/002-scene-dsl/evidence/review-4.md.

## Status (WIP)
- Implemented findings 6, 7, 8 on branch vdqvinh2004/cs-r4a.
- Finding 6: ReviewSession follow-up derives prompt only from stored exact prior reply + approved batch snapshot and rejects unsolicited/substituted requests; ProviderBatchConsent binds follow-ups to prior reply digest + draft operation.
- Finding 7: SceneAuthoring preserves bounded answer-level rejected reply (exact bytes) and keeps batch open for repair; transcript/limit/timeout failures close batch with no reply. Session turns rejected answer into ValidationReport repair state.
- Finding 8: ReviewSession.sceneCallsUsed is computed from ProviderBatchConsent.callsUsed (spawned callback); removed local increment.
- Added Tests/CamStudioTests/Review4FollowUpTests.swift with 4 regression tests (all 4 pass). Updated SceneBudgetTests, SceneTrialTests, SceneShotFlowTests for binding/count behavior.
- Targeted suites pass: Review4FollowUpTests, SceneBudgetTests, SceneShotFlowTests, SceneFailureStateTests, SceneCriticFlowTests.

## Next step
Rebase onto current origin/main (other workers added Add Scene Shot entry + ReviewSession changes), resolve conflicts, run full foreground swift build and swift test, push to main.

## Decisions / open questions
- Kept ReviewSession.confirmSceneFollowUp internal with old signature but guarded to reject unsolicited/mismatched values; followUpScene is single normal entry.
- SceneCallOutcome companion extracts exact raw bounded reply without relaxing parser.

## Live provider calls used
- 0 (none).
