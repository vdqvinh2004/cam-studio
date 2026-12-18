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

Sampled motion times were 0.3356 (GPU) and 0.2550 (software option); this identifies a workload to redraw, not a claim that one instant is intrinsically slowest. Even the largest measured draw (185.02 ms) fits the existing 400 ms threshold. Do not slim the art based on the old estimate alone. Calibration must still reject genuinely expensive geometry.

Reproduce from the repository root:

```sh
sh prototypes/scene-dsl/tests/calibration/run.sh
sh prototypes/scene-dsl/tests/calibration/run.sh --stress-only
```
