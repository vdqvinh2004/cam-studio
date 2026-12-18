# HANDOFF: 002-scene-dsl T007 and T008

Task IDs: T007 (bad-reply corpus), T008 (validator tests). Spec: specs/002-scene-dsl/tasks.md lines 48-49; contracts/scene-schema.md; data-model.md.

## Done
- Fixtures under Tests/StudioCoreTests/Fixtures/Scenes/: corpus/ (25 defects), export/ (3 image cases), reference/ (pixel, flat, motion, review, adapted from prototypes/scene-dsl/scenes), context.json (episode slots, characters, assets), expectations.json (file, mode, reason, path).
- Tests/StudioCoreTests/SceneValidatorTests.swift: fixture tests run now; validator tests are behind `#if SCENE_VALIDATOR` and `.disabled` until T014.

## Decisions (for T012/T014)
- Text slot is a nested object: `"slot": {"slot":"line","id":"l1"}`. Contract example used a flat `"slot"` string, which collides with Node.id for the line/fact `id`. Confirm with coordinator.
- Review ref drops the "PRODUCT REVIEW" heading (no fixed label in the list). Labels used: rating, pros, cons, price. Core must confirm these are in the fixed list.
- Corpus paths follow `nodes[i].key` form; totals (too many nodes/points/particles) use `nodes`.

## Next
- Run `swift test` in foreground; delete this file; rebase; push to main; tick T007 and T008 only.
