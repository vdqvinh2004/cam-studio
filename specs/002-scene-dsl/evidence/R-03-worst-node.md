# R-03 worst legal node: measurements (T001)

Prototype only: `prototypes/scene-dsl/` (release build). Generators: `tests/worst/gen_worst.py` (seeded, deterministic),
runner `tests/worst/measure.py`, cost fit `tests/worst/fit.py`. Per-node and per-effect timing comes from the new
`SCENE_TRACE=1` switch; `SCENE_BUDGET=<s>` raises the prototype's 5 s between-node budget so heavy scenes can finish.

## Conditions (read before trusting numbers)

- Machine: Apple M5, 16 GB, macOS 27.0.1, 1080x1920 sRGB frame, release build, Core Graphics CPU raster.
- **The Mac was busy**: load average 8.5-11 (other agents building) during all runs. Numbers are noisy (some cases
  vary 2-3x between runs) and probably worse than an idle machine. Treat them as an upper-ish bound for this machine.
- N = 5 runs for the cap cases, N = 3 for sweeps, N = 2 for the three scenes that needed a raised budget. No M1/M2-class
  Mac was available: slower-hardware behaviour is UNVERIFIED.
- Frame total includes validate, background, upscale and effects, not the PNG write. A fixed per-frame base of about
  80-130 ms (full-canvas context, background gradient, image creation) is in every row.

## 1. Worst legal scenes under the planned caps (256 commands/path, 400 nodes, 8,000 points, 128x128 grid, 2,000 particles, 6 effects)

| scene | largest node or effect (median / worst ms) | frame total (median / worst ms) |
|---|---|---|
| A2_path256_thick_stroke | 783 / 1369 | 864 / 1474 |
| A_path256_fill_stroke | 500 / 546 | 558 / 609 |
| B_400_rects | 6 / 8 | 1911 / 2086 |
| C_400_ellipses | 17 / 19 | 2229 / 3885 |
| E_grid128 | 25 / 31 | 102 / 130 |
| F_2000_particles | 1666 / 4042 | 1865 / 4257 |
| G_effect_bloom | 21 / 75 | 124 / 190 |
| G_effect_grain | 66 / 88 | 208 / 252 |
| G_effect_posterize | 18 / 19 | 95 / 98 |
| G_effect_scanlines | 6 / 7 | 86 / 90 |
| G_effect_vignette | 11 / 13 | 99 / 109 |
| G_effects_all6 | 80 / 93 | 272 / 291 |
| J_400_text | 3 / 11 | 78 / 90 |
| K_polys256 | 124 / 160 | 2640 / 3339 |
| M_lowres_216 | 0 / 1 | 215 / 265 |
| Z_illegal_path2600 | REJECT: node[0] path: bad d or path > 256 commands | |
| D_8000_points (budget raised to 120 s) | 1364 / 1494 | 10949 / 12132 |
| H_400_gradients (budget raised) | 14 / 17 | 4588 / 5053 |
| L_combined (budget raised) | 1252 / 1404 | 9760 / 10530 |

`Z_illegal_path2600` (2,600 commands, about 7,800 points; 30 s in the earlier prototype run) is refused by the
256-command cap. D, H and L exceed the prototype's 5 s frame budget when legal, which shows a whole-frame cost gate is needed
in addition to per-element caps.

## 2. Sweeps for the cost model

| scene | largest node or effect (median / worst ms) | frame total (median / worst ms) |
|---|---|---|
| S_ellipse_x1 | 10 / 11 | 125 / 131 |
| S_gradient_x1 | 12 / 17 | 139 / 145 |
| S_particles_s10 | 340 / 479 | 707 / 868 |
| S_particles_s20 | 535 / 557 | 711 / 733 |
| S_particles_s5 | 58 / 64 | 215 / 225 |
| S_particles_s50 | 2083 / 2834 | 2285 / 3028 |
| S_path_c128_a100 | 151 / 164 | 331 / 398 |
| S_path_c128_a25 | 174 / 177 | 328 / 386 |
| S_path_c128_a50 | 301 / 472 | 642 / 693 |
| S_path_c16_a100 | 25 / 25 | 212 / 251 |
| S_path_c16_a25 | 7 / 9 | 159 / 188 |
| S_path_c16_a50 | 14 / 16 | 179 / 226 |
| S_path_c256_a100 | 1316 / 1355 | 1510 / 1519 |
| S_path_c256_a25 | 1076 / 1254 | 1189 / 1371 |
| S_path_c256_a50 | 894 / 907 | 981 / 987 |
| S_path_c256_fillonly | 69 / 70 | 142 / 146 |
| S_path_c256_strokeonly | 1104 / 1420 | 1204 / 1546 |
| S_path_c256_thinstroke | 1038 / 1174 | 1203 / 1344 |
| S_path_c32_a100 | 28 / 28 | 131 / 136 |
| S_path_c32_a25 | 11 / 12 | 112 / 117 |
| S_path_c32_a50 | 22 / 25 | 136 / 136 |
| S_path_c64_a100 | 50 / 50 | 158 / 159 |
| S_path_c64_a25 | 36 / 37 | 145 / 154 |
| S_path_c64_a50 | 54 / 56 | 172 / 179 |
| S_poly_p256_x1 | 103 / 105 | 186 / 191 |
| S_rect_x1 | 7 / 7 | 83 / 84 |

## 3. Findings

1. **Stroked paths dominate and grow faster than linearly in command count**: fill + stroke at full canvas: 16 cmds 25 ms,
   32: 28, 64: 50, 128: 151, 256: 1,316 ms (median). Stroke width (0.004 vs 0.05) and area (100% vs 25%) barely matter; the cost is in
   stroking self-intersecting cubic geometry. Fill-only 256 commands is cheap (69 ms).
2. **Two single nodes exceed the 1 s per-node allowance under the current caps**: one 256-command stroked path (0.5-1.4 s;
   worst 1,369 ms) and one particle node of 2,000 particles at size 0.5 of width (1.7 s median, 4.0 s worst). Particle
   cost grows about with size squared: 0.05 -> 58 ms, 0.1 -> 340, 0.2 -> 535, 0.5 -> 2,083 ms.
3. **Per-node cost of ordinary shapes is small** (full-canvas rect 7 ms, ellipse with stroke 10-17, gradient 12-14, text 3-11,
   128x128 grid 25, 256-point polygon with stroke 103), but 400 full-canvas nodes still take 1.9-4.6 s per frame.
4. **Effects are cheap**: bloom 21-75, grain 63-88, posterize 18, vignette 11, scanlines 6 ms; all six together about 190 ms over the base.
5. **Cooperative cancel overshoots by at most one node**: with a 0.5 s budget a 10-path scene stopped at 0.58 s; a single
   256-command node ran to completion (673 ms) under a 0.1 s budget. A node already inside Core Graphics cannot be interrupted.
6. **Per-frame base matters for the 30 s per-shot allowance**: 150 frames (5 s at 30 fps) at 130 ms base is already 19 s.
   Typical prototype shots (45-182 nodes) drew in 73-128 ms per frame earlier on a quieter machine.

## 4. First-fit cost model (ms per frame on this Mac, loaded)

`130 base + sum(node) + sum(effect)`; node = `12 x area` for rect, ellipse, gradient, image (area = covered canvas fraction);
polygon `+ 0.4 x points`; stroked path `+ 15 + 0.02 x commands^2`; fill-only path `+ 0.22 x commands`; pixel grid
`0.0015 x cells`; particles `count x 0.20 x (size/0.1)^2`; text `0.5`; effects bloom 100, grain 110, posterize 25,
vignette 20, scanlines 12. `tests/worst/fit.py` checks it against the tables above: 11 of 45 scenes are underestimated, the
worst by about 35% (small-path rows dominated by noise). Apply a x1.5 safety factor at the gate. This is a first fit from
one machine and one geometry family (random cubic paths), not a validated model.

## Not verified

M1-class or idle-machine timings; memory use; other geometry families (dense short segments, quadratic-only paths); GPU effect
variance (R-06); main-thread responsiveness under a real worker (design only).
