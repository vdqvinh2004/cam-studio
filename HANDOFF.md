# Handoff: task_f0fa1bb630c9

- Scope: review 4 findings 1 and 16 at `2f2084c`, App package I/O (001 T007/T011; interrupted save must not replace the last good package).
- Regression checkpoint: same-size changed disk bytes produce a successful save that cannot reopen; missing/empty leaves are refused; bad snapshot bytes are hidden by a good disk clone. Foreground focused Red: `/tmp/cs-review4-save-red.A5WNUX`. The real subprocess SIGKILL just before publish already leaves the original intact; retain that coverage.
- Next: validate the authoritative snapshot and compare each bounded staged clone with its verified bytes. Full-write on rejected/missing clone; still refuse bad metadata, unknown layout and stale token. Reopen every successful package in these tests, document process crash vs. power-loss limits, run foreground build/full tests, and push main. No command is running.
- Live provider calls: 0.
