# Task task_b04ac619e712 — Spec 003 T007 and T008

- Base `2a48da2`: T004 shared package reader; T005/T006 have separate owners. Scope: fixture and tests in StudioProjectTests, saved-scene context in StudioProject, and T007/T008 check marks only.
- Contract: `specs/003-agent-cli-scenes/contracts/cli.md` and `data-model.md`. Test seams are shared package read/admission and the saved scene context output, not app internals.
- T007 done in `863260f`: red fixture seam (missing builder), then three passing fixture and package-reader tests. T007 ticked.
- T008 in the second checkpoint: `SceneProjectContext.read` binds the saved target, classifies package refusals and projects one episode. Scoped JSON and refusal tests ran red before implementation; `saved.context.target.shotID` had an assertion failure before separating the shot-free DTO target. T008 ticked after the focused suite passes.
- Next: fetch/rebase, foreground `swift build` and full `swift test` with live opt-ins unset, remove HANDOFF, then push to main. Nothing running.
- Decision: share Core text/canon rules, use only the selected episode's admitted photo references and its pinned canon's visual references. Project an already-qualified style allowlist, default empty; no app/provider or release artifact changes.
- Live provider/agent calls: 0.
