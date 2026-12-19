# CamStudio sound-effect catalog provenance

Original CamStudio work, no third-party source. Every clip in this directory is synthesized deterministically
from a short sine-tone formula by `scripts/generate-sfx-catalog.py`; no recordings, third-party samples, models,
downloads or network calls are used. Shipped with CamStudio under the repository [license](../../../../LICENSE).

Per-file provenance and licence records:

- `Sources/CamStudio/Resources/SoundEffects/manifest.json`: catalog manifest with the closed tags
  `transition`, `productIntro`, `claim`, `closing`; per-entry bytes/SHA-256; licence and provenance fields.
- `Sources/CamStudio/Resources/SoundEffects/transition.wav`: original CamStudio 330 Hz 0.25 s tone;
  licence: CamStudio repository license; provenance: synthesized by `scripts/generate-sfx-catalog.py`.
- `Sources/CamStudio/Resources/SoundEffects/product-intro.wav`: original CamStudio 440 Hz 0.25 s tone;
  licence: CamStudio repository license; provenance: synthesized by `scripts/generate-sfx-catalog.py`.
- `Sources/CamStudio/Resources/SoundEffects/claim.wav`: original CamStudio 550 Hz 0.25 s tone;
  licence: CamStudio repository license; provenance: synthesized by `scripts/generate-sfx-catalog.py`.
- `Sources/CamStudio/Resources/SoundEffects/closing.wav`: original CamStudio 660 Hz 0.25 s tone;
  licence: CamStudio repository license; provenance: synthesized by `scripts/generate-sfx-catalog.py`.
