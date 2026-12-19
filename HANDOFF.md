# HANDOFF — T027

- Task: task_6f592ec7cf02 — T027 [P] [US4] (CLI) write `skills/camstudio/SKILL.md` and `skills/camstudio/references/scene-workflow.md` for discovery/manual loading, selective sharing, claimed-vs-actual PNG inspection, three attempts before asking, native acceptance, and no agent automation or direct package edits (FR-009, FR-010, SC-006).
- Done: wrote both files (SKILL 79 lines, reference 179 lines), covering actual CLI commands/flags (`context`, `scene schema [--spec]`, `scene validate`, `scene lint`, `render preview`, `scene accept`), exits/error codes 0–6, result fields, selective disclosure, three-attempt loop, actual PNG inspection, native acceptance boundaries, and no direct package writes/provider automation. Ticked T027 in `specs/003-agent-cli-scenes/tasks.md`.
- Next: foreground `swift build`; fetch/rebase onto latest `origin/main`; remove HANDOFF; push to `main`; send one `worker_done`.
- Decisions: docs include contract `scene accept` command/flags and native approval flow even though T027 follows T014 and acceptance join lands at T021; no tests added/changed.
- Live provider calls: 0. No app launches.
