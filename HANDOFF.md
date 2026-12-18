# HANDOFF (task_a0a16adf879b)
- Done: 90 s per-shot limit recorded in spec/plan/render+schema contracts (commit 44e0fd8). Flake root cause found (flock held after close while another thread posix_spawns), fix in ProviderProcess.swift (LOCK_UN before close), regression test AdmissionRaceTests.swift, evidence specs/002-scene-dsl/evidence/providers-flake.md.
- Next: full `swift test` foreground, delete this file, rebase, push HEAD:main, worker_done (2 lines).
- Live provider calls used: 0.
