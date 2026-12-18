# HANDOFF

- Task: task_09f9d4c66872 (App forwarding of pinned canon characters to ReviewExport.export, ReviewExport.renderShot, Episode.validatePlan; App test exports character scene in EN and VI).
- Spec lines: T063 follow-up for scene character export; follows g1 plumbing at f486d1c.
- Done: wired pinned canon characters through ReviewExportCommands (readiness, export, preview, operation closure), ReviewSession (validateCandidate, confirmed edit), SelectiveRender (validatePlan/renderShot), ProjectPackage validation and ReviewWorkspace draft validation; updated SceneCharacterExportTests to export through App controller in EN and VI and added confirmed edit coverage.
- Verification: `swift test --filter SceneCharacterExportTests` passed (2 tests).
- Next step: run foreground `swift build` and full `swift test`, remove HANDOFF, rebase origin/main, push HEAD:main, send worker_done.
- Decisions: SelectiveRender.apply needed a defaulted `characters` parameter so ReviewSession can forward pinned canon into renderShot and validatePlan; ProjectPackage.validate/ReviewWorkspace validateDraft also forward characters so accepting/saving/opening character scenes works.
- Open questions: none.
- Live provider calls used: 0.
