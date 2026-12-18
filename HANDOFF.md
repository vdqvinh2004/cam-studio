# Handoff — task_541f3ace7349

Task: T061 half of review-3 finding 10 — add CharacterPropose Claude structured_output positive-path test and oversized-request consent guard/test. Part (2) App export character forwarding/tests waits for g1 Media plumbing commit on origin/main (not landed at start as of origin/main f389685). No live calls (count: 0).

## Done
- `Sources/StudioProviders/CharacterPropose.swift`: refuse empty or >64 KiB prompt before qualification/consent consumption, matching SceneAuthoring's guard; returns `.invalidOutput(at: "stdin", rule: "character prompt must be 1 to 64 KiB")`.
- `Tests/StudioProvidersTests/CharacterProposeTests.swift`: added `characterClaudeEnvelope`, optional captured arguments, provider-parameterized qualification helper, Claude structured_output positive test (one fake child call, bounded schema via `--json-schema`, prompt request), and oversized-request test proving both attempts report invalidOutput and no child launch (consent not consumed).
- `swift test --filter CharacterProposeTests` passed (8 tests/1 suite).

## Next step
- Run foreground `swift build` and full `swift test`; remove `HANDOFF.md`; conventional commit; fetch/rebase origin/main; check if g1 Media plumbing landed on origin/main (if yes do part 2 App forwarding + export scene character test; if not report pending); push HEAD:main; worker_done.
