# R-06 determinism spike (T005)

Machine: Apple Silicon Mac, macOS 27 (Darwin 27.0.0), Swift 6.4.2. Throwaway harness: `prototypes/scene-dsl/tests/determinism/run.sh`
(renderer `Sources/scene-render/main.swift`, with only the Core Image context line switched by env `SOFT=1`).
Scratch PNGs were written outside the repo and not committed.

## 1. Repeat x10 per reference scene (PNG SHA-256)

| Scene | GPU default, distinct / 10 | Software option, distinct / 10 |
|---|---|---|
| pixel (`scenes/pixel.json`) | 1 | 1 |
| flat cartoon (`scenes/cartoon_v2.json`) | 1 | 1 |
| product review (`scenes/product.json`) | 1 | 1 |

Motion style has no reference scene in the prototype, so it is not covered here.

## 2. GPU versus software Core Image, one render per effect

| Scene | Effect | GPU SHA-256 (prefix) | Software SHA-256 (prefix) | Max channel diff | Diff pixels |
|---|---|---|---|---|---|
| pixel | vignette | 2df1b547 | 2df1b547 | 0 | 0 / 2,073,600 |
| pixel | bloom | a50fab41 | a50fab41 | 0 | 0 / 2,073,600 |
| pixel | posterize | d86d5872 | d86d5872 | 0 | 0 / 2,073,600 |
| cartoon_v2 | vignette | 4cdc53cf | 4cdc53cf | 0 | 0 / 2,073,600 |
| cartoon_v2 | bloom | d7fb386d | d7fb386d | 0 | 0 / 2,073,600 |
| cartoon_v2 | posterize | c493197c | c493197c | 0 | 0 / 2,073,600 |
| product | vignette | 3b154744 | 3b154744 | 0 | 0 / 2,073,600 |
| product | bloom | b7d9afdb | b7d9afdb | 0 | 0 / 2,073,600 |
| product | posterize | 9e33dea2 | 9e33dea2 | 0 | 0 / 2,073,600 |

Effect path: default Core Image context (GPU). The `useSoftwareRenderer` option does take effect (`CIContext` description differs: `metal 1`, priority low, versus `metal 3`, priority default), but on this Mac it still runs through Metal, so "software" here is not a CPU-only proof.

Effect repeat on the GPU path: pixel + vignette, bloom and posterize each 1 distinct / 10 hashes.

## 3. Vietnamese diacritics

Sample string: `Đèn Mini: ấm áp, Giá rẻ, Ưu điểm, Nhược điểm, ệ ồ ữ ơ ư đ Đ ắ ộ ự ỳ ỵ` (25 non-ASCII code points).
- `HelveticaNeue`: 0 code points missing from the font; whole string resolves to `HelveticaNeue`, no fallback.
- `HelveticaNeue-Bold`: 0 missing; whole string resolves to `HelveticaNeue-Bold`.
Explicit font list with fallback is still required by the contract for other glyphs, but this sample needs no fallback on this Mac.

## Verdict

- Byte-identical frames are achievable on this Mac: 10 of 10 repeats identical per scene for both GPU and software context, and GPU equals software in 9 of 9 effect renders. SC-005 and FR-007 can require byte-identical PNG output on the same Mac and OS build. No tolerance is needed for this claim.
- Cross-machine or cross-OS identity is not measured here. If a later release needs it, the proposed metric is maximum channel difference at most 2 and differing pixels at most 0.1% of 2,073,600, measured with `tests/determinism/compare.swift`. This is a proposal, not verified.
- Unverified: other Macs, other OS builds, the motion style (no prototype reference), and the explicit font list path.
