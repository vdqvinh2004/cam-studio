# Task task_7adefc56049b — Spec 003 T001 and T003

- Scope: T001 owner ratification (2026-12-19) and T003 coordinated publication/grant ordering (FR-005/006, SC-003/004). T002 belongs to the other worker.
- Done: T001 ratified in `ed3993a`; T003 fixture passed 5 functions / 9 cases and five repeat runs. The fixture lives as an unapplied evidence patch with a reproduction report, in the next checkpoint.
- Next: rebase, run foreground `swift build` and full `swift test` (no live calls), squash WIP/HANDOFF out of main and push only task files. No command running.
- Decisions: leave the production writer, broker and reload unmodified in this spike; T004/T017 will own implementation. Keep reproducible fixture evidence under spec 003.
- Live provider/agent calls: 0.
