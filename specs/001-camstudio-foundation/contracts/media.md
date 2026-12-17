# Media boundary contract

`StudioMedia` takes an immutable accepted package snapshot (or validated staging input for preview),
chosen language edition and owned destination capability. It returns progress and a validated artifact
or a typed issue. Import inspects original bytes from explicitly selected files, bounds decoded size
(24 megapixels for photos/stills, 30 seconds per narration input for this slice), normalizes orientation
and filename-independent types, preserves required labels and copies assets by hash. Do not execute
embedded scripts, access URLs, or reuse external paths. Provider adapters submit staged candidates,
not publishable assets. Rights eligibility is from the reviewed record, not inferred from a file type.

## Rendering and audio

- Native product templates: photo crop, text/graphic layers, bounded camera transforms and grading
  at frame indices. Fallback is deliberately chosen, no still call. A generated image may illustrate
  a review, not replace the user's authoritative product pixels or facts. Use the same visual inputs
  for both editions and preserve unaffected shot bytes across edits.
- Measure cleared narration at 48 kHz; keep timing and language tied to script-line IDs. System Voices
  play only through a private preview path; no buffer from them goes to the renderer or package.
  A missing voice offers import of eligible recordings or optional pack; never silently substitute.
- App-managed VieNeu v3 Turbo pack: user approves displayed source, size and terms; verify an
  authenticated manifest with exact revisions, hashes, byte sizes, licenses, presets and aux assets.
  Stage and atomically activate verified data only. Cancel/delete without modifying existing stems.
  No runtime code downloads, scripted installation or post-download dependencies. Build the torch-free
  ONNX CPU helper from a pinned arm64 runtime and locked dependency wheelhouse; sign nested code
  before the app. Its bounded private interface accepts one preset, approved text and an owned output
  destination, never model-selected files or downloads. Do not execute downloaded model code. Gate
  preset use until pack rights, arm64 offline inference and EN/VI listening checks pass.
- Convert bounded note/cue data to MIDI (finite polyphony, supported GM programs, velocities and
  tempo; reject out-of-cut cues) and render using AVAudioUnitSampler with pinned FluidR3 GM. Bound
  the score to four tracks, 16 simultaneous notes, 512 events, tempo 40–240 BPM and MIDI data 0–127.
  Mix 48 kHz narration/music/SFX, duck music under narration, meter, apply gain/limiting, and verify
  final encoded loudness. Locked timings that cannot fit produce a reviewable conflict.

## Publication and checks

Write H.264/AAC SDR Rec.709 MP4 at 1080×1920, 30 fps, 30 seconds ± one frame, and ordered UTF-8 SRT
for `en` or `vi` in the same staging directory. Verify decode, orientation, A/V duration/sync, cue
bounds and text, −23 LUFS integrated (±0.5 LU) and ≤−1 dBTP on the delivered AAC audio. Publish the
pair as a new named folder under the selected output directory; use same-volume atomic no-replace
publication. Refuse an existing destination and offer a new name, not a destructive overwrite. No
half-pair, stale preview or cancelled output may appear under a final name. Cancellation drains only
owned work; delete staging unless preserving explicit redacted QA evidence. Play accepted exports and
measure stage time, render × realtime, peak memory and disk on Apple Silicon without claiming a
benchmark from upstream numbers.
