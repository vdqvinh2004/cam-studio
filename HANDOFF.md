# task_d2147062b379 — review-6 findings 1 and 8

- Spec: `specs/002-scene-dsl/spec.md` FR-010, FR-019 and FR-020; `specs/002-scene-dsl/evidence/review-6.md` findings 1 and 8. Keep IDs and shot history; no implicit aliases, new-plan identity checks stay strict.
- Base: `c2dc34c` on main. Implemented pair relaxation for preserved cuts and factID matching at new-plan admission.
- Done:
  - `CutPlan.validatePairedScriptLineIDs` now requires matching `factID` (nil product name included) at the new-plan boundary.
  - Package IO, canon continuity, export readiness, export, and selective render call `requirePairedScriptLines: false`; provider plan admission still requires strict pairing.
  - Added on-disk pre-pairing scene fixtures with unpaired EN/VI claim line IDs plus provider replay regressions for swapped/mismatched factIDs.
- Focused tests passed: ScenePackageCompatTests, planWithMatchingLineIDsForDifferentFactIDsIsRefusedAtTheFactField, planWithPerEditionScriptLineIDsIsRefusedWithClearReason, SceneShotPlanTests.
- Next: foreground `swift build` and full `swift test`, append "Fixed in <sha>" notes in review-6.md, commit, rebase on origin/main, push to main.
- Live provider calls: 0 (must remain 0). No command running.
