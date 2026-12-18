# R-03 calibration checkpoint (Orca task_e1f65f3d3fb8)

Scope: measure all four 002 reference scenes on this Mac with GPU and Core Image software-option paths, calibrate only after the g6 peak geometry fix lands on origin/main, keep the 400 ms gate and T041. See T001/T002/T015/T041 and R-03 evidence.

This checkpoint adds the release native timing driver (`sh prototypes/scene-dsl/tests/calibration/run.sh`) and the baseline repeat table in `specs/002-scene-dsl/evidence/R-03-calibration.md`. All reference frames were well below the estimate; preserve art unless cap validation later proves otherwise. Raw baseline: `/tmp/camstudio-r03-calibration-first.log`. Stress probes bounded to 16-node prefixes and three repeats after an older full-size stress test exceeded the command timeout; no command is running. No edits to SceneCost yet. Live provider calls: 0.

Next: measure controlled stress, check the g6 peak commit and rebase, fit conservative primitive/effect rates while preserving the heavy rejection cases, rerun references with new estimates, update evidence, then foreground build/test and push.
