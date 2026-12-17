# US1 fixture evidence (T026)

Date: 2026-12-18. Lane: App/scripts. Host: Apple Silicon macOS 27 SDK, Swift 6.

## Automated run

Command:

```sh
CAMSTUDIO_US1_EVIDENCE=1 swift test --disable-automatic-resolution --filter ReviewFixtureTests
```

The fixture harness in `Tests/CamStudioTests/Fixtures/ReviewFixture.swift` starts from an entered
prompt and product name (`Đèn Mini`), accepts the brief, runs the fake planner through
`ReviewSession` with explicit provider consent, attaches declared cleared synthetic recordings,
alternate cleared narrators and measured mixes, saves the portable package, and reopens it offline
in a fresh `StudioDocument`. It then previews in a temporary folder, exports both native editions,
and inspects the delivered files with AVFoundation, ExtAudioFile and SRT checks.

Observed on this run:

- English export `Review-en`: `review-en.mp4` 411,788 bytes, `review-en.srt` 147 bytes.
  Video: 1080×1920, 30 fps, H.264, duration 30.0 s. Audio: AAC 48 kHz stereo, decoded integrated
  loudness −23.00 LUFS, true peak −22.04 dBTP, narration tone 439 Hz (fixture target 440 Hz).
- Vietnamese export `Review-vi`: `review-vi.mp4` 410,550 bytes, `review-vi.srt` 149 bytes.
  Video: 1080×1920, 30 fps, H.264, duration 30.0 s. Audio: AAC 48 kHz stereo, decoded integrated
  loudness −23.00 LUFS, true peak −22.11 dBTP, narration tone 659 Hz (fixture target 660 Hz).
- Both SRT sidecars contain the fictional product name and both verified facts in their own
  language with cue timing 0.0–1.5 s, 1.5–3.0 s and 3.0–4.5 s.
- Preview renders outside the project in `CamStudioPreview-*`; stopping removes it and leaves the
  accepted package and project file unchanged. Export creates only `Review-en` and `Review-vi`.
- Selecting the private System Voice preview blocks preview and export with
  `.privatePreviewVoice` (`System Voice is for private preview only and cannot be exported.`),
  and writes no folder or partial output.
- `ReviewFixtureTests.promptFixtureReopensOfflineAndExportsBothNativeEditions` passed.

## Not yet validated

- Actual GUI/speaker playback and separate English/Vietnamese human listeners repeating the product
  name and two facts were not available in the automated test environment; those remain for native
  Mac QA (T048) and the media qualification evidence. No listener result is claimed here.
- Real vendor CLI planning, live stills and the optional voice pack are out of scope for this
  offline synthetic fixture.
