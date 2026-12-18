# T083 measurements: target Mac, shipping render/export path

Measured 2026-12-18 09:09–09:14 UTC at commit
`acbedc1193994ae9196e2b9b1551525c3ccc3eef`.

## Machine and build

- Apple M5 (Mac17,3), 10 cores, 16 GB RAM, macOS 27.0.1 (26A434), Darwin 27.0.0 arm64,
  Swift 6.4.2.
- Release driver (`swiftc -O -swift-version 6 -parse-as-library`) compiled against the shipping
  `Sources/StudioMedia/*.swift` and StudioCore/StudioLoudness release objects; no provider calls.
- The host was busy with concurrent work: `vm.loadavg` was 15.24–44.51 during these runs (the
  load average printed with each row is from immediately before that row). Timings are a single
  run on a contended host; repeat the scripts for uncontended samples.

## Reproduction scripts

Each invocation takes roughly one minute (including its local driver build); no long sample loop
is hidden in the scripts.

```sh
sh prototypes/scene-dsl/tests/measurements/frame-draw.sh
sh prototypes/scene-dsl/tests/measurements/shot-export.sh pixel en
sh prototypes/scene-dsl/tests/measurements/shot-export.sh flat en
sh prototypes/scene-dsl/tests/measurements/shot-export.sh motion en
sh prototypes/scene-dsl/tests/measurements/shot-export.sh review en
sh prototypes/scene-dsl/tests/measurements/shot-export.sh review vi
```

- **Frame draw**: `SceneRenderer.render` of the committed Core reference scene with the Media
  `slot-text.json` inputs. One unmeasured warm-up draw, then static scenes repeat ten times at
  `t = 0`; motion sweeps all 150 frames of the 5 s / 30 fps target (`t = frame / 149`). Times are
  wall-clock call durations including shipping validation, painting and effects.
- **5 s shot export**: `ReviewExport.renderShot` for a video-only 150-frame scene shot
  (`range 0..<150`, 1080 × 1920, 30 fps, H.264) with the scene's 150-frame camera keyframes.
  Time includes drawing, encoding, structural verification and reading the movie back. Each row
  runs in a fresh process.
- **Peak memory**: process peak resident set size from `getrusage(RUSAGE_SELF).ru_maxrss` after
  the export in that fresh process (bytes; MiB shown as bytes / 1,048,576).

## Results

| Style | Edition | Frame samples | Frame median (ms) | Frame worst (ms) | 5 s shot export (s) | Peak RSS (bytes) | Peak RSS (MiB) |
|---|---|---|---:|---:|---:|---:|---:|
| Pixel | EN | 10 repeats | 55.127 | 69.541 | 7.4069 | 1,675,640,832 | 1,598.0 |
| Flat | EN | 10 repeats | 235.448 | 313.553 | 19.9854 | 917,225,472 | 874.7 |
| Motion | EN | 150-frame sweep | 154.326 | 351.744 (at t = 0.0067) | 20.6912 | 991,559,680 | 945.6 |
| Review | EN | 10 repeats | 135.220 | 146.595 | 18.1603 | 1,031,798,784 | 984.0 |
| Review | VI | 10 repeats | 143.579 | 153.623 | 21.8710 | 809,828,352 | 772.3 |

Raw driver output (hash is the produced shot movie digest):

```text
Frame draw measurement on Mac17,3 (Darwin arm64, 2026-12-18T09:09:26Z)
Load averages: { 44.51 34.18 26.85 }
Commit: acbedc1193994ae9196e2b9b1551525c3ccc3eef
frame-draw style=pixel language=en mode=repeat10 draws=10 median_ms=55.127 worst_ms=69.541 worst_t=0.0000
frame-draw style=flat language=en mode=repeat10 draws=10 median_ms=235.448 worst_ms=313.553 worst_t=0.0000
frame-draw style=motion language=en mode=sweep150 draws=150 median_ms=154.326 worst_ms=351.744 worst_t=0.0067
frame-draw style=review language=en mode=repeat10 draws=10 median_ms=135.220 worst_ms=146.595 worst_t=0.0000
frame-draw style=review language=vi mode=repeat10 draws=10 median_ms=143.579 worst_ms=153.623 worst_t=0.0000

shot-export pixel  en: load 25.25/30.93/26.16 seconds=7.4069  peak_rss_bytes=1675640832 movie_bytes=365164  digest=77d677209c5dca09f50691c2d15d8392562ecc17d3dab2f37c7309823ce6fdda
shot-export flat   en: load 27.57/30.49/26.28 seconds=19.9854 peak_rss_bytes=917225472  movie_bytes=1057022 digest=58216defbdf97b59482ce03997eff4c362c932459daaca03f2d40ee20304113b
shot-export motion en: load 25.21/29.07/26.02 seconds=20.6912 peak_rss_bytes=991559680  movie_bytes=3573455 digest=2a8a9ce6123c4ae9f6cfb1be55123b8a12d04bee23377ef1ee43e1645b27d417
shot-export review en: load 16.96/26.13/25.12 seconds=18.1603 peak_rss_bytes=1031798784 movie_bytes=1459881 digest=4ecec1c6a2720fa6dc131093246b23dc29be853dd5e78ee6fc3cc7c6b9164ca2
shot-export review vi: load 15.24/23.86/24.33 seconds=21.8710 peak_rss_bytes=809828352  movie_bytes=1466544 digest=b4aaeda0c46a247f6d7415404c74a0590c209b560eeee08d66727f71dd9538a3
```

## SC-004 / SC-005 reading

- **SC-004**: on this run every reference style's median frame draw was 55–235 ms and worst
  frame draw was 70–352 ms, below the 0.5 s typical-frame target; the 5 s shot export was
  7.4–21.9 s, below the 60 s typical-case target. These are typical-reference measurements on a
  busy host, not a hard real-time guarantee; the 1 s/5 s/90 s hard allowances and cost gate stay
  in force.
- **SC-005**: determinism was checked separately by the existing shipping test
  `SceneRendererTests/fullReferencesRepeat` (ten draws per reference style produce identical
  pixels); the measurement scripts recorded timings, not a new pixel-identity comparison.

## SceneCost note

`R-03-calibration.md` was still being updated by a calibration worker while T083 ran.
`SceneCost` coefficients and the derived admission estimates may change after this file; the
wall-clock, export and RSS values above are tied to commit
`acbedc1193994ae9196e2b9b1551525c3ccc3eef` and do not pin or re-calibrate those coefficients.

## Unverified here

Marked unverified in this T083 record (not measured by these scripts): worst legal node timings
under the caps (T001 / `R-03-worst-node.md`), GPU versus software effect equality (T005 /
`R-06-determinism.md`), low-contention or colder-host timings, slower/older Macs, a full 30 s
export with audio (only the video-only 5 s shot render was timed here), final-export peak memory
(only standalone shot-process RSS was measured), and arbitrary 200-node worst-case scenes beyond
the committed reference fixtures.
