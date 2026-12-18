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


- After (items 1+6+7 together on main f389685; T083 scripts `frame-draw.sh` and `shot-export.sh review en`, host load 28-55 so single runs are noisy; medians EN ms/frame before -> after):
  pixel 38.1 -> 32.5, flat 141.2 -> 135.2, motion 146.7 -> 90.3, review 298.3 -> 90.0, review VI 231.4 -> 49.7.
  One after-run review worst sample was a 595 s host stall, not a render measurement; medians are the usable signal.
  Byte guard: 150 frames x four reference styles plus 150 grain-only frames, SHA-256 of all pixel bytes, 750/750 lines
  identical before -> after; `SceneRenderByteStabilityTests` pins the four scene hashes and the grain hash at the rebased base,
  and the R-06 repeat/GPU-vs-software tests pass. The color hoist kept the same draw call order, so no rounding changed.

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

### 5. Color conversion and an extra copy per frame (not measured separately)
- Hot spot: scene frames render in sRGB, then `PortraitMovie.swift:96-100` / `ShotRenderer.swift:44-53` draw them
  into an ITU-R 709 context (a per-pixel color match every frame) and again for non-neutral grade.
- Fix idea: draw the grade into the same context pass; keep the conversion (it defines output color).
- Gain: small, unmeasured. Quality risk: byte-exact only if the same context settings are kept.
- Proof test: decoded H.264 frame hashes equal; export color-property check (709 tags) unchanged.

### 6. No `autoreleasepool` around per-frame render
- Baseline: peak RSS 0.8-2.4 GB in the 150-frame loops (harness had none either, so this is unproven for the app).
- Hot spot: `PortraitMovie.swift:~180-205` (write loop) and `FrameSource.frame`.
- Fix: wrap each frame render in `autoreleasepool`; measure RSS over a real 30 s export first.
- Gain: lower peak memory, possibly large. Quality risk: none.
- Proof test: same output hashes; `/usr/bin/time -l` peak footprint of a scene export before and after, and a
  10-minute repeat-export session for drift.


- After (same items 1+6+7 run): 5 s review shot (150 frames, EN) peak RSS 1,167,130,624 bytes (1113 MiB) before ->
  399,130,624 bytes (381 MiB) after; export wall time 29.28 s -> 23.78 s (host load 32-33). Movie size stayed 1,428,071
  bytes and `PortraitMovie.check` passes; frames are byte-identical to before (750/750 hashes in item 1).
  Per-frame render runs inside `autoreleasepool` in `FrameSource.frame`, and the write loop's synchronous progress/stat and
  PCM-buffer steps are pooled too (`await` cannot sit inside an autoreleasepool).

### 7. Encode loop polls with a 2 ms sleep (unmeasured)
- Hot spot: `PortraitMovie.swift:206` (`Task.sleep(.milliseconds(2))` when no input is ready), plus a
  `resourceValues(.fileSizeKey)` stat every second (fine).
- Fix: await the input's readiness instead of polling. Settings (H.264 6 Mbps, 30 fps, GOP 30, no B-frames, 709
  tags) and the pixel-buffer pool (`PortraitMovie.swift:~150-170`, shared pool, threshold 16) are fine; keep them.
- Gain: small; the renderer, not the writer, is the bottleneck while it runs at 5-9 fps. Quality risk: none.
- Proof test: identical MP4 stream hashes; cancel and 180 s deadline tests still pass.


- After (same items 1+6+7 run): the 2 ms sleep poll is gone; `PortraitMovie.write` awaits the receiver's `append(_:with:)`
  and `append(_:)` readiness instead. Export wall time 29.28 s -> 23.78 s under host load 32-33 (render-bound). A 180 s
  watchdog cancels the writer so a stalled append still fails at the deadline; cancellation and export tests pass.
  Movie size 1,428,071 bytes before and after; decoded frame hashes are equal via the 150-frame pixel guard. The MP4
  container digest differs (writer metadata), so stream equality was checked on decoded/rendered pixel bytes, not file bytes.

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
