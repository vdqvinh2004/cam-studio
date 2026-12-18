# T084 D1 handoff

- Task `task_0ff4d0659f5d`; `specs/002-scene-dsl/tasks.md` T084, `evidence/ui-qa.md` D1 (native AX query after Add Scene Shot / Approve).
- Base `c23aa50`. Inherited uncommitted bisection in `SceneShotView.swift`, temporary DEBUG QA host and prototype regression test. The recorded crash and local diagnostics agree on recursive SwiftUI/AppKit AX label resolution. No fix claimed yet.
- Next: isolate the earliest offending node with the native Cua fixture; verify a minimal fix red/green, host the candidate in an `NSHostingView` regression, and save one native screenshot. Strip fixture injection before merging, run foreground `swift build` and full `swift test`, rebase and push.
- Decisions: no changes to provider Settings; preserve source labels and working scene interactions. No live provider calls (0/0). No commands running.
