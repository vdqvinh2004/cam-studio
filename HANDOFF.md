# HANDOFF

Task ID: task_e420efbdfde2

## Spec lines followed

- Make timing-sensitive tests deterministic under parallel full-suite load:
  `timeoutContinuesWithNextPrompt` (`durationsMs <= 1500`), `SceneDeadlineTests`,
  `ProcessContractTests`.
- Use injected clocks or event ordering instead of wall-clock bounds; do not
  weaken what each test proves.
- Prove stability by running each affected suite 20 times in a row while a full
  `swift test` runs in parallel.
- Foreground `swift build` and full `swift test`, rebase, push to main. No live
  calls.

## What is done

- Added internal `ProcessClock` injection to `ProviderProcess` (default `.live`
  unchanged) for deadline, collect loop, and `killGrace` cleanup loop.
- `SceneTrialTests.timeoutContinuesWithNextPrompt`: drives timeout with injected
  clock after the slow child signals start; asserts logical durations `[500]`
  and `[0]` instead of wall-clock `<= 1500`.
- `SceneDeadlineTests`: replaced smoke/blocked/main-thread wall-clock bounds
  with event-ordered blocking gates and stepped clock; removed elapsed bound in
  production shot refusal; late-result test drives deadline through stepped
  clock and waits for worker cancellation event.
- `ProcessContractTests`: fake-child deadline test uses injected clock and
  running/finished events; cancellation pid-file wait raised from 2s to a 60s
  deadlock guard only.
- `swift build --build-tests` passed; isolated filtered tests passed for
  `SceneDeadline`, `timeoutContinuesWithNextPrompt`, `ProcessContract`.
- Live provider calls used: 0.

## Next step

- Commit/push WIP branch.
- Run the 20x stability loops for each affected suite while a full `swift test`
  runs in parallel; then remove HANDOFF, run foreground `swift build` and full
  `swift test`, rebase on `origin/main`, push `HEAD:main`.

## Decisions / open questions

- `--skip-build` concurrent `swift test` invocations contend/deadlock when
  launched simultaneously on the same `.build`; stability harness must run the
  20x suite loop in one shell process alongside one full test, not multiple
  concurrent `swift test` processes.
