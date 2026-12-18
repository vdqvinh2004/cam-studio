# Join US5: change one shot, leave the rest (T070)

Run on 2026-12-18 on Apple M5 (Mac17,3), 16 GB, macOS 27.0.1 (26A434), Swift 6.4.2,
baseline commit `acbedc1193994ae9196e2b9b1551525c3ccc3eef`.

## Commands and results

Run from the repository root:

```sh
swift test --filter "SceneScopedEditTests|SceneSelectiveRenderTests|ScenePackageCompatTests"
```

- **T064 `SceneScopedEditTests`**: 6 tests passed (0.007 s). Covers target-only invalidation,
  stale-base and invalid-target refusal, tampered result refusal, scene image dependencies and
  prospective replacement photo inputs.
- **T065 `SceneSelectiveRenderTests`**: 2 tests passed (1.782 s).
  - `replacing a scene shot rewrites only its media and keeps the other three shots byte-identical`
    passed: the four-shot mixed cut
    `[scene, productCard, scene(grade darker), productCard]` replaced shot 0; exactly one
    `shotRender` asset was created, the scope targeted only that shot, the other three shots kept
    identical records and accepted bytes, and the episode record changed only the old/new target
    digest. This is the four-shot mixed-cut byte-identity check for SC-009 (FR-018).
  - `replacing a middle scene shot leaves the earlier scene and every other shot media byte-identical`
    passed with the same byte-identity check for a middle target.
- **T066 `ScenePackageCompatTests`**: 2 tests passed, 1 skipped, 0 failed (72.737 s).
  - `pre002PackageOpensAndExportsUnchanged` passed; the package bytes were unchanged across read
    and export, and both media outputs were produced.
  - `scenePackageRoundTripsOfflineAfterMove` passed; the moved scene package reopened with its
    scene and package bytes unchanged, and malformed scene JSON was refused in place.
  - `pre002ReaderRefusesSceneTemplateFixtureWithoutWriting` was skipped by its own
    `.enabled(if: ShotVisual.Template(rawValue: "scene") == nil ...)` guard because T017 now adds
    `scene` to the current template enum. The pre-002 reader refusal recorded from the R-08
    baseline remains in [R-08-compat.md](R-08-compat.md); this is an intentional lane gating,
    not a failure.

## Gaps and other-lane defects

None observed in this join run. No source files were edited for T070; T064 and T065 are green on
the current Media/Core implementation and T066 is green on the App package path.
