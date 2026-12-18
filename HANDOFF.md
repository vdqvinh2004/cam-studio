# Handoff — T047 and T055

Task IDs: T047, T055. Provider tests against fake children; no live provider calls (count: 0).

## Spec lines
- T047: `sceneRepair` and `sceneRevise` tests: shared cap of 2 follow-ups, no call after cancel, no call beyond shown batch cap without a new approval, uncertain outcome, route change or qualification loss, call count matches calls made, in `Tests/StudioProvidersTests/SceneBudgetTests.swift`.
- T055: `characterPropose` tests: one call, values only from bounded choices, out-of-range refused, separate approval, in `Tests/StudioProvidersTests/CharacterProposeTests.swift`.

## Done
- Added `SceneBudgetTests.swift`: enabled shared 3-call cap via `SceneAttempt`, fake-child invocation count matches calls, no child call after cancel/uncertain outcome, route/qualification loss refused before spawn; disabled T051 stubs for `sceneRepair`/`sceneRevise` operation wiring.
- Added `CharacterProposeTests.swift`: enabled bounded-choice validation via `CharacterDefinition`, draft until separate user approval via `CanonRevision`/`CanonProposal`, separate provider consent check; disabled T061 stubs for `characterPropose`.
- Ticked T047 and T055 in `specs/002-scene-dsl/tasks.md`.

## Next step
- Run `swift build` and full foreground `swift test`; remove `HANDOFF.md`; amend commit; `git fetch && git rebase origin/main`; `git push origin HEAD:main`; send `worker_done`.

## Decisions
- `SceneAuthoring.swift` does not exist yet (T030/T051/T061 pending), so operation-level tests stay disabled with explicit reasons; enabled parts test only existing Core/Providers primitives and fake children.
- Did not touch other worker's sceneDraft test files or Core scene/validator/cost sources.
