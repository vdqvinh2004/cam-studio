# StudioProvidersTests intermittent failure: root cause and fix

## What was seen

- First full `swift test` (during R-03): `Some test targets reported failures: StudioProvidersTests (Swift Testing)`. I kept only the last 15 lines, so the failing test name and output were **not captured** that time.
- Ten isolated runs of `swift test --skip-build --filter StudioProvidersTests` (30 tests, machine load average 12-14): 9 passed, run 7 failed with 2 issues:
  - `outputLimitsDrainBothStreamsAndNegotiateNoRetry()` at `ProcessContractTests.swift:82`: `Expectation failed: result.failure == .invalidOutput`, actual `.busy`.
  - `probeDoesNotRecordToolsWebOrInvalidSchema()` at `ProviderQualificationTests.swift:96`: `qualify(...).failure == .invalidOutput` not met (the same `.busy` path, second attempt on one storage directory).
- That the first-run failure was the same one is likely (same target, load) but not proven.

## Root cause

`.busy` comes from `Admission.init` in `Sources/StudioProviders/ProviderProcess.swift` when `flock(fd, LOCK_EX | LOCK_NB)` returns `EWOULDBLOCK`. Each test uses its own temp storage, so no other test holds that lock. The lock was still held after the previous attempt had returned because `close(fd)` releases a flock only when **every** reference to the open file description is gone. A `posix_spawn` running on another thread (Swift Testing runs tests in parallel; other tests spawn children) briefly shares the parent's fd table until its exec closes the `O_CLOEXEC` descriptors. If our `close` lands in that window, the lock outlives it for a moment, and the next sequential attempt on the same storage sees `.busy`. The runner's own children are not the cause (`POSIX_SPAWN_CLOEXEC_DEFAULT` is set).

Direct reproduction outside the repo (`flock`, `close`, four threads spawning `/usr/bin/true`, 6 s): `close()` only gave 109,850 ok / **15,729 busy**; `flock(fd, LOCK_UN)` before `close()` gave 153,714 ok / **0 busy**.

This is a product bug, not only a test bug: any concurrent spawn in the app (for example another helper or CLI detection) could make a provider attempt report a false `.busy` right after another one.

## Fix

`Sources/StudioProviders/ProviderProcess.swift`: call `flock(fd, LOCK_UN)` before `close(fd)` in the `execute` defer and in the `Admission.init` failure defer (`LOCK_UN` releases the lock for the description regardless of other references).

Regression test (red before the fix, green after): `Tests/StudioProvidersTests/AdmissionRaceTests.swift` runs 60 sequential attempts on one storage while four threads spawn children. Before the fix it failed in 2 of 3 runs; after the fix it passed in 6 of 6. The whole suite then passed 10 of 10 (31 tests each), against 1 failure in 10 before.

## Limits

10 runs is a small sample for a 1-in-10 flake; the direct reproduction and the red-then-green regression test are the stronger evidence. Run on an Apple M5 under heavy load from other agents.
