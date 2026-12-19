# Audio media fixture corpus (spec 004 T008)

Owner: Media lane. Everything here is synthetic, test-owned and offline:

- `recordings/`: short 48 kHz PCM WAV (mono) and AIFF (stereo) per-line recordings, including an EN pair and a
  Vietnamese pair, with `manifest.json` recording exact bytes, SHA-256, frames, ranges and expected SRT. Generated
  as 440–770 Hz tones for fixture use only; no real user recordings or machine paths.
- `helper/`: stored qualified-helper output `narration.wav` (mono 16-bit 48 kHz, 60,000 frames), `timing.json`
  (two contiguous ranges), `manifest.json` including exact provenance and expected Vietnamese SRT. The helper is
  never executed, downloaded or treated as qualified by this fixture.
- `sfx/`: fixture cleared SFX catalog (`manifest.json`) with four closed-tag clips (48 kHz stereo 16-bit WAV,
  12,000 frames each) and exact byte/SHA-256 hashes. These are test fixtures, not shipped catalog assets.
- `score/`: stored `ScoreV1` JSON reply plus `pack-expectations.json` (canonical MIDI digest/length, pinned
  FluidR3 GM pack/subset identity and 48 kHz stereo 30 s music expectations).

Test loaders resolve paths from `#filePath` and read only these files; they do not download packs, contact a
provider, execute the voice helper or read real user media. The only URL recorded is the documented MusicPack
source in `score/pack-expectations.json`, compared against `MusicPack.source` without fetching.
