# Scene contract repair handoff

- Task `task_c4c8dc961464`, dispatch `ctx_33fe2a6406f1`; spec 002 T019, T043, T051, T075, FR-003/011/013 and OD-2.
- Base `e159411` (`origin/main`). Diagnosed divergence: `08c2696` restricts particle presets to `scatter` or omission in Core; `0aacdd3` still advertises free-form `preset`, and drops nonportable schema bounds without carrying all of them into stdin. `8a26cb3` binds qualification to both schema and spec. Both the provider batch (used by the trial) and app approval batch build repair prompts.
- The partial `pixel-claude.json` named in the dispatch was not present in this checkout or Git history; trial counts are from the dispatch. No raw replies copied.
- Diagnosis checkpoint `858abb2`; implementation and regression tests checkpoint `786166f`. Closed preset schema, model-facing bounds and cost guidance, exact nested paths, grouped repairs. Added Core boundary/enum checks, offline Claude replay and App prompt assertions.
- Foreground build passed after fixing the lowres string. First full test passed Core, Providers and Media; three CamStudio tests used the old repair instruction as a fake-child selector. Preserved that selector and asserted the new trial paths/ranges.
- Next: squash this task's WIP commits without HANDOFF, rebase to `origin/main`, rerun foreground build and full tests (opt-in live variables unset), then push.
- Live provider calls used: 0, cap: 0. Do not run the new qualification call.
