# HANDOFF — task_60790e114dfd

## Task
Fix two issues from the live pixel Claude trial (evidence `specs/002-scene-dsl/evidence/pixel-claude.json`, batch 1):
1. Draft timeout recorded 448510 ms with 240 s scene deadline; fix root cause and add fake-child deadline+grace test.
2. `--batch` runs only unattempted prompts in its range; `--rerun` re-runs the whole range; update script call-cap output and tests; decide whether timeout stops whole batch.

## Spec lines
- `specs/002-scene-dsl/contracts/authoring-and-critic.md`: "Deadline from admission: 240 s", "Uncertain outcomes (timeout, lost response) are not retried automatically and end the request."
- `specs/002-scene-dsl/tasks.md` Phase 8: show total call count, never retry an uncertain outcome.
- Constitution II(b), 2.1.0, bounded approved batch; no silent spending.

## Done (uncommitted WIP -> this commit)
- Root cause found in Mac power log: machine slept during prompt 4 draft (05:48:31–05:55:30), ContinuousClock counts sleep, so deadline expired during sleep and loop only observed it on wake at 448.5 s. `ProviderProcess` deadline/grace and `SceneTrialRunner` per-call duration now use `SuspendingClock`, with `ProviderProcess.killGrace = 1s`.
- Added `ProviderProcess.killGrace` and fake-child deadline test in `ProcessContractTests`.
- Batch selection in `SceneTrialRunner` keeps attempted in-range entries and runs only unattempted ones; `--rerun` runs full range.
- Timeout no longer stops whole trial: recorded on its prompt (`stopped: "timeout"`, refusal reason) and next prompt continues; quota/cancel/uncertain/busy still stop.
- `scripts/scene-trial.sh` counts only prompts to run (existing evidence, unless `--rerun`), exits 0 "Nothing to run" when zero.
- Tests updated/added in `SceneTrialTests.swift`; script tests for unattempted/rerun/zero.

## Next step
- Run `swift build` and full `swift test` foreground.
- Remove HANDOFF.md, commit Conventional Commit with attribution, `git fetch && git rebase origin/main`, `git push origin HEAD:main`.

## Decisions
- Timeout stops only the timed-out prompt request, not the whole batch: authoring contract forbids auto-retrying the uncertain call but does not require abandoning later independent prompts under the approved cap; recorded so summary refuses release with unattempted prompts.
- Use SuspendingClock for provider deadline/duration so host sleep does not consume provider budget or inflate durationMs.

## Live provider calls
0.
