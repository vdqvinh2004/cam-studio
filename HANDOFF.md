# Handoff: task_f0fa1bb630c9

- Scope: review 4 findings 1 and 16 at `2f2084c`, App package I/O (001 T007/T011; interrupted save must not replace the last good package).
- Regression checkpoint: same-size changed disk bytes produce a successful save that cannot reopen; missing/empty leaves are refused; bad snapshot bytes are hidden by a good disk clone. Foreground focused Red: `/tmp/cs-review4-save-red.A5WNUX`. The real subprocess SIGKILL just before publish already leaves the original intact; retain that coverage.
- Checkpoint `8d0470d` carries the failing inputs and original pre-publish SIGKILL test. This checkpoint adds bounded verified clone/full-write fallback, reopens successful saves, and adds a genuine SIGKILL during partial writing as well as before rename. Foreground `swift test --filter PackageIOTests` passed all 19 tests; evidence is in `specs/002-scene-dsl/evidence/review-4-package-save.md`.
- Next: squash both findings into a final commit without this handoff, rebase on current origin/main, run foreground full build/test and push main. No command is running.
- Live provider calls: 0.
