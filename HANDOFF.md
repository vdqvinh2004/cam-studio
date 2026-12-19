# T021 — Spec 003 App + CLI join

Scope: `specs/003-agent-cli-scenes/tasks.md` T021, CLI and confirmation contracts, FR-005–FR-008 and FR-010. Base `6351dba` includes T014/T017–T020. App remains the only package writer; no CLIPath.swift changes, live provider calls or app launches (0 calls).

Done: added a test-first real local socket/approval/ReviewSession fixture in `Tests/CamStudioTests/SceneApprovalIntegrationTests.swift`. Foreground `swift test --filter SceneApprovalIntegrationTests` failed as expected: no production window-bound broker join exists yet. See `/tmp/camstudio-t021-red.log`.

Next: wire exact window lifetime and review to the app broker, carry the consumed grant's liveness to the final synchronous document boundary, route `scene accept` through CLI dispatch, then verify busy/close/cancellation ordering and saved-witness preview. T029 owns native QA and normal save walkthrough.
