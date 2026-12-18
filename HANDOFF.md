# T021/T025 checkpoint (Orca task_4548c80bcd12)

Spec: `specs/002-scene-dsl/tasks.md` T021 (renderer tests), T025 (base renderer), R-03 and R-06. Main includes T020 (`06c7df8`) and T057 (`189b0cd`).

- `7bd595a` (before rebase): T021 red tests for the base renderer.
- `a72787d` (before rebase): base rasterizer, EN/VI fit and pending-owner-review golden gates, and four inspected PNGs. Evidence README records why the full Core references exceed the 400 ms R-03 cost gate. No fixed hashes recorded.
- This checkpoint: first full-suite run exposed rare Quartz pixel differences on overlapping paints (`/tmp/camstudio-T025-full-test.log`). Focused parallel instrumentation reproduced them; serial execution and explicit per-paint locking passed, while changing flatness did not. Added 40 concurrent renders per style against a serial baseline, verified evidence generation on the locked renderer, and ticked T021/T025.

Next: run full foreground `swift build` and `swift test` with the fix, remove this file, fetch/rebase, and push the finished commit to main. No command running. Live provider calls: 0.
