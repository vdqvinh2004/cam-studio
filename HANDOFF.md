# HANDOFF (task_2c00a55ff3a4: 002 T001 + T002, R-03 spike)

- Spec lines: specs/002-scene-dsl/tasks.md T001, T002; research R-03. Only tick T001/T002 in tasks.md.
- Done: prototype trace (SCENE_TRACE, SCENE_BUDGET env) + generators `prototypes/scene-dsl/tests/worst/{gen_worst,measure,fit}.py`; measurements taken (M5, 16 GB, load avg ~9-11 from other agents).
- Next: write specs/002-scene-dsl/evidence/R-03-worst-node.md (T001) and R-03-decision.md (T002); tick T001/T002; investigate StudioProvidersTests failure seen in full `swift test` (my change touches only prototypes/); remove this file; rebase; push HEAD:main; worker_done.
- Decision so far: NO render helper. Tighten caps (path 64 cmds, particle size 0.08), cost gate with measured model, cooperative cancel between nodes.
- Live provider calls used: 0.
