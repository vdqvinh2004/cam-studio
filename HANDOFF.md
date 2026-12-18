# Handoff: task_e42e9f00a99f

- Scope: foundation FR-007/FR-015, 001 T007/T011; explicit durability before and after package rename, syscall-order test and 50-asset/two-episode timing in `perf-audit.md`.
- Base `9075a04`. This checkpoint adds the reproducible benchmark. Baseline ran with `CAMSTUDIO_MEASURE_PACKAGE_SAVE=1 swift test --filter measurePackageResave` (`/tmp/cam-package-baseline.rfbmMB`, heavily loaded); 50 assets, 2 episodes, 4,802,200 media bytes. Local Apple M5 APFS accepts F_FULLFSYNC on regular and directory FDs.
- Checkpoint `b289740` adds the benchmark. This checkpoint adds full sync of staged files/directories and of the parent after FD-relative rename, an uncertainty error that preserves any swapped-out package, and tests for creation/replacement and both failure phases. Foreground `swift test --filter PackageIOTests` passed (benchmark intentionally skipped).
- Checkpoint `8e82e28` is the measured implementation. Foreground Release interleaved 40 baseline and 40 candidate resaves: 275.04 → 364.91 ms median (1.33×); details and scope in `specs/002-scene-dsl/evidence/perf-audit.md`. Raw benchmark logs: `/tmp/cam-durable-bench.ggchNQ/{baseline,durable}-[1-4].log`.
- Next: rebase, foreground `swift build` and full `swift test`, push main and send exactly one worker_done. No command running.
- No command running; 0 live provider calls.
