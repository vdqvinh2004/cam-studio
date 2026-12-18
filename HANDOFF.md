# HANDOFF — perf audit items 1, 6, 7

Task: `task_12200ad99d96` (CamStudio perf fixes: grain CGCColor hoist, autoreleasepool, encode wait).
Spec: `specs/002-scene-dsl/evidence/perf-audit.md` items 1, 6, 7.
Lane: `Sources/StudioMedia/SceneEffects.swift` and export loop (`Sources/StudioMedia/PortraitMovie.swift`); tests + audit doc.

## Status
- [x] Baseline perf (T083 scripts) + 150-frame hashes (/tmp/perf-hashes-before.txt, temp gated harness)
- [x] Item 1: grain CGCColors hoisted out of loop
- [x] Item 6: autoreleasepool around FrameSource render + write loop sync work
- [x] Item 7: async receiver append + 180 s watchdog cancel
- [x] Committed SceneRenderByteStabilityTests (pinned hashes) + R-06 tests pass
- [x] After/before T083 measurements on rebased base f389685 (load ~30-55): frame-draw medians improved; review shot 29.28 s -> 23.78 s, peak RSS 1,167,130,624 -> 399,130,624 bytes. 750/750 frame+grain hashes identical.
- [x] Golden test hashes refreshed to rebased base frame 75
- [ ] Append numbers to perf-audit.md; remove temp PerfAuditTests.swift; full build+test; final push main
- [ ] Full `swift build` + `swift test` foreground, push main

## Deadlock fix found during full test
Sequential async video append then audio append deadlocked exports with audio. Fixed by appending pending video frame and
audio chunk concurrently in a task group each loop iteration (`PortraitMovie.write`); focused export test passes.

## Next step
Run `sh prototypes/scene-dsl/tests/measurements/frame-draw.sh` and `sh prototypes/scene-dsl/tests/measurements/shot-export.sh review en`, compare 150-frame hashes using temp harness (restore from `a4b161d`, then delete), append numbers to perf-audit.md.

## Decisions / open questions
- Item 1: hoist black/white CGColor out of grain loop (same draw calls -> byte-identical); direct buffer writes would risk rounding changes.
- Item 6: autoreleasepool around render in `FrameSource.frame` and synchronous parts of write loop (cannot span await).
- Item 7: use new AVFoundation receiver async `append(_:with:)` (macOS 26+ API, replaces polling). Keep 180 s deadline/cancel checks.

## Live provider calls
None.
