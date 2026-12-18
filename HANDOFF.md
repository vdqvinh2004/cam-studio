# HANDOFF — T056 (App canon-flow test)

## Task ID and spec lines
- T056 (App): canon-flow test in `Tests/CamStudioTests/CharacterCanonFlowTests.swift` (FR-015, SC-008).

## Done
- Added `CharacterCanonFlowTests.swift` with two enabled tests using Core `CharacterDefinition` and the existing App `SeriesStore` flow:
  - approve episode facts, propose/approve `mika` (`host-v1`), verify `ApprovedCanon.characters["mika"]`; episode one keeps its original pinned canon revision and payload; start episode two and verify it pins/reuses the approved definition across 3 poses x 3 expressions; unconfirmed conflicting change throws `unconfirmedConflicts` and leaves current canon, episode one bytes and package save token unchanged.
  - rejected (shown, not approved) character proposal leaves canon, head, save token and episode one unchanged.
- Disabled two pending-later parts with explicit reasons: provider `characterPropose` (T061) and CharacterCanonView/SeriesView approve/reject UI (T062).
- Ticked T056 in `specs/002-scene-dsl/tasks.md`.

## Verification / next
- Focused `swift test --filter CharacterCanonFlowTests`: 4 tests, 2 passed, 2 disabled (skipped with reasons).
- Still to run: full foreground `swift build` and `swift test`, then remove HANDOFF, rebase origin/main, push HEAD:main.
- No production files edited. No live provider calls.

## WIP commit
- pending checkpoint commit
