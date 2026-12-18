# R-03 calibration: reference frame timing

## Baseline measurements

Apple M5, Mac17,3, 16 GB, macOS 27.0.1 (26A434); optimized build. Load average before measurement was 12.0 / 22.3 / 27.7. The driver uses committed T020 scenes, StudioCore's typed scene/estimate, the T025 primitive raster code, and the T028 motion evaluator. The existing R-06 prototype's native paths supply text fit, sprite grid, seeded particles and effects while T026/T027 shipping integration is pending. Timings include real 1080 × 1920 sRGB pixels, nearest upscale and synchronous Core Image readback. They exclude JSON validation, PNG encoding, video/export, deadlines, and provider calls. One test context is reused for each mode; the software option still reported Metal with low priority on this Mac, so this is not a CPU-only comparison.

For static references the only frame was measured ten times. For motion, a 150-frame 5 s/30 fps sweep picks the slowest observed instant per mode, then redraws it ten times. Separate EN and VI measurements cover the review layout. Milliseconds; `scan max` is not included in the ten-repeat range. Estimates here are pre-peak-model and include its 1.5× safety factor.

| Reference | T015 estimate | GPU 10-draw median / worst | Software-option 10-draw median / worst | GPU / software scan max |
|---|---:|---:|---:|---:|
| Pixel | 452.29 | 29.19 / 31.31 | 26.69 / 30.30 | 26.81 / 25.61 |
| Flat | 1,526.62 | 62.76 / 70.45 | 86.33 / 185.02 | 62.43 / 81.46 |
| Motion | 1,491.00 | 71.54 / 80.01 | 48.57 / 48.96 | 87.60 / 87.10 |
| Review EN | 923.88 | 78.84 / 120.72 | 47.94 / 57.42 | 91.21 / 48.24 |
| Review VI | 923.88 | 64.16 / 68.63 | 61.43 / 68.64 | 68.73 / 54.06 |

Sampled motion times were 0.3356 (GPU) and 0.2550 (software option). This identifies a workload to redraw, not a claim that one instant is intrinsically slowest. The old margin-adjusted estimates were 7.7–17.0× the largest repeat/sweep draw for their scene. In flat and motion, most paths have two or three commands; the old model charged every stroked path both a 15 ms floor and a full-canvas area fee.

## Decision and tuned coefficients

Recalibrate rather than change the reference art. Build on the g6 full-shot geometry model (`42cc2bd`): retain peak camera scale, peak animated dimensions and particle transforms. Short paths now use the bounding envelope of all endpoints and Bézier controls, expanded by stroke width and peak scale. Until the raster defines path dimension/size-track semantics, those tracks still pay full-canvas area. A quadratic command term remains for expensive self-crossing strokes.

| Component | Before | After and basis (ms before the 1.5× margin) |
|---|---:|---|
| Per-frame base | 130 | **50**; normal measured base was usually 5–25, with observed 45–47 ms in slow reference repeats in the baseline and T026 runs. This is not a scheduler bound. |
| Rect/image/character, gradient/ellipse | 12 × area | **16, 20 × area** respectively; the dense probes drew full-screen rectangles/gradients in up to 14.42/17.68 ms per node in the initial controlled stress pass. Image/character are not measured here; don't discount them. |
| Polygon | 12 × area + 0.4 × points | **16 × area + 0.4 × points**; retain the vertex rate. |
| Path | 12 (full canvas) + 0.22 × commands (fill) or 15 + 0.02 × commands² (stroke) | **16 × peak area + 0.3 × commands** (fill), or **16 × peak area + 0.7 × commands + 0.024 × commands²** (stroke). Short outlines lose the false floor; a dense 64-command full-extent stroke costs 159.10 ms before margin. |
| Text, grid, particles | 0.5; 0.0015 × cells; 0.20 × count × (size/0.1)² | **0.7** for T026 layout; grid and particle rates unchanged, including peak particle transforms. |
| Vignette, grain, scanlines, bloom, posterize | 20 / 110 / 12 / 100 / 25 | **42 / 55 / 12 / 50 / 25**. The controlled single-effect sweeps peaked at 46.17 / 45.92 / 8.36 / 39.12 / 36.94 ms over the runs. The 1.5× allowance covers those samples; parallel system work can cause larger stage-level excursions. |

**Keep the 400 ms frame gate, 250 ms node gate, 1.5× margin, structural caps and T041 watchdog.** This is priced work, not a guarantee about wall-clock under OS/Metal contention. One earlier run with prototype effects had a 537.22 ms first GPU motion draw (outside the ten repeats); its 150-frame sweep and repeat worst were 197.92 and 93.72 ms. Subsequent runs did not reproduce that excursion; its cause was not isolated. Do not infer a hard runtime bound or disable the watchdog; there is no evidence that changing the art would remove it.

## Recheck with the calibrated cost and T025–T028 native passes

Same Mac/OS, load averages 22.6 / 26.4 / 27.9 before launch. The driver now uses actual T025/T026 drawing, T027 effects (including pixel readback) and T028 motion math. The GPU motion sweep picked t = 0.1275 and the software-option sweep picked 0.8792. This is draw-stage evidence, not an integrated T029 export test.

| Reference | Peak SceneCost raw / with margin | GPU 10-draw median / worst | Software-option 10-draw median / worst | GPU / software scan max |
|---|---:|---:|---:|---:|
| Pixel | 204.08 / 306.12 | 22.95 / 26.20 | 30.88 / 34.34 | 23.14 / 31.75 |
| Flat | 251.05 / 376.58 | 98.52 / 122.29 | 91.06 / 110.74 | 93.24 / 120.80 |
| Motion | 263.31 / 394.97 | 84.70 / 113.12 | 94.71 / 111.51 | 162.37 / 135.96 |
| Review EN | 263.56 / 395.34 | 89.55 / 93.16 | 103.26 / 116.88 | 82.44 / 93.98 |
| Review VI | 263.56 / 395.34 | 97.09 / 113.45 | 86.08 / 91.80 | 90.36 / 93.24 |

All four unchanged references now pass SceneCost. Earlier intermediate measurements with prototype effects peaked at 198.67 ms for flat, 207.98 ms in motion's sweep and 296.65 ms for review VI, also below their calibrated estimates. The combined-workload grain and vignette phases reached 129.52 and 78.96 ms in that review draw. Margin varies by workload and the GPU/software option: neither mode consistently wins.

Controlled stress retains the failure boundary. Below are worst full draws across three samples per mode on legal-sized prefixes of the T001 fixtures, and the chosen policy. The original oversized paths are clipped to 64 commands in the harness; the particle radius is capped to 0.08. These are timing inputs only, never revisions of the four references.

| Stress case | GPU / software worst draw (ms) | Estimated frame with margin (ms) | Gate |
|---|---:|---:|---|
| 1 dense stroked 64-command path | 63.34 / 37.90 | 313.66 | admit |
| 16 full-frame rects | 146.04 / 88.35 | 459.00 | refuse |
| 16 full-frame ellipses | 127.02 / 89.45 | 555.00 | refuse |
| Dense path mix (10) | 471.61 / 324.65 | 2,461.56 | refuse |
| 128 × 128 grid | 34.62 / 26.03 | 111.86 | admit |
| 2,000 particles at cap | 91.48 / 67.77 | 459.00; 256.00 per node | refuse |
| 16 full-frame gradients | 230.62 / 150.33 | 555.00 | refuse |
| 2 dense 256-vertex polygons | 287.74 / 152.90 | 430.20 | refuse |

A preceding stress pass during heavier load produced additional outliers, including 694.10 ms inside the already-refused particle node and 1,845.59 ms for the refused dense path mix. The model rejects those workloads before drawing; unmeasured media decoding, cold startup, general concurrent load, and slower Macs still need qualification. Admitting the references does not certify full export latency or cross-machine determinism.

Reproduce from the repository root:

```sh
sh prototypes/scene-dsl/tests/calibration/run.sh
sh prototypes/scene-dsl/tests/calibration/run.sh --stress-only
```
