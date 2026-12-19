# Shipped SFX catalog ownership and provenance (T024, OD-3)

- Owner decision: OD-3 in [owner-decisions.md](owner-decisions.md) confirms a small original CamStudio SFX set,
  synthesized locally, with per-file provenance/licence records and closed tags `transition`, `productIntro`,
  `claim`, `closing`; no third-party or network/generated SFX.
- Generator: [`scripts/generate-sfx-catalog.py`](../../../scripts/generate-sfx-catalog.py) uses only the Python
  standard library to synthesize four 0.25 s (12,000-frame) 48 kHz stereo 16-bit PCM WAV tones (330/440/550/660 Hz,
  amplitude 3000) and writes the manifest. Running it reproduces byte-identical clips; `--verify DIR` pins expected
  bytes/hashes and fails closed on tampering, extra/missing/symlink files, missing provenance, or third-party
  licence/source/provenance text. No downloads, third-party samples, models or live calls are used.
- Shipped files under `Sources/CamStudio/Resources/SoundEffects/` (also bundled via `.copy("Resources/SoundEffects")`):
  `manifest.json`, `PROVENANCE.md`, `transition.wav`, `product-intro.wav`, `claim.wav`, `closing.wav`.
- T008 consistency: same four tags/filenames/bytes/SHA-256 as
  `Tests/StudioMediaTests/Fixtures/Audio/sfx/manifest.json`; the fixture remains test-only, while shipped manifest
  entries carry the CamStudio ownership licence/source/provenance fields.
- Per-file hashes (all 48,044-byte WAV):
  - `transition.wav` — `72bc78c6bc9fd3bfdb54bf647c335ee34bb31152c33de1d5b785878594253c0a`
  - `product-intro.wav` — `4312e4046d6e7d44daf383932cd120e7aab2fdbd56e7bf16a5ee242a3b3a5b47`
  - `claim.wav` — `f11523b8ce83c153a90f3d5a91f65a8f314c9d7351769f9f9798a16410726cc8`
  - `closing.wav` — `82e4ae36ff31977f10a8fe40a89b6c3693229b259321726e1dbf5be421e0f1e7`
- `PROVENANCE.md` states "Original CamStudio work, no third-party source", names the repository license and records
  every shipped file by repository-relative backticked path (also enforced by `scripts/check-release-scene.py`).
- Release gate: `scripts/release.sh` verifies the source catalog and the extracted app's
  `CamStudio_CamStudio.bundle/Contents/Resources/SoundEffects` with `generate-sfx-catalog.py --verify`, and keeps the
  existing provenance/third-party-pack scan in `check-release-scene.py`, so an unprovenanced, tampered or
  third-party asset cannot ship.
- Verification: `Tests/CamStudioTests/AudioSoundEffectsCatalogTests.swift` checks T008 tag/hash consistency, bundle/source
  byte identity, provenance/licence records and verifier refusals; `scripts/test-release-sfx-catalog.sh` exercises
  release-script refusal for tampered clip, third-party manifest, extra clip, missing provenance and generator drift.
  Both passed, as did `scripts/test-release-scene-checks.sh`; no app launch or live call.
