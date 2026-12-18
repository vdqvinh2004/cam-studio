# HANDOFF — task_10b062a5527d (review-4 findings 5, 9, 13)

Lane: App (ReviewSession.swift, plus small Core/Media additions for shared scene text and persisted validation).

Spec: specs/002-scene-dsl/evidence/review-4.md findings 5, 9, 13.

Status: starting implementation.

Next:
- Finding 5: shared sceneTextSlots/validation context pairing for session validation + lint + export/accept.
- Finding 9: acceptance ticket + StudioActivity rendering lease; held-commit cancellation test.
- Finding 13: persist accepted scene validation report on Shot and check it on package reopen; regression test.

Decisions:
- Persist `Shot.sceneValidation: ValidationReport?`; `SelectiveRender` writes accepted report; `ProjectPackage.validate` requires it to match recomputed report.
- Shared `Episode.sceneValidationContext` uses `sceneTextSlots` (paired lines + brief/canon fact merge) and line IDs resolving in every shipping edition.

Live provider calls: 0.
