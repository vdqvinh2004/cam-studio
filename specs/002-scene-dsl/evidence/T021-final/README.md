# T021 final reference frames — owner approved 2026-12-18

Rendered through the real scene path (`ShotRenderer.prepare` / `frame` → `SceneRenderer`) at 1080 × 1920 sRGB export resolution. Owner approved these six pictures at main commit `4dfd904` on 2026-12-18. SceneLint reports zero findings for every reference scene in both EN and VI.

- `pixel.png`: Core pixel reference with its native pixel knight; the host is removed from this frame.
- `flat.png`: Core flat reference plus the approved `host-v1` placement standing on the floor beside the chef, clear of the figure.
- `motion.png`: t = 0.5; `motion-strip.png` is the four-frame strip at t = 0, 0.33, 0.66, 1 (frames 0, 33, 66, 100 of a 101-frame shot). The host walks on the floor from left to right, clear of the chef.
- `review-en.png` / `review-vi.png`: brass coffee-filter art matches the product name; the host is smaller beside the product; pros/cons lines fit inside the card; the price tag has its own row with readable `$39` / `990.000 ₫`.

The exact PNG bytes are pinned as golden SHA-256 hashes in `Tests/StudioMediaTests/SceneRendererTests.swift` and `Tests/StudioMediaTests/SceneFinalEvidenceTests.swift` against `approved-png-sha256.json`; any changed pixel fails with the reference name and both hashes.

| File | SHA-256 |
|---|---|
| `flat.png` | `4d3c663928f85e302c82bca40a9facfed46d91ad73fadd3b7c5dfddc646d6f6f` |
| `motion-strip.png` | `c736cfc310b1ecae05e4f5196ddeab3736fe3016ae88c567db92f653de0b2d94` |
| `motion.png` | `6c42daa1f8304f5f0ec23d872a678dc055312d9b38f99125628da6daec504f32` |
| `pixel.png` | `ef663323bb855539c36247cda1629b8cfffe61eb8df9b7bea300d5819d3743af` |
| `review-en.png` | `8edfd3da917d472d0cccdfe2ab0bb2570d5504584d9a974f7e333206132bd544` |
| `review-vi.png` | `15d00687ae54fe774ca6bf4de4a98e89d59ab807eb43b63d7f3e15d5bfcd82bf` |

Regenerate from the repository root:

```sh
CAMSTUDIO_T021_FINAL_DIR="$PWD/specs/002-scene-dsl/evidence/T021-final" \
  swift test --filter SceneFinalEvidenceTests
```
