# Offline fixture resource measurement (T045)

2026-12-18 · Mac17,3, Apple M5, 16 GiB RAM · macOS 27.0.1 (26A434) · Xcode 27.2
(27B52), macOS SDK 27.2, Swift 6.4.2 · arm64 Debug. Source: `5adb069` plus this measurement
harness. CamKit `0.9.0` at `8a0171a613592d620168f78306862c924540cf8a`;
`Package.resolved` SHA-256 `4b85fbe56b6c16b41de7250fba2d918255275cec7107c9b401762718d58d7c1c`.

## Reproduce

Run `swift package resolve` once, then `sh scripts/measure-fixture.sh`. The script copies the
working sources and resolved dependency to a temporary directory and does not replace or launch the
checkout's staged app. Timing uses wall time. Cold bundle staging starts with no local build
products; warm stages the same inputs again. Both include the Swift build, bundle assembly,
ad-hoc signing and CamKit checks. Shared toolchain and OS caches are not flushed. `du -sk` reports
allocated KiB, not logical file lengths or peak temporary usage.

| Bundle stage | Wall seconds | Staged app (KiB) | Local `.build` including app (KiB) |
|---|---:|---:|---:|
| Cold | 13.02 | 9,568 | 223,444 |
| Warm | 2.49 | 9,568 | 223,444 |

Resolved checkout and repository caches occupied 336 KiB and 516 KiB, respectively (included in
`.build`). After building the test harness, `.build` occupied 312,240 KiB.

## Fixture run

Runs app code inside a dedicated test process. Cold starts a fresh fixture in that process; warm
repeats in a fresh folder without restarting the process. Stage time includes entering the brief,
fake planner consent/result, synthetic narration and mixes, save, and offline reopen. There is no
persistent render cache in this fixture. The export time includes admission, render/encode, file
validation and publication. Real-time factor is measured MP4 duration divided by export wall time;
inspection done by the test after publication is not timed.

| Fixture stage | Wall seconds | Saved package (logical bytes) |
|---|---:|---:|
| Cold | 8.187 | 24,969,090 |
| Warm | 4.752 | 24,969,090 |

| Export | Wall seconds | MP4 seconds | × real time | MP4 bytes | SRT bytes |
|---|---:|---:|---:|---:|---:|
| English | 5.575 | 30.000 | 5.381× | 411,788 | 147 |
| Vietnamese | 5.908 | 30.000 | 5.078× | 410,550 | 149 |

Process high-water RSS was 101,761,024 bytes after both staging passes and 140,607,488 bytes after
both exports. No owned children ran (`RUSAGE_CHILDREN` reported 0); this is not a GUI app, OS
media service, hardware encoder, or system-wide memory measurement. The test passed, checking 900
frames per delivery, AVFoundation duration, both caption facts and absence of leftover scratch
directories. An earlier harness run passed too (cold/warm fixture staging 4.620/4.548 s), so treat
these as observations, not a performance threshold.

The fixture uses native product cards and original test tones. It does not qualify live providers,
MIDI/SF2/SFX, optional voice payloads, or bilingual human listening. See
[US1 fixture evidence](us1-fixture.md) for delivered format and decoded loudness.
