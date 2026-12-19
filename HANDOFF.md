# HANDOFF — T006

Task ID: task_8322d30edee5 (T006 only)
Spec lines: `specs/003-agent-cli-scenes/tasks.md` T006 (FR-004, FR-011, SC-002), `contracts/cli.md` input/IO rules, Constitution 2.2.0.

## Done

- Added `Tests/StudioCLITests` test target to `Package.swift`.
- Implemented `Sources/StudioCLI/CLIPath.swift`: bounded file/stdin SceneV1 input (128 KiB, 30 s deadline, poll-based pipe reads, regular-file stability and ancestor recheck) and no-replace external PNG publication (0600 private sibling stage, package-dir refusal, symlink/ancestor validation, `renameatx_np` `RENAME_EXCL`).
- Added `Tests/StudioCLITests/CLIPathTests.swift` covering oversized file/piped input, stdin/file boundary, deadline, symlinks/ancestor substitution, unsafe input/output types, existing target, package destination, private staging, no-replace race, and cleanup. Focused `swift test --filter CLIPathTests` passed (9 tests).
- No live provider calls, no app launch. Working tree includes uncommitted work; commit/push this WIP next.

## Next step

Commit this WIP, then run foreground `swift build` and full `swift test`, tick T006 in `Tasks.md`, delete HANDOFF, fetch/rebase origin/main carefully (T005/T012 etc. may add `StudioCLITests` target or depend on `CLIPath`), and push to main.

## Decisions / notes

- `CLIPath.Issue` exposes contract-shaped cases so T005/T012 handlers can map to `CommandError.code`.
- Paths are walked component-by-component with `openat` + `O_NOFOLLOW`; `/var` and `/tmp` are system symlinks, so tests use `/private/tmp` (literal contract rule refuses symlink components).
- `beforeReading` / `beforePublish` test hooks are default-no-op closure parameters for deterministic race/deadline/staging tests.
- `Package.swift` adds `.testTarget(name: "StudioCLITests", dependencies: ["StudioCLI", "StudioProject"])`; another worker adding the same line needs a trivial rebase resolution.
