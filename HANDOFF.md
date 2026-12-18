# R-03 calibration checkpoint (Orca task_e1f65f3d3fb8)

Scope: measure all four 002 references on GPU and the Core Image software-option path, calibrate after g6's peak geometry fix, keep the 400 ms gate and T041. See T001/T002/T015/T041 and `specs/002-scene-dsl/evidence/R-03-calibration.md`.

- `fa602dc` (pre-rebase): baseline reference measurements and driver.
- Rebased on g6 `42cc2bd` and T026 `e1480f2`; this checkpoint calibrates SceneCost in place, preserves peak transforms/caps and measured heavy-case refusal, updates cost regressions, and remeasures with T026 and both Core Image modes. All four unchanged references pass the gate. The report retains the isolated 537.22 ms earlier first draw; it is not a hard-bound claim. T041 files untouched.
- Final measurement command `sh prototypes/scene-dsl/tests/calibration/run.sh --stress` succeeded; log `/tmp/camstudio-r03-calibration-t026.log`. Focused test initially caught two incorrect expected path bounds, now corrected. No command running. Live provider calls: 0.

Next: run foreground `swift build` and full `swift test`, remove this file, fetch/rebase, and push to main. If T041/T027 lands meanwhile, check integration without editing their files.
