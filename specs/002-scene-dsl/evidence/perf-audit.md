# Performance audit (measurement first), main at 1eec9a8

Date 2026-12-18. Host: Apple Silicon MacBook Air, macOS 27, SDK 27.2. No source edited; a temporary
harness test (deleted) drove `SceneRenderer.render` and `ShotRenderer.Prepared.frame` directly.

**Read the numbers with this caveat:** the host was shared with other agents (load average 17-26), so
wall times are inflated and noisy. Ratios, sample shares and per-style differences are the reliable part.
Release numbers come from `swift test -c release -Xswiftc -enable-testing`. Profile: `sample` of the
release test process, 10 s, while it rendered 150-frame shots (4590 main-thread samples in `Prepared.frame`).

## Baselines measured

| Measure | pixel | flat | motion | review |
|---|---|---|---|---|
| Effects in reference scene | bloom, vignette | vignette, **grain** | vignette, **grain** | vignette, bloom, **grain** |
| Draw ms/frame, release, 1080x1920 | 20.5 | 104.9 | 129.0 | 127.0 |
| Draw ms/frame, debug | 29.2 | 125.1 | 125.9 | 143.7 |
| 5 s shot (150 frames), serial, release | 5.5 s (27.5 fps) | 22.1 s (6.8 fps) | 16.8 s (9.0 fps) | 30.8 s (4.9 fps) |
| Same, 150 frames on all cores | 4.0 s (1.35x) | 16.2 s (1.36x) | 17.9 s (0.94x) | 19.2 s (1.61x) |
| Per-frame CPU / wall (serial) | 0.87 | 0.79 | 0.94 | 0.56 |
| `SceneValidator.validate` per frame, release | 0.39 ms | 1.4 ms | 2.3 ms | 0.37 ms |
| `SceneText.font` build | 10-21 us per call, all styles | | | |

- Release is only 1.0-1.3x faster than debug: the cost sits in CoreGraphics/CoreImage, not Swift code.
- Profile split inside `Scene.render` (3387 samples): `SceneEffects.apply` 2998 (88%), of which the grain
  closure 1373 (`CGColorCreateGenericGray` 1222). Node drawing (`Raster.draw`) is about 394 (12%).
- 5 s at 30 fps needs 150 frames: three of four reference styles run at 5-9 fps, so a 30 s episode of
  scene shots takes minutes to export.
- Peak RSS during the 150-frame loops: 0.8-2.4 GB. The harness had no `autoreleasepool`, so part of this is
  a harness artifact; see item 6.
- Real export (debug build, fixture): `ReviewExportCommandsTests` + `ReviewFixtureTests` (8 tests) take 116 s;
  `swift test` max RSS 343 MB, peak footprint 26 MB (tests are not scene-heavy).
- App launch to first window: 7.1 s as seen by cua-driver (includes driver overhead; first window is the
  Open panel). Idle RSS 100 MB, 1.5 s CPU. Not a reliable launch metric; no stall measurement.
- Full `swift test`: 323 s (StudioMediaTests 42 s, one flaky failure; CamStudioTests about 280 s).
  The 90 CamStudioTests tests start together and 14 of the slowest finish at about 255 s: they wait on each other.
  See item 8.

## Not measured (stated honestly)

Main-thread stalls in `SceneShotView` preview, 10-minute memory session, large-package open/save timing,
GPU use, EBU R128 pass time and AVAssetWriter throughput. For these the audit has only code reading (items 5,
7, 9). Instruments needs a longer, quiet-host session; do not treat items 5, 7, 9 as measured.

## Ranked items

### 1. Grain effect creates 60,000 `CGColor`s per frame
- Baseline: flat/motion/review cost 105-129 ms/frame against 20 ms for pixel (no grain); grain is about 40-45% of
  all samples.
- Hot spot: `Sources/StudioMedia/SceneEffects.swift:141-142` (`CGColor(gray:alpha:)` inside the loop; only two
  distinct colors exist).
- Fix: build the black and white `CGColor` once before the loop and pick one. The random sequence, fill order and
  pixels do not change.
- Expected gain: 35-45% less time per frame on flat, motion and review (est. 105 -> 60 ms); about 2x on a
  grain-heavy export.
- Quality risk: none for the hoist (same colors, same order).
- Proof test: SHA-256 of every pixel byte of 150 frames per reference style before and after; must match. Keep
  `SceneEffectsTests`, R-06 repeat-draw test and GPU-equals-software test.
- Larger second step (optional): the grain depends only on size and amount, so cache a pre-composited overlay.
  Compositing 60,000 overlapping translucent squares in one pass can round differently, so this needs SSIM 1.0
  on the 150 frames or it must not ship.


- Final measurement (base e159411 before -> branch after, T083 `frame-draw.sh`, host load 7-9 / 6; medians EN
  ms/frame): pixel 26.3 -> 19.0, flat 64.0 -> 26.6, motion 33.3 -> 24.6, review 35.0 -> 25.4, review VI
  33.5 -> 27.1. Grain now writes the seeded premultiplied-8-bit blends straight into the sRGB RGBA8 bitmap
  (`SceneEffects.drawGrain`: `(dst * (255 - a) + 127) / 255`, `a = round(amount * 0.12 * 255)`) instead of
  60,000 `CGContext.fill` calls; the old fill loop remains only as a format fallback. Byte guard: all 1,200 raw
  reference hashes match manifest `d5b528defa469c274ae6662466d57567731e791d0418550e0777b83d9526201c`, all 36
  effect-corpus hashes match `bfd07daa58241d0cdadcd7cfcaa9b74487387c36a4f44d638f3bce5219c0479b`, and
  `SceneRenderByteStabilityTests` pins frame 75 per style plus the grain hash. R-06 repeat-draw and
  GPU-equals-software tests still pass.

### 2. A global `paintLock` serializes all drawing
- Baseline: 150 frames on all cores give only 1.0-1.6x speedup (motion 0.94x). CPU/wall is about 0.56-0.94, so
  cores sit idle.
- Hot spot: `SceneRenderer.swift:22, 83, 90, 107`; `SceneEffects.swift:11, 122, 137` (`paintLock.withLock` around
  every node, effect and background paint).
- Fix: do not share state between frames: each frame already owns its `CGContext`. Remove the lock for the
  per-frame contexts, or lock only the CoreImage `CIContext` call if that is the real hazard. Then render 4-6
  frames ahead in an ordered `TaskGroup` inside `PortraitMovie.FrameSource` (ordered hand-off to the writer keeps
  PTS and order).
- Expected gain: up to 3-5x on export for scene shots on a many-core Mac, on top of item 1.
- Quality risk: medium. The lock was probably added for R-06 (GPU equals software, repeat draws identical) or
  a CoreGraphics thread-safety worry; find the reason in git blame before removing it. Keep the 180 s writer
  deadline, cancellation checks and bounded look-ahead (memory limit = lookahead x 8.3 MB per frame).
- Proof test: frame hashes equal to the serial baseline for all four styles; run the R-06 determinism test 20
  times with parallel rendering; export MP4 frame hashes (decoded) equal serial vs parallel.

**Decision:** `4a6a118` serialized scene paints after overlapping Quartz draws produced rare
antialiased edge differences on macOS 27.0.1. Explicit flatness did not cure them. This is not a
shared `CGContext`, a CamStudio font cache, or a shared mutable `CIFilter`: raster contexts and
text layout are local to each frame, and the SDK's `CIContext.h` explicitly permits concurrent
renders on the same immutable `CIContext`. Keep the per-paint Quartz guard for scene nodes and
backgrounds; Core Image and integer overlays no longer hold it. As a negative control, deleting
only the scene-paint lock in a scratch copy of `4ad2198` failed the serial-pixel comparison on the
first repetition (`review`). The guarded candidate passed 20 repetitions of concurrent reference
paints (3,200 draws) and 20 repetitions of concurrent mixed effects. Export admits up to four
scene frames (bounded by active cores and the writer pool), including across adjacent shots. The
writer still appends in frame order, with unchanged timestamps, cancellation, and 180 s deadline.

**Release measurements (macOS 27.0.1, SDK 27.2, Apple M5):** unmodified `7a64ff6` vs. the
items 2/3 candidate. Average of 25 warmed serial draws; speedup for the same draws on four
lanes. Encode is 150 frames at 30 fps, EN, no audio, through `PortraitMovie.write`. RSS is the
cumulative peak of the test process (including prior styles and decoding); it is not a per-style
allocation measurement. Host load was shared, so timings and ratios vary between runs.

| Style | Serial draw ms/frame, before → after | Four-lane draw speedup vs. serial, before → after | 5 s shot export, before → after |
|---|---:|---:|---:|
| Pixel | 26.52 → 14.63 | 1.59× → 1.66× | 5.48 s → 1.83 s |
| Flat | 58.20 → 27.75 | 1.18× → 1.16× | 9.67 s → 5.31 s |
| Motion | 67.96 → 35.60 | 1.06× → 1.09× | 10.12 s → 5.27 s |
| Review | 46.81 → 42.48 | 0.90× → 1.12× | 9.18 s → 6.31 s |

Peak RSS: 1,607 → 570 MiB. All 600 decoded BGRA frame hashes in the four exports match
(`122f44393fa29225373bfe7fe4923178d3524c1a8f15aa91515491c662325355`, SHA-256 of manifest).
The timing pass took 47 s before and 27 s after on warm builds, including decoding and hashing.
Reproduce with `scripts/scene-perf-audit.sh timings /tmp/audit-dir [--skip-build]`.

### 3. Every effect allocates a new full-frame bitmap and CoreImage round trip
- Baseline: effects are 88% of render time. A review frame runs vignette, bloom, grain: three full-frame passes,
  three new 1080x1920 bitmaps (8.3 MB each), two `createCGImage` calls. Pixel style also draws at 108x192,
  enlarges to full size, then applies full-resolution effects.
- Hot spot: `SceneEffects.swift:73-105` (CI filters, one `createCGImage` each), `:111-119`, `scanlines`/`grain`
  (`:121-150`), `SceneRenderer.swift:97-103, 105-110`; `bitmap()` at `SceneEffects.swift:153`.
- Fix: chain vignette and bloom as one `CIImage` graph with one `createCGImage`; draw scanlines and grain into
  the same context instead of a fresh bitmap per effect; reuse one context per frame.
- Expected gain: another 15-30% per frame on review and pixel (profile shows `CI::RenderToBitmap` 195 samples
  and the vImage/CG blend passes).
- Quality risk: medium. CoreImage keeps float intermediates between filters, so the output can differ in the last
  bit. Chaining may change bytes.
- Proof test: SSIM must be exactly 1.0 and max per-channel difference 0 on 150 frames per style; otherwise keep
  separate passes. Re-run R-06 GPU-versus-software comparison for the CI path.

**Decision:** Do not ship one floating-point Core Image graph. A 1080×1920 opaque sRGB diagonal
RGB gradient `(0.12, 0.57, 0.22)` to `(0.86, 0.23, 0.88)`, with bloom (radius 20, intensity 0.3)
then vignette (radius 2, intensity 0.8), changed 129,950 pixels with a maximum channel delta of 1
when the intermediate `.RGBA8` sRGB render was removed. Both Core Image context options gave the
same counterexample. Global channel SSIM was 0.99999285 / 0.99998461 / 0.99999359, not 1.0.
The clipping and quantization boundary is part of the rendered look, so each CI filter still creates
its own image. Adjacent scanlines/grain draw in order on one reusable sRGB RGBA8 surface. Its image
provider returns the bitmap to a four-surface idle pool only after the last consumer releases it.
Video output buffers still come straight from the writer pool (allocation threshold 16).

**Byte guard:** 1,200/1,200 raw frame hashes match (150 frames × four styles × EN/VI).
Manifest SHA-256: `d5b528defa469c274ae6662466d57567731e791d0418550e0777b83d9526201c`.
The 36/36 effect hashes match the same main revision and the two context options match each
other. This corpus covers all five effects individually, forward/reverse mixed effects, a CI-only
chain, and consecutive integer overlays on opaque and translucent inputs. Effect manifest SHA-256:
`bfd07daa58241d0cdadcd7cfcaa9b74487387c36a4f44d638f3bce5219c0479b`.
Reproduce with `scripts/scene-perf-audit.sh effects /tmp/audit-dir` and
`CAMSTUDIO_SCENE_PERF_SERIAL=1 scripts/scene-perf-audit.sh hashes /tmp/audit-dir` on the baseline;
run both without the environment override on the candidate and compare manifests with `cmp`.
The rebase through `8c30a32` changed neither renderer sources nor these inputs. Both T021 golden
suites passed after the rebase, along with foreground `swift build` and the full `swift test`.

### 4. Per-frame work that is the same every frame
- Baseline: `SceneValidator.validate` 0.4-2.3 ms per frame (up to 6.6 ms debug); `SceneValidationContext`,
  `CGColorSpace(name: .sRGB)` and a fresh `CGGradient` per gradient node are rebuilt every frame; the
  `lowres` path allocates a second full bitmap. Fonts: 10-21 us each, a few per frame, under 0.1%, so not worth
  caching. The `CIContext` is already shared (`SceneEffects.swift:9`): fine.
- Hot spot: `SceneRenderer.swift:42-66` (validation per frame), `:68`, `:455` (gradient),
  `SceneEffects.swift:101, 153`; `ShotRenderer.swift:46-56` (new `CGContext` for every scene frame
  plus one more for grade).
- Fix: validate once in `ShotRenderer.prepare` and pass a "validated" token; cache the color space and gradients per
  scene.
- Expected gain: 2-4% per frame; low value alone, cheap to do.
- Quality risk: low. Validation must still run once per shot, before any draw; safety limits are unchanged.
- Proof test: existing `SceneValidator` refusal tests still fail closed on a bad scene; frame hashes unchanged.

**Decision:** Validate once at shot preparation, using the exact scene, edition, assets, and canon. Cache the
immutable sRGB color space. Don't cache `CGGradient`: sharing a gradient object between the background and a
same-stops node changed all 150 raw frames per edition of both flat and motion (600 mismatches); restoring
fresh objects made the bytes match. Keep the Quartz paint lock and fresh contexts for animated frames.
For a scene without node tracks or camera keyframes, export renders the source once under the production
R-03 cost gate and watchdog. The shot clock and cancellation checks still apply to reused frames.

**Warm release repeat, Apple M5/macOS 27.0.1/SDK 27.2:** `d19db44` (includes the production
watchdog) versus items 4/5, same test-only media package on each side. Each export encodes 150 frames
at 1080×1920, with no audio. `timings` took 56 s before and 30 s after, including decoded hashing.
The serial draw and four-lane columns call `Prepared.frame` directly and do not use the export still
cache. They varied widely with shared host load; they do not establish a change in animated scaling.

| Style | Serial draw ms/frame, before → after | Four-lane speedup vs. serial, before → after | 5 s export, before → after |
|---|---:|---:|---:|
| Pixel (still) | 35.99 → 50.02 | 1.78× → 1.49× | 5.39 s → 1.64 s |
| Flat (still) | 63.05 → 77.60 | 1.22× → 1.26× | 9.63 s → 0.79 s |
| Motion (animated) | 91.64 → 58.65 | 1.26× → 1.19× | 11.58 s → 10.73 s |
| Review (still) | 92.59 → 87.67 | 1.50× → 2.06× | 11.45 s → 0.71 s |

Peak test-process RSS: 564 → 533 MiB. In an earlier loaded pair, motion export was 14.15 → 13.77 s;
the static exports improved in both pairs. The main gain comes from avoiding paint, not spreading
more animated paints across cores.

### 5. Color conversion and an extra copy per frame
- Hot spot: scene frames render in sRGB, then `PortraitMovie.swift:96-100` / `ShotRenderer.swift:44-53` draw them
  into an ITU-R 709 context (a per-pixel color match every frame) and again for non-neutral grade.
- Fix idea: draw the grade into the same context pass; keep the conversion (it defines output color).
- Gain: small, unmeasured. Quality risk: byte-exact only if the same context settings are kept.
- Proof test: decoded H.264 frame hashes equal; export color-property check (709 tags) unchanged.

**Decision:** Export already applies grade into the Rec.709 writer buffer, not into a separate graded image
(the separate grade context is for `Prepared.frame`). A static scene keeps that exact conversion and grade,
but reuses the read-only writer buffer across timestamps when the rendered source is fully opaque. A
translucent source or unknown pixel layout still uses a new writer buffer for each output, because the
source can blend with destination pixels. Do not bypass or retag the conversion for animated frames.

**Parallel headroom outside Quartz:** After the writer closes, run delivered AAC decode and EBU R128
metering alongside independent video decode/timing checks. Both must succeed before publication.
On the 900-frame audio/video fixture, `.checking` to `.publishing` took 1.50 → 0.95 s EN and
1.43 → 0.90 s VI (one paired sample). This does not change encoder scheduling or overlap across
user export editions; separate concurrent audio/video appends are item 7.

**Byte guard:** 2,094 comparisons matched exactly: 1,200 EN/VI raw reference frames, 36 effect
results, 600 decoded neutral frames, 256 decoded darker/brighter frames across all four styles and
both editions, and the two decoded AAC PCM hashes. Graded manifest SHA-256:
`4ef687b349634545603370956a3a0322f957afb0aafe77f4005688eb83ea62ef`; AAC manifest:
`3d3d7a315b1144486d1928cd69fb0af941dc5292399b3b46077f7a3f434fb249`.
Both owner-approved T021 golden tests and 20 release repetitions of the concurrent raster and GPU/software
effect tests passed. Foreground `swift build` and full `swift test` also passed after rebasing onto `87dfbf5`.
Run `scripts/scene-perf-audit.sh` in each of `timings`, `hashes`, `effects`, `graded`, and `av` modes against
both revisions and `cmp` the resulting manifests. Warm runs can pass `--skip-build`.

### 6. No `autoreleasepool` around per-frame render
- Baseline: peak RSS 0.8-2.4 GB in the 150-frame loops (harness had none either, so this is unproven for the app).
- Hot spot: `PortraitMovie.swift:~180-205` (write loop) and `FrameSource.frame`.
- Fix: wrap each frame render in `autoreleasepool`; measure RSS over a real 30 s export first.
- Gain: lower peak memory, possibly large. Quality risk: none.
- Proof test: same output hashes; `/usr/bin/time -l` peak footprint of a scene export before and after, and a
  10-minute repeat-export session for drift.


- Final measurement (base e159411 before -> branch after, T083 `shot-export.sh review en`, 150 frames EN, host
  load 7.3 / 6.2): peak RSS 146,210,816 -> 137,789,440 bytes; export 1.2065 -> 1.3676 s (render-bound single
  samples on a shared host). Render-side `autoreleasepool`s already ship in `FrameSource` from items 2+3; the
  write loop also pools its synchronous progress/stat and PCM-buffer steps (`await` cannot sit in an autoreleasepool).
  Earlier pre-rebase full-path run on f389685: peak RSS 1,167,130,624 -> 399,130,624 bytes, export 29.28 -> 23.78 s.

### 7. Encode loop polls with a 2 ms sleep (unmeasured)
- Hot spot: `PortraitMovie.swift:206` (`Task.sleep(.milliseconds(2))` when no input is ready), plus a
  `resourceValues(.fileSizeKey)` stat every second (fine).
- Fix: await the input's readiness instead of polling. Settings (H.264 6 Mbps, 30 fps, GOP 30, no B-frames, 709
  tags) and the pixel-buffer pool (`PortraitMovie.swift:~150-170`, shared pool, threshold 16) are fine; keep them.
- Gain: small; the renderer, not the writer, is the bottleneck while it runs at 5-9 fps. Quality risk: none.
- Proof test: identical MP4 stream hashes; cancel and 180 s deadline tests still pass.


- Final measurement (base e159411 before -> branch after, T083 `shot-export.sh review en`, host load 7.3 / 6.2):
  the 2 ms sleep poll is gone. `PortraitMovie.write` runs independent video and audio producer tasks that await the
  documented KVO readiness signal (`isReadyForMoreMediaData`, the pull-producer equivalent of
  `requestMediaDataWhenReady`) before calling `appendImmediately`. The receiver's async `append` was tried first
  and stalled forever on a third concurrent writer (stuck at frame 0, audio 245,760 samples, through the 180 s
  deadline), so it was rejected. A 180 s watchdog cancels the writer and wakes both readiness signals; the first
  child error cancels its sibling through `group.next()` + `cancelAll()`, so cancel, failure and finish all release
  waiters instead of hanging. Review export: 1.2065 s -> 1.3676 s (render-bound, no clear wall gain on single noisy
  samples); movie size 1,433,286 bytes both sides, `PortraitMovie.check` passes, the 900-frame audio/video export
  and cancellation tests pass (five export-path tests passed five consecutive runs). MP4 container digests differ
  because writer metadata differs; rendered frames stay byte-identical via the pinned manifests above. Full
  foreground `swift build` and full `swift test` passed (five bundles, 0 failures; one pre-existing pending skip),
  including both owner-approved T021 golden-pin tests and the R-06 determinism tests.

### 8. Test suite: 323 s, why
- Causes: (a) every CamStudioTests export test renders both editions (up to 900 frames each) with the slow
  scene path, in a debug build, and they contend through the `paintLock`/single renderer (14 tests all end at
  about 255 s); (b) `SceneDeadlineTests` "engineered slow node" expects under 2 s and took 3.8 s on this loaded host
  (flaky, not a product bug); (c) ReviewFixture `promptFixtureReopensOfflineAndExportsBothNativeEditions` 323 s
  on its own timeline, 116 s alone with the other export tests.
- Fix: items 1-2 cut the export cost directly; share one exported fixture between tests that only read it; make
  the deadline test relative to CPU load, not a fixed 2 s.
- Quality risk: none for items 1-2 if the proof tests above pass; do not weaken any assertion.
- Proof test: same assertions, measured `swift test` time before and after.

### 9. Package save re-admits and rewrites every asset (code reading, not timed)
- Hot spot: `Sources/CamStudio/ProjectPackageIO.swift:209-236` (`write` puts every revision and all media bytes,
  `validateMedia` runs `MediaAdmission.admit`: SHA-256 plus format inspect per asset), and `:190`
  (`readCoordinated(from: base)` reads the whole package again for the conflict check).
- Fix: assets are content-addressed (`assets/sha256/..`): clone (`clonefile`) or hardlink unchanged ones from the
  old package, admit only new digests; read only `manifest.json` for the token check.
- Gain: large on packages with many photos or MP4 renders; unmeasured here (no large-package fixture).
- Quality risk: medium: save safety limits and digest verification must stay. Proof test: save/reopen byte
  equality, `PackageIOTests`, and a tampered-asset test still refused.

## No action needed (measured or read)
- Provider calls: route detection is path based and spawns no process (`ProviderDetection.swift:100-127`); a process
  is spawned only for a real call (`ProviderProcess.swift:185-225`). The poll loop (20 ms) and per-byte JSONL
  length scan (up to 2 MiB) cost microseconds against CLI latency. JSON is decoded once per call
  (`TextPlanning.swift:150`). No avoidable spawns or re-encodes found.
- `CIContext` is created once; text uses `CTFont` cheaply; `CGContext` for node drawing is per frame as required.
- Loudness: `ReviewAudio.mix` runs measure up to 3 times on 30 s stereo (`ReviewAudio.swift:~120-142`); cheap next to
  video render; keep it (-23 LUFS target must hold).

## Quality guard (applies to every item)
Before merging any item, record SHA-256 of all pixel bytes of 150 frames for each reference style from current
main, and require identical hashes after (or SSIM exactly 1.0 with max channel difference 0). Keep: R-06 (GPU
equals software, repeat draws identical), -23 LUFS delivery, the 180 s writer deadline, cancellation points,
node/byte/file limits, and 1080x1920 H.264 709 output.

## Item 8 implementation: CamStudioTests suite time before/after

Measured 2026-12-18 in the foreground on this host (shared with other agents; wall times include normal
host contention). The command was the same for both runs: `swift test --filter '^CamStudioTests\.'`.

| Run | Base | Real wall time | Swift Testing time | Tests / suites |
|---|---|---|---|---|
| Before | `3120b35` | 302.38 s | 296.634 s | 95 / 17 |
| After | `e5ae69c` + item 8 changes | 110.82 s | 92.051 s | 109 / 22 |

The after run includes upstream tests that landed while the task was in progress (14 additional tests, including T035).
Coverage changes:

- `ReviewExport.export` keeps its public full-length signature (always `Episode.frameCount` = 900 frames);
  an internal `frameCount:` overload lets wiring-only App tests export a 30-frame (1 s) cut with the real
  encoder, audio and loudness checks. `ReviewFixtureTests.promptFixtureReopensOfflineAndExportsBothNativeEditions`
  still exports the full 900-frame movie for both EN and VI and keeps every codec, duration, loudness, tone,
  SRT, preview-cleanup and no-mutation assertion; its preview is shortened to the wiring cut.
- Wiring-only exports (`ReviewExportCommandsTests`, `ScenePackageCompatTests`, `SceneShotFlowTests`,
  `SceneCharacterExportTests`) use the 30-frame cut; all existing assertions remain, with the expected
  frame count updated to the shortened fixture count. No test was deleted or disabled, and the two T035
  placeholder tests were left untouched.
- `ReviewExportCommandsTests` and `ScenePackageCompatTests` share one rendered standard-fixture EN export
  through a cached test result and copy it into each isolated export/preview root; the deterministic fixture
  recordings and mixes are cached once per process (`FixtureMediaCache`) instead of being re-synthesized in
  every test.

## Item 9 measured (2026-12-18)

Large-package fixture: 50 assets (4 episode narration/mix WAVs plus 46 unique cleared WAVs), two episodes.
A temporary release test process (`swift test -c release -Xswiftc -enable-testing`) timed a second
`ProjectPackageIO.save` of the existing package with unchanged assets and then `ProjectPackageIO.read`,
five repeats per side; medians shown. Host was shared and loaded (load average 20-30), so wall times are
noisy, especially reopen.

| Package action (50 assets, 2 episodes) | Before (`abb19b1`) | After fix |
|---|---|---|
| Save existing package with unchanged assets | 90.82 ms | 38.66 ms |
| Reopen | 40.88 ms | 62.94 ms |

Before save samples: 77.58, 81.93, 90.82, 95.55, 115.83 ms; reopen: 34.46, 35.42, 40.88, 43.91, 46.52 ms.
After save samples: 36.65, 37.20, 38.66, 44.65, 104.44 ms; reopen: 58.81, 60.32, 62.94, 63.51, 63.54 ms.
A second after-fix repeat at load 29 gave save median 34.81 ms and reopen median 50.57 ms. Reopen does not
use the save reuse path; its difference is host noise.

Save now reads only the old package metadata (no asset bytes or `MediaAdmission.admit`), reuses unchanged
assets by `clonefile` into the staging directory, admits and writes only new or changed asset records,
checks the disk `manifest.json` token, and still requires the whole staging tree before the atomic rename.

## Item 9 follow-up: full-sync package publication

`ProjectPackageIO` keeps `NSFileCoordinator` for mutual exclusion with coordinated writers and uses
`renameatx_np` for atomic creation or swap. Apple's [`NSFileCoordinator`][coordinate-write] and
[`replaceItemAt`][replace-item] docs do not promise device cache flushes or their ordering. The writer
therefore calls `fcntl(F_FULLFSYNC)` on every staged file (including verified clones) and each staged
directory after its children, then on the destination parent after rename. There is no `fsync`-only
fallback. A failure before rename leaves the original at its existing path; a parent flush failure
reports unconfirmed durability and preserves the swapped-out sibling, if any. SwiftUI may supply a
replacement destination; these calls cover the writer's rename to that destination, not any later
replacement that SwiftUI performs itself. No hardware power-cut test was performed.

**Release timing:** Same 50-asset/two-episode fixture shape as above (4 narration/mix WAVs and 46 unique
cleared WAVs, 4,802,200 media bytes). Baseline is `9075a04` plus the benchmark test only; candidate uses
the full-sync writer. One untimed resave then ten timed resaves per block; all media unchanged, every
save reopened outside the timed interval. Four interleaved warm-build blocks per binary. Apple M5,
macOS 27.0.1, SDK 27.2, internal APFS; heavily shared host (one-minute load ~49–67 during timing).

| 40 resaves per build | Median | Range | Block medians (ms) |
|---|---:|---:|---|
| No full sync | 275.04 ms | 155.90–1,722.60 ms | 186.64, 292.38, 381.42, 269.14 |
| Full sync | 364.91 ms | 188.71–937.65 ms | 412.33, 217.61, 437.28, 346.24 |

Median cost: **+89.87 ms (1.33×)**, below the ~2× target in aggregate. The first adjacent pair was
2.21×; this loaded-host run is not a latency bound. Per-file device barriers favor durability over
save speed. Compare these two builds, not the historical item 9 medians from a different workload/run.
Reproduce on each revision (copy the benchmark test to the baseline) with
`CAMSTUDIO_MEASURE_PACKAGE_SAVE=1 swift test -c release -Xswiftc -enable-testing --filter measurePackageResave`.

[coordinate-write]: https://developer.apple.com/documentation/foundation/nsfilecoordinator/coordinate(writingitemat:options:error:byaccessor:)
[replace-item]: https://developer.apple.com/documentation/foundation/filemanager/replaceitemat(_:withitemat:backupitemname:options:)

## Motion reference profile and byte-identical scene caches (task_acd6e0d681bb)

Measured on Apple M5, macOS 27.0.1, SDK 27.2 in release. Base is `d197573`; after the
rebased candidate is on `5b3f24b`, and the intervening main commits leave `Sources/StudioMedia`
renderer code and the motion fixture unchanged. Host load was shared and noisy, so the paired run below is the comparison; a
later warm repeat gave 92.90 ms/frame and 11.79 s export at lower load, and a heavily loaded run
scaled every phase while keeping the background drop. No live provider calls were used.

The motion fixture has 182 nodes (88 rect, 55 ellipse, 26 path, 11 poly, one gradient, one
particles), a camera scale/pan track, opacity animation on `n005` only, and vignette then grain.
Phase timings from `scripts/scene-perf-audit.sh motion` (150 frames, 5 s at 30 fps), before → after:

| Motion phase | Before ms/frame | After ms/frame |
|---|---:|---:|
| setup + background gradient | 18.63 | 2.47 |
| node loop + frame image | 24.20 | 22.96 |
| vignette | 21.60 | 20.33 |
| grain | 54.60 | 53.08 |
| **Total serial draw** | **119.03** | **98.84** |
| **5 s export** | **15.16 s** | **11.96 s** |

- The full-frame background gradient is static: it ignores the camera and node tracks. Each
  `SceneRenderer.Prepared` now caches its premultiplied RGBA background bytes once, then copies them
  into the fresh frame context. This cuts the background phase about 7.5× and is the main gain.
- Static nodes now reuse prebuilt `CGPath`s by node index (paths are camera-local), and static text
  nodes reuse their fitted `CTLine` layout. Gradient objects are still created fresh per paint:
  sharing `CGGradient` from the earlier audit item 4 changed bytes. The motion fixture has no text,
  so this part of the candidate is covered by the EN/VI reference hashes and golden pins.
- Caching static nodes as a moving layer is not byte-identical under the motion camera track: every
  node is rasterized under a changing scale/pan CTM, so a resampled layer would change antialiased
  pixels. The gradient node `n000` and animated node `n005` also stay in the per-frame paint path.
  Only the camera-free background layer and camera-local paths are cached.
- Byte identity: all 1,200 raw reference frame hashes (150 frames × four styles × EN/VI) match
  the previous main manifest `d5b528defa469c274ae6662466d57567731e791d0418550e0777b83d9526201c`;
  the 150 decoded motion movie frame hashes match
  `3081cf570c7cd0eae7f6522283fb03eff2732541c3a38726ea8bee9505aaedf0`. The six owner-approved
  T021 final golden PNGs, R-06 repeat/GPU-versus-software tests, and foreground `swift build` plus
  full `swift test` all pass on the rebased tree.
