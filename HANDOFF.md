# Task task_b04ac619e712 — Spec 003 T007 and T008

- Base `2a48da2`: T004 shared package reader; T005/T006 have separate owners. Scope: fixture and tests in StudioProjectTests, saved-scene context in StudioProject, and T007/T008 check marks only.
- Contract: `specs/003-agent-cli-scenes/contracts/cli.md` and `data-model.md`. Test seams are shared package read/admission and the saved scene context output, not app internals.
- T007 done in the first checkpoint: red fixture seam (missing builder), then three passing fixture and package-reader tests. T007 ticked.
- Next: red/green the scoped context/witness and refusal tests, implement T008, then full offline verification. Nothing running.
- Decision: share Core text/canon rules, use only the selected episode's admitted photo references and its pinned canon's visual references. Project an already-qualified style allowlist, default empty; no app/provider or release artifact changes.
- Live provider/agent calls: 0.
