# HANDOFF — perf audit items 1, 6, 7

Task: `task_12200ad99d96` (CamStudio perf fixes: grain CGCColor hoist, autoreleasepool, encode wait).
Spec: `specs/002-scene-dsl/evidence/perf-audit.md` items 1, 6, 7.
Lane: `Sources/StudioMedia/SceneEffects.swift` and export loop (`Sources/StudioMedia/PortraitMovie.swift`); tests + audit doc.

## Status
- [ ] Baseline perf + 150-frame hashes (temp gated harness, release)
- [ ] Item 1: grain without per-pixel CGColor
- [ ] Item 6: autoreleasepool around per-frame render/encode
- [ ] Item 7: replace 2 ms poll with readiness wait
- [ ] Committed byte-identity test + R-06 kept
- [ ] After perf numbers appended to perf-audit.md
- [ ] Full `swift build` + `swift test` foreground, push main

## Next step
Write `Tests/StudioMediaTests/PerfAuditTests.swift` (env-gated) and `scripts/perf-audit.sh`, run baseline release measurements and 150-frame hashes to `/tmp/perf-hashes-before.txt`.

## Decisions / open questions
- Item 1: hoist black/white CGColor out of grain loop (same draw calls -> byte-identical); direct buffer writes would risk rounding changes.
- Item 6: autoreleasepool around render in `FrameSource.frame` and synchronous parts of write loop (cannot span await).
- Item 7: use new AVFoundation receiver async `append(_:with:)` (macOS 26+ API, replaces polling). Keep 180 s deadline/cancel checks.

## Live provider calls
None.
