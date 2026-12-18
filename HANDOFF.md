# Handoff — T061

Task ID: T061. Provider characterPropose over text runner; no live calls (count: 0).

## Spec line
T061: implement `characterPropose` over the text runner and append it to `contracts/authoring-and-critic.md` (FR-015).

## Done
- Added `Sources/StudioProviders/CharacterPropose.swift`: one-call `CharacterPropose` service, exact bounded-choice prompt/schema from `CharacterBase.host`, Core `CharacterDefinition.validate()` enforcement, closed-shape reply decoded as data only, `ProviderPurpose.characterPropose`, separate `ProviderOperation` builder and one-use consent via existing text runner/qualification.
- Added `ProviderPurpose.characterPropose` case to `ProviderRoute.swift` (existing purposes unchanged).
- Updated `contracts/authoring-and-critic.md` with the characterPropose row and separate-approval/one-call section.
- Enabled all T061 tests in `Tests/StudioProvidersTests/CharacterProposeTests.swift` (one fake child call, schema/prompt bounded choices, out-of-range/extra-key refusals, separate/one-use consent).
- Ticked T061 in `specs/002-scene-dsl/tasks.md`.

## Next step
- Run `swift build` and full foreground `swift test`; remove `HANDOFF.md`; amend commit; `git fetch && git rebase origin/main` (rebase often for concurrent ProviderRoute edits); `git push origin HEAD:main`; send `worker_done`.

## Decisions
- Standalone `CharacterPropose` type in new file per task; did not touch `SceneAuthoring.swift`.
- Uses existing `.text` capability and text runner; no new capability/CLI flag.
- Exposed `CharacterPropose.operation(...)` and `CharacterPropose.characterPropose(...)` for T062.
