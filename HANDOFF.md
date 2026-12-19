# HANDOFF — T009 (Media lane)

## Task

T009 [P] [US1] (Media) After T007, test frame/time mapping, grade, edition, cost and cancellation
first in `Tests/StudioMediaTests/SceneCLIPreviewTests.swift`; add the guarded one-frame entry point
to `Sources/StudioMedia/ShotRenderer.swift`, reusing the production scene clock and grade path
(FR-003, FR-004, SC-001, SC-002).

Follows spec 003 (`specs/003-agent-cli-scenes/`), constitution 2.2.0, contracts/cli.md preview row.

## State

- Started on branch `vdqvinh2004/cs-003-T009` at `5f3a41c` (origin/main has T004/T007/T008).
- Added `Tests/StudioMediaTests/SceneCLIPreviewTests.swift` (failing first) and
  `ShotRenderer.PreviewFrame` / `Prepared.previewFrame(time:shotClock:)` + `Issue.invalidTime`.
  Focused `swift test --filter SceneCLIPreviewTests` passed: 6 tests.
- T009 ticked in `specs/003-agent-cli-scenes/tasks.md`.

## Next step

Foreground `swift build` and full `swift test`; then update HANDOFF/commit WIP, delete HANDOFF,
`git fetch && git rebase origin/main`, and `git push origin HEAD:main`.

## Decisions

- One-frame entry point is a public method on `ShotRenderer.Prepared`, returning image, sampled
  shot-relative frame and requested time. Caller (T013 CLI) prepares the shot for the edition.
- Default time 0.5; mapping `Int((time * Double(count - 1)).rounded())` (ties toward later).
- Cancellation check at entry/after draw; deadline via supplied/created `SceneDeadline.ShotClock`.

## Live provider calls

0 (none permitted).
