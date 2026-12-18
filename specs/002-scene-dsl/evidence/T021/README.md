# T021 reference frames — pending-owner-review

These 1080 × 1920 sRGB PNGs are the **T025 base pass** of the four T020/Core reference scenes. They show backgrounds, shapes, gradients, path fills/strokes and nearest-neighbor upscale. They are not completion evidence for scene playback or export, and no golden hashes are pinned before owner review.

| Core reference | Base frame | Still omitted from review frame | Full-frame R-03 estimate with 1.5× margin |
|---|---|---|---:|
| Pixel | [pixel.png](pixel.png) | Sprite grid, particles and effects | 452 ms |
| Flat cartoon | [flat.png](flat.png) | Particles and effects | 1,527 ms |
| Motion graphics | [motion.png](motion.png) | Motion, particles and effects | 1,491 ms |
| Product review | [review.png](review.png) | Edition text, particles and effects | 924 ms |

The fixture adapter projects in memory without changing Core JSON, supported geometry, or paint. It uses the Core references with T017's stroke cap fixes. All four full estimates exceed the 400 ms R-03 gate. Resolve the reference-scene/admission mismatch before end-to-end acceptance; do not weaken the renderer or skip the T041 gate to get a green golden test.

On Apple Silicon, macOS 27.0.1 (26A434), all ten draws of each base pass produced the same raw pixel hash and PNG hash. The initial full suite exposed rare antialiased edge differences when paints overlapped; explicit flatness did not fix them. Serializing individual Core Graphics paints (not whole frames) preserved exact equality under concurrent stress. The suite compares 40 concurrent draws per style against serial pixels, and checks exact pixel blocks at all four allowed low resolutions, paint order, alpha, clipping, and cancellation. This is repeatability on the same Mac and OS build, not cross-platform equivalence.

T026 enables the EN/VI fit and glyph assertions against the actual text layout. T029 enables the full-reference ten-draw test after all required layers render and the reviewed full PNGs can be hashed and pinned. Keep the owner-golden assertion disabled until that review.

`swift build` and StudioMediaTests passed. The foreground full suite had one existing failure: `ScenePackageCompatTests.scenePackageRoundTripsOfflineAfterMove` decodes a scene object through the single-string `SceneV1` Codable representation. The same failure reproduces on unmodified main at `6379800`; this renderer is not called by that test.

Regenerate the base-only evidence from the repo root:

```sh
CAMSTUDIO_T021_EVIDENCE_DIR="$PWD/specs/002-scene-dsl/evidence/T021" \
  swift test --filter SceneRendererTests/referencesRepeat
```
