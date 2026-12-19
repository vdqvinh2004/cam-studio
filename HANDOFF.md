# Task task_3460dfc59463 — Decision 12 and T004

- Scope: owner decision 12 (8732580), spec 003 revisions and T004 only. Main starts at 8732580 with T001/T002/T003 complete; T002's native reload block no longer gates T004.
- Done: decision 12 spec docs are in `3f13941`; T004 extraction in the next checkpoint. Focused suites passed (37 test functions), and a CLI/app symbol comparison showed the reader links into CLI and the writer only into CamStudio. Added an error-bridging check before the final run.
- Final checks: foreground `swift build` and full `swift test` passed (482 test functions) on `22875b8`; no live opt-ins. T004 marked with linked evidence in next checkpoint.
- Next: fetch/rebase, squash these checkpoints and remove HANDOFF, then push to main. No command running.
- Decisions: acceptance reports live app application, not durable save. Do not change the constitution, provider code, package bytes/layout or app native writer policy; actual normal-save QA remains T029.
- Live provider/agent calls: 0.
