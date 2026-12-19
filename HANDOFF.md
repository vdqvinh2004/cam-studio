# HANDOFF — T014

- Task: T014 (CLI join) wire read-only handlers into `Sources/StudioCLI/Main.swift`; prove full fixture flow and all non-mutating exits in `Tests/StudioCLITests/SceneCLIFlowTests.swift`.
- Spec lines: FR-001–FR-004, FR-011, SC-001, SC-002; contracts/cli.md; quickstart.md.
- Done: Main wires context/schema/validate/lint/render preview with package-visible synthetic released-style injection defaulting to empty; new SceneCLIFlowTests covers full fixture flow (context, schema, validate, lint, EN/VI candidate preview, accepted preview, package unchanged) plus exits 0/1/2/3/5/6 and package/edition refusals. Focused `swift test --filter SceneCLIFlowTests` passed (4 tests).
- Next: foreground `swift build` and full `swift test`; fetch/rebase onto parallel review-10 fixes (CLIPath/preview publication and context/lint target) when they land; re-run tests; remove HANDOFF; push to main.
- Decisions: synthetic release evidence enters only via internal `CLIDispatch.run(releasedStyles:)` default-empty parameter, never a CLI flag/env var; production catalog remains empty.
- Live provider calls: 0.
