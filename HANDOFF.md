# T010 — `context` and `scene schema`

Task ID: `task_c5f6a0d26f52` (spec 003, T010).

Spec lines followed: tasks.md T010, contracts/cli.md `context PKG [--episode ID]` and `scene schema [--spec]`, FR-001–FR-003, SC-001.

## Done

- Added `Sources/StudioCLI/ContextCommand.swift`: strict argument parsing, bounded local package path validation (no symlink components, newline-free JSON envelope, local volume, identity recheck), mapping of `SceneProjectContext.Issue` and `CLIPath.Issue` to v1 codes, and schema payload encoding `SceneSchema.jsonSchema` / `SceneSchema.specText`.
- Wired `context` and `scene schema` in `Sources/StudioCLI/Main.swift` so subprocess cases work; remaining routes stay unwired for T014.
- Added `Tests/StudioCLITests/ContextCommandTests.swift`: schema parity with optional spec, omitted/default last-episode context, explicit and missing episode, malformed UUID, symlink package refusal, injected released-style evidence.
- Ticked T010 in `specs/003-agent-cli-scenes/tasks.md`.

## Next step

Run foreground `swift build` and full `swift test`, remove this file, rebase on `origin/main`, push `HEAD:main`.

## Decisions / open questions

- Context passes injected `releasedStyles` (default empty); no production release evidence lives in `StudioCLI` yet. Subprocess schema parity uses JSONSerialization canonical comparison against Core's dictionary.
- Full test suite not yet run; focused `ContextCommandTests` passed (4 tests).

## Live provider calls

None.
