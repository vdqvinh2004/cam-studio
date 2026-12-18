# T053 — US3 join run (SC-007, SC-010)

Date: 2026-12-18 (UTC). Tested code tree: `ab06b2d` (then-current main, including T052, the shipping scene entry point
and concurrent review-4 fixes), plus this T053 evidence/task tick. Host: Apple Silicon (`arm64`), macOS. No live provider call was
made; the provider cases use the existing offline fake-child scripts and fixture clients only.

## Commands and results

All commands ran in the foreground from the repo root.

| Task | Command | Result |
|---|---|---|
| T046 lint | `swift test --filter SceneLintTests` | exit 0; 20 tests in 2 suites passed after 2.243 s (`Scene lint fixtures (T046)` and `Scene lint behaviour (T046)`) |
| T047 provider budget | `swift test --filter SceneBudgetTests` | exit 0; 8 tests in 1 suite passed after 0.724 s |
| T048 critic flow/pane | `swift test --filter SceneCriticFlowTests` | exit 0; 12 tests in 1 suite passed after 0.109 s |
| Full build | `swift build` | exit 0 |
| Full tests | `swift test` | exit 0; all targets passed: StudioProvidersTests 67 tests/5 suites, StudioMediaTests 109/19, StudioCoreTests 88/8, CamStudioTests 123/23 |

## T046 — lint without a model call

`SceneLintTests` verifies fixed thresholds (4.5:1 contrast, 6% safe margins, 25% text overlap, 30% object
overlap), EN and VI text overflow independently, contrast and margin findings, off-canvas nodes, heavy
overlap, empty shots, and clean reference scenes in both editions. The final test also asserts deterministic
findings with plain EN and VI text and no model call.

## T047 — shared cap and zero unapproved provider calls

`SceneBudgetTests` drives the real `SceneAuthoring`/`SceneApprovalBatch`/`ProviderBatchConsent` path against
offline fake-child scripts that record each invocation. The provider cases confirm:

- `attemptCapsDraftAndFollowUpsAtThreeSharedCalls` and
  `sceneRepairAndSceneReviseShareTwoFollowUpCap`: draft + repair + revise share the cap of 3; the fake-child
  invocation count is exactly 1, 2 and 3 for `batch.callsUsed` 1, 2 and 3; a fourth repair is refused with
  `.denied` and the child count stays 3.
- `fakeChildRunsOnlyForRecordedApprovedCallsAndCountMatchesCallsMade`: the child is invoked only for
  recorded approved calls, and its invocation count equals `attempt.callsUsed` (3); a fourth call is refused
  before spawning.
- `noChildCallAfterCancelOrUncertainOutcome`, `sceneRepairAndSceneReviseStopAfterCancelOrUncertainOutcome`
  and `busyAdmissionDoesNotConsumeBatchCallOrSpawn`: cancel closes the batch and refuses further calls with
  the child count unchanged (1); an uncertain outcome closes the batch (calls used 2 / total child count 3
  across the two batches) and refuses a later revise with no new child; a busy admission reports `.busy`
  with `batch.callsUsed == 0` and fake-child count 0.
- `routeChangeOrQualificationLossIsRefusedBeforeAnotherFakeChildCall`,
  `sceneFollowUpsBeyondShownBatchCapNeedNewApprovalAndCallsMatchInvocations`: a fourth call beyond the
  shown batch cap, a changed route, and lost qualification are all refused (`.denied`/`.notCleared`) before
  another child starts; a new approval is required for a new draft, and the final invariant
  `firstBatch.callsUsed + newBatch.callsUsed + lostBatch.callsUsed == fixture.sceneCallCount()` confirms
  zero unapproved provider calls.

## T048 — findings, candidate lifecycle and call count

`SceneCriticFlowTests` exercises the findings list (EN/VI accessible labels), candidate accept and discard,
stale-head discard and late accept refusal, cancellation during a follow-up, the shown call count versus
actual calls with a refused fourth call, hard head-change invalidation, validator refusal not publishing a
candidate, preview motion parity with Media, denied/busy spawn not incrementing calls, the optional revise
follow-up staying in the batch and exposing the findings-empty state, and refused draft repair with discard
closing the batch. These tests now assert on the view/state presentation properties rather than a live
window-server AX tree, so they are deterministic on a locked console.

## Checkpoint confirmation

- Lint works without a model call and covers EN and VI overflow plus all required finding rules.
- Follow-ups never exceed the shared three-call cap, and cancelled or late candidates change nothing.
- All provider budget cases confirm the offline fake-child invocation count matches approved calls only;
  no live provider call or vendor binary was used in this join run.
