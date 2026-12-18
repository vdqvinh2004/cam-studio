# Handoff: task_e42e9f00a99f

- Scope: foundation FR-007/FR-015, 001 T007/T011; explicit durability before and after package rename, syscall-order test and 50-asset/two-episode timing in `perf-audit.md`.
- Base `9075a04`. This checkpoint adds the reproducible benchmark. Baseline ran with `CAMSTUDIO_MEASURE_PACKAGE_SAVE=1 swift test --filter measurePackageResave` (`/tmp/cam-package-baseline.rfbmMB`, heavily loaded); 50 assets, 2 episodes, 4,802,200 media bytes. Local Apple M5 APFS accepts F_FULLFSYNC on regular and directory FDs.
- Checkpoint `b289740` adds the benchmark. This checkpoint adds full sync of staged files/directories and of the parent after FD-relative rename, an uncertainty error that preserves any swapped-out package, and tests for creation/replacement and both failure phases. Foreground `swift test --filter PackageIOTests` passed (benchmark intentionally skipped).
- Next: measure both production builds, append results and Foundation/SwiftUI boundaries to perf-audit.md, run foreground `swift build` and full `swift test` on rebased commit, push main and send exactly one worker_done.
- No command running; 0 live provider calls.
