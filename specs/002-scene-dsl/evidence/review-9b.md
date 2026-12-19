# 002 Scene DSL review 9b

Reviewed the round-9 commits at `8732580`: `54ddb40` (D3 no-change re-accept),
`9140b2a` (SuspendingClock deadlines and batch resume), `c594ca2` (scene trial batches,
merge and release gating), and `ac1fbf6` (pending scene acceptance state) against the
connected code. Two real defects are below. No source files were edited; only this
evidence file was added.

## Findings

1. **Low/Medium — `--batch` resume exits successfully without validating the existing evidence when no prompt in the range is unattempted.** `9140b2a` — `scripts/scene-trial.sh:69–108`, compare `Tests/CamStudioTests/SceneTrialTests.swift:359–385`.

   The new resume calculation reads only `perPrompt[].index`/`attempted` in Python and
   skips the Swift runner entirely when `run_count` is zero. Every `SceneTrialRunner.run()`
   guard (`style`, `route`, `promptSetDigest`, `prompts`, `perPrompt.count`, and each
   `item.prompt == prompts[slot]`/index check) is therefore bypassed when all five batch
   indices happen to be marked attempted in a mismatched, malformed, or old evidence file.

   Concrete failing input: write an evidence file with a different style, route, digest,
   prompt text, and only five records:

   ```
   {"style":"flat","route":"claude","promptSetDigest":"stale","prompts":20,
    "perPrompt":[{"index":1,"prompt":"wrong","attempted":true},
                 {"index":2,"attempted":true},{"index":3,"attempted":true},
                 {"index":4,"attempted":true},{"index":5,"attempted":true}]}
   ```

   Run `CAMSTUDIO_SCENE_TRIAL_OUTPUT="$ev" sh scripts/scene-trial.sh pixel codex --batch 1`.
   Observed at HEAD: exit 0 with `Batch prompt count: 0` and
   `Nothing to run; no provider calls were made.`, even though this is not pixel/codex
   evidence, has the wrong digest, and has only 5 of 20 prompt records (missing required
   `SceneTrialEvidence` fields as well). Expected: refuse the same `.mismatchedEvidence`
   or decode failure that `SceneTrialRunner(run) range:` produces for that file, and only
   report nothing to run after validating style/route/prompt digest/count and the matching
   prompt records. Validate the evidence before the zero-count exit (or let the runner
   perform its validation even when its index list is empty), and add an all-attempted
   mismatch/malformed regression; the existing script test only uses matching valid
   evidence.

   Fixed in 5686785: `scene-trial.sh --batch` now validates existing evidence (style, route,
   committed `promptSetDigest`, the full `SceneTrialEvidence`/`perPrompt` schema with
   committed prompt text, and unique indices 1…N) before computing `run_count` or exiting
   zero. Mismatched or malformed evidence exits non-zero even when all batch indices are
   attempted; regressions cover the review counterexample and per-field mutations.

2. **Medium — The release summary still stamps the current prompt digest onto evidence that never came from the committed prompt set, and accepts duplicate/missing prompt indices.** `c594ca2` (the release gate in `scripts/scene-trial-summary.sh` was extended here; the missing binding predates this commit but defeats the gate it extends) — `scripts/scene-trial-summary.sh:51–92`, `Sources/CamStudio/SceneStyleRelease.swift:12–17`.

   `scene-trial-summary.sh` computes the current committed `prompt_file` SHA-256 and writes
   it into the release record, but never reads the evidence's own `promptSetDigest`. It
   also checks only `len(records) == 20` and the boolean `attempted`/validity fields; it
   never verifies that the records cover unique prompt indices 1…20 or match the committed
   prompts.

   Concrete failing input 1: take the real `pixel` evidence shape with
   `"style":"pixel","route":"claude","promptSetDigest":"stale-old-digest","prompts":20`
   and 20 attempted entries with `firstTryValid:true`/`withinCapValid:true`. Run
   `sh scripts/scene-trial-summary.sh evidence.json record.json`. Observed at HEAD: exit 0,
   record has `released:true` and `promptSetDigest` replaced by the current committed
   `e843a432…` digest, so `StyleRelease.decode` offers `pixel` for new generation even
   though the evidence was not run against the committed prompt set. Expected: refuse
   summary/publication when the evidence digest is missing or differs from the computed
   committed digest (or require re-running the trial), and add a stale/missing-digest test.

   Concrete failing input 2: a 20-entry evidence list with `index:1` appearing twice and
   `index:20` absent, all marked `attempted:true`, `firstTryValid:true`,
   `withinCapValid:true`. Observed: `prompts=20 firstTryValid=20 afterFollowUpsValid=20
   released=true`. Verify unique indices 1…20 (and committed prompt content) before
   setting `released`. The existing summary test fixtures at
   `Tests/CamStudioTests/SceneStyleReleaseTests.swift:88–98` and the new c594 test omit
   `promptSetDigest`, so they do not exercise the binding.

   Fixed in 5686785: `scene-trial-summary.sh` now refuses evidence whose `promptSetDigest`
   is missing or differs from the committed style prompt set and refuses duplicate,
   missing, or out-of-range prompt indices before writing a record. Regressions cover
   stale/missing digest and duplicate/missing/out-of-range indices, and the existing
   fixtures now include the committed prompt bytes and digest.

## Verification

- **`54ddb40` (D3 no-change re-accept):** Traced the real scene-pane call path
  `SceneShotView.acceptScene` → `SceneShotModel.beginAcceptance` → `SceneShotEntry.acceptScene`
  → `ReviewSession.acceptSceneShot`. Identical-scene acceptance fails in `intent.scope`
  with `.noChange` before `activity.claim`, `document.beginSceneAcceptance`, or task
  creation; the early branch cancels/clears the session candidate state, sets
  `sceneStatus = .noChange`, and calls `finish(.noChange)`. `SceneShotEntry` forwards that
  outcome to `SceneShotModel.finishAcceptance`, which clears the ticket/canceller, cancels
  approval, clears candidate/findings, preserves the accepted scene/picture, sets the
  localized `.noChange` failure, and finishes the attempt as candidate. No document
  revision or undo action is registered. The job catch also maps `.noChange` for the
  asynchronous path. EN/VI strings, failure card accessibility label, and the
  `onChange` announcement are wired; the pane regression checks document revision/undo
  unchanged and both languages. No defect found in this fix.
- **`9140b2a` (SuspendingClock deadlines and batch resume):** `ProviderProcess` uses
  `SuspendingClock` consistently for the deadline, `collect` loop, spawn/post-collect
  guards, and `stopAndReap` kill grace. A sleeping child is still bounded: the new
  regression spawns `/bin/sleep 5` with a 500 ms timeout and observes `.timeout` within
  `timeout + killGrace`; `stopAndReap` still sends `SIGKILL` to the owned group and
  `waitpid`s the leader, and the full suite passes this test. Timeout-continue keeps call
  caps: on `.timeout` `runPrompt` records the failed attempt and returns that prompt with
  `stopped: "timeout"` and `stopReason: nil`; `ProviderBatchConsent.settle` closes the
  failed batch, so there is no retry of the timed-out prompt, and `run()` continues with
  later independent prompts. Each prompt gets a fresh cap-3 `ProviderBatchConsent`, so a
  timeout prompt uses at most its own call(s), and total calls remain at most
  `3 × run_count`; the script approves `run_count * 3`. The script's zero-count exit
  validation hole is finding 1; otherwise no defect found in the clock, timeout, or cap
  behavior.
- **`c594ca2` (scene trial batches, merge and release gating):** The batch runner validates
  existing style/route/digest/prompt count and every item index/prompt before writing or
  calling, preserves entries outside the range and attempted entries in range when
  `--rerun` is absent, skips already-attempted indices, and replaces the whole range with
  `--rerun`. The merge/refusal/range tests exercise those paths, and the script prints and
  caps only the unattempted prompts. The new `all_attempted` summary gate correctly refuses
  a release when an entry is not attempted and skips its validity flags; finding 2 covers
  the remaining missing evidence-to-prompt-set/index validation in that gate. No merge or
  `all_attempted` regression found.
- **`ac1fbf6` (pending scene acceptance state):** Rechecked the settled outcome at the
  document commit accessor: `finishSceneAcceptance(.committed…)` runs inside the
  `document.commit` closure while `sceneAcceptance.finish` is still set, so a same-turn
  Cancel sees `finish == nil` and cannot overwrite `.accepted`; the job defer clears
  `sceneAcceptance`/`sceneTask` and releases `document.endSceneAcceptance()` only after
  drain. The document-scoped `isAcceptingScene` lease is acquired before task creation and
  gates Add Scene Shot (toolbar, command, entry, `canAddShot`), queued approvals cancel
  their batch with zero calls, and cancellation clears candidate/findings while restoring
  the previous picture. Hosted AX pending/cancelled tests and held-accessor cancellation /
  accessor-installed tests pass. No source defect found; native keyboard/VoiceOver focus
  behavior remains unverified because this task forbids launching the app.

## Build and tests

- Foreground `swift build`: exit 0.
- Foreground full `swift test`: exit 0; 480 tests in 63 suites passed (`StudioProviders`
  86 tests/7 suites, `StudioMedia` 126/20, `StudioLoudness` 1/0, `StudioCore` 93/8,
  `CamStudio` 174/28), including configured skips.
- No app launch, no live provider calls, no source edits; this commit contains only this
  evidence file. The two script findings were reproduced with temporary evidence files
  outside the repository.
