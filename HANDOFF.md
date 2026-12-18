# Handoff: task_e42e9f00a99f

- Scope: foundation FR-007/FR-015, 001 T007/T011; explicit durability before and after package rename, syscall-order test and 50-asset/two-episode timing in `perf-audit.md`.
- Base `9075a04`. This checkpoint adds the reproducible benchmark. Baseline ran with `CAMSTUDIO_MEASURE_PACKAGE_SAVE=1 swift test --filter measurePackageResave` (`/tmp/cam-package-baseline.rfbmMB`, heavily loaded); 50 assets, 2 episodes, 4,802,200 media bytes. Local Apple M5 APFS accepts F_FULLFSYNC on regular and directory FDs.
- Next: implement explicit full sync on staged leaves/directories and parent after rename; test order and failure. Keep Foundation coordination, do not rely on replaceItemAt for device flush. Document SwiftUI separate destination boundary and lack of a hardware power-cut test. Rerun same benchmark, foreground `swift build` and full `swift test`; push main and send exactly one worker_done.
- No command running; 0 live provider calls.
