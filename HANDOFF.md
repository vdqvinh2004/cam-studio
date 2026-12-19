# Task task_7adefc56049b — Spec 003 T001 and T003

- Scope: T001 owner ratification (2026-12-19) and T003 coordinated publication/grant ordering (FR-005/006, SC-003/004). T002 belongs to the other worker.
- Done: applied the owner's exact Principles II/IV/V additions and updated v2.2.0 audit links. No template contains a hard-coded version or principle. T001 checkpoint is the latest commit on the worker branch.
- Next: run a scratch-only T003 fixture using the actual save/rename under a gate; document the boundary, races, classification and limitations. Run foreground build and full tests on rebased work, then push to main. No command running.
- Decisions: leave the production writer, broker and reload unmodified in this spike; T004/T017 will own implementation. Keep reproducible fixture evidence under spec 003.
- Live provider/agent calls: 0.
