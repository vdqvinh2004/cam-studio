# T021 final reference frames — pending owner review

Rendered through the real scene path (`ShotRenderer.prepare` / `frame` → `SceneRenderer`) at main commit `14efabd`, 1080 × 1920 sRGB export resolution.

Each picture is its Core reference scene plus the approved `host-v1` character placement from `Tests/StudioMediaTests/Fixtures/Scenes/character-styles.json`. Review text uses the EN and VI editions from `slot-text.json`. `motion.png` is at t = 0.5; `motion-strip.png` is the four-frame strip at t = 0, 0.33, 0.66, 1 (frames 0, 33, 66, 100 of a 101-frame shot). Golden hashes are not pinned in tests yet.

| File | SHA-256 |
|---|---|
| `flat.png` | `0c90c3d52f1c2644742a1d38b9d76e0070b72a154c2a0c00561a0a53e8a4d526` |
| `motion-strip.png` | `4dae59065a6f17cc06c7410977175a423237c8e03faff15754386d2193231113` |
| `motion.png` | `afa8475d76ba2abbdc01c56a8c73fe7c20a35cdac22aa37bc12455215032db67` |
| `pixel.png` | `c0051a80c0c84e4d1253e2fc8bf12d821cfc0d9a65759a187dd4359ab589b5ab` |
| `review-en.png` | `25ac86442de3270ffc8f8043db1b2a559dfd6149696c929a0d2651e081b94f2b` |
| `review-vi.png` | `d3b76fe6236c3ed433be0227c031fbc30660d3c9af22788838a54b779d5db2b3` |

Regenerate from the repository root:

```sh
CAMSTUDIO_T021_FINAL_DIR="$PWD/specs/002-scene-dsl/evidence/T021-final" \
  swift test --filter SceneFinalEvidenceTests
```
