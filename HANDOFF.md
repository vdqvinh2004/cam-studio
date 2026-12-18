# task_dee645239c6d — performance audit items 2 and 3

- Scope: `specs/002-scene-dsl/evidence/perf-audit.md` items 2–3; T025/T027/T029 and R-06. No provider calls (0).
- Baseline renderer: `f486d1c`. Added opt-in release render/encode/hash harness; baseline build and measurements are running in this worktree via task `b9ba726ce` (outputs `/tmp/cam-scene-p2-before`). Commit containing this file records that substep.
- `4a6a118` deliberately locked Quartz after overlapping antialiased draws changed pixels on this supported OS. Keep that guard until a safe narrower alternative passes. Core Image is a separate stage with an immutable source image and a shared `CIContext`.
- Scratch `/tmp/cam-p2-ci-chain.swift` measured 129,950 changed pixels with max delta 1 and global channel SSIM < 1 on a coloured gradient (both CI context options). Do not ship the fused bloom/vignette graph.
- Next: prove concurrent effect work with Quartz antialias guard retained; batch consecutive integer overlays, then implement bounded ordered look-ahead on top of the grain/encoder worker's main commit. Compare full EN/VI frame hashes and decoded frame hashes; run foreground build/test before pushing.
