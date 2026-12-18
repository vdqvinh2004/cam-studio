# HANDOFF: 002-scene-dsl T054

Task ID: T054 (Media rig tests). Spec line: `specs/002-scene-dsl/tasks.md` line 123; FR-015, FR-016, SC-008.

## Done
- `Tests/StudioMediaTests/CharacterRigTests.swift`:
  - active fixture checks (`Character rig fixture (T054)`): valid canonical definition with 3 poses and
    3 expressions; fixture proportions within `CharacterBase.host` bounds and out-of-range refused.
  - red behaviour tests behind `#if CHARACTER_RIG` with `.disabled("T057-T060 pending: CharacterRig, poses,
    faces and scene character drawing not implemented")`: fixed-trait geometry identical across 3 poses x
    3 expressions while pose/expression parts differ; fixed traits follow definition palette/proportions/
    outfit; proportions at base bounds accepted and out-of-range/unknown pose/expression refused; geometry
    output deterministic.
- Did not edit `specs/002-scene-dsl/tasks.md` per task instruction "Edit only the test file named in the task".

## Decisions
- Expected `CharacterRig` seam for T057-T060 (inside the gated block): `CharacterRig(definition:) throws`,
  `geometry(pose:expression:) throws -> Geometry { fixedTraits, pose, expression: [Part] }`,
  `Part { name, fill, points: [CGPoint] }`; invalid definition throws `CanonError.invalidFact`, unknown
  pose/expression throws `CanonError.invalidReference`.
- Followed the T038 pattern (`SCENE_DEADLINE`) for compile-gated disabled red tests.

## Next
- Run `swift build` and full `swift test` in foreground, remove HANDOFF.md, final commit, fetch/rebase
  origin/main, push HEAD:main, send worker_done.
- T057 worker: remove `CHARACTER_RIG` flag and disabled traits, implement `CharacterRig` to satisfy the
  gated tests.

## Live provider calls used
- 0 (offline tests only).
