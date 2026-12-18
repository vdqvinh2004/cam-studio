# T021/T025 checkpoint (Orca task_4548c80bcd12)

Spec: `specs/002-scene-dsl/tasks.md` T021 (renderer tests), T025 (base renderer), R-03 and R-06. Work based on main containing T020 (`06c7df8`) and T057 (`189b0cd`).

- `7bd595a`: T021 red tests for the base renderer; compile confirmed red (renderer missing).
- This checkpoint: implemented and tested the base scene rasterizer, added EN/VI text-fit and pending-owner-review golden gates, rendered and inspected four base PNGs. The evidence README explains required future layers and why the Core references exceed the R-03 production gate; no fixed hashes recorded.

Next: rebase the checkpoint on current main, run `swift build` and the full `swift test` in the foreground, tick T021/T025, remove this file and push only the finished commit to main. No command currently running. Live provider calls: 0.
