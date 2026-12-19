# HANDOFF — cs-003-T005

- Task: T005 [P] (CLI + Project) After T004, status/exit golden tests in `Tests/StudioCLITests/EnvelopeTests.swift`; shared envelope and bounded/redacted errors in `Sources/StudioProject/CLIEnvelope.swift`; command dispatch in `Sources/StudioCLI/Main.swift` (FR-001, FR-011, SC-002).
- Spec lines followed: `specs/003-agent-cli-scenes/tasks.md` T005, `contracts/cli.md` invocation/exit table/limits, `data-model.md` CLI results, constitution 2.2.0.
- Done so far (uncommitted WIP):
  - Added `Tests/StudioCLITests/EnvelopeTests.swift` (12 tests) covering golden envelopes, all exit codes, issue cap/sanitization, output bound, redacted dispatch, and one subprocess invocation.
  - Added `Sources/StudioProject/CLIEnvelope.swift`: `CommandCode`, `Issue` (sanitization + null limit), `CommandError` (cap 64), `Envelope` (8 MiB bound, failure fallback).
  - Replaced placeholder `Sources/StudioCLI/Main.swift` with `--json` parsing/dispatch shell, injectable handlers, fixed stderr diagnostics, no user text.
  - Added `StudioCLITests` test target in `Package.swift`.
  - Focused `swift test --filter EnvelopeTests` passed (12/12).
- Next step: tick T005 in `specs/003-agent-cli-scenes/tasks.md`, run foreground `swift build` and full `swift test`, then commit/rebase/push to `main`.
- Open decisions: `Envelope` encodes sorted compact keys with a trailing newline; `dispatch(_:)` is the seam future CLI command tasks wire into.
- Live provider calls used: 0.
