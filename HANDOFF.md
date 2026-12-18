# Handoff: task_2334a63b8851 (T042, T085)

- Spec lines: `specs/002-scene-dsl/tasks.md` T042, T085.
- Done: T042 ticked with note 'not needed per R-03'. T085 checker `scripts/check-release-scene.py` wired into `scripts/release.sh` before staging, plus `scripts/test-release-scene-checks.sh` proving style failures, provenance failures, third-party pack failure and pass cases with temp fixtures. Self-test passes.
- Next: run `swift build` and full `swift test` in foreground, remove HANDOFF.md, fetch/rebase origin/main, push HEAD:main, send worker_done.
- Live provider calls used: 0.
