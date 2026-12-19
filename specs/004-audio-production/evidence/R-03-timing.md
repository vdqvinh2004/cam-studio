# R-03 Recording and caption timing spike (T004)

- Task: spec 004 T004 (Media lane), FR-002, FR-004. Spike only: no `Sources/` change and no committed fixtures.
- Date: 2026-12-19 (UTC).
- Method: a temporary Swift Testing harness in `Tests/StudioMediaTests/` (deleted before commit) built
  synthetic line files in memory, imported them through `MediaAdmission.importFile` (`.narration`, `.userImport`,
  `.cleared`, byte limit 32 MiB), decoded with `ReviewAudio.decode` (AVFoundation `ExtAudioFile` to 48 kHz stereo
  float), concatenated the decoded buffers, built cumulative `AudioSampleRange`s, derived cues with
  `ReviewAudio.captions(for:measuredRanges:)`, and generated SRT with `ReviewExport.srt(for:)`. A second case
  simulated the stored helper `narration.wav`/`timing.json` contract. All assertions passed.

## Fixture inputs and measured output: per-line recordings

Three script lines in order, all mono/stereo 16-bit PCM with a 440 Hz tone:

| Line | Text | Input file | Input bytes | Container / rate / channels / frames | Decoded 48 kHz stereo floats | Decoded frames | AudioSampleRange | Milliseconds |
|---|---|---|---|---:|---|---:|---:|---|---|
| 1 | `Welcome to Bình Sao.` | WAV mono 16-bit, 44,100 Hz, 22,050 frames | 44,144 | WAV / 44,100 / 1 / 22,050 | 48,000 | 24,000 | `[0, 24000]` | `[0, 500]` |
| 2 | `Pin dùng cả ngày, sạc nhanh.` | AIFF stereo 16-bit big-endian, 48,000 Hz, 36,000 frames | 144,054 | AIFF / 48,000 / 2 / 36,000 | 72,000 | 36,000 | `[24000, 60000]` | `[500, 1250]` |
| 3 | `Thiết kế nhỏ gọn.` | WAV stereo 16-bit, 48,000 Hz, 12,000 frames | 48,044 | WAV / 48,000 / 2 / 12,000 | 24,000 | 12,000 | `[60000, 72000]` | `[1250, 1500]` |

- Measured formats: `.wav`, `.aiff`, `.wav`; concatenated buffer = 144,000 floats (72,000 stereo frames), all
  finite. The 44.1 kHz mono WAV resampled to 24,000 frames at 48 kHz stereo; no trimming or stretching is needed.
- Cue texts matched script text byte-for-byte (Vietnamese diacritics preserved).
- Exact expected SRT (182 UTF-8 bytes, `ReviewExport.srt` output):

```
1
00:00:00,000 --> 00:00:00,500
Welcome to Bình Sao.

2
00:00:00,500 --> 00:00:01,250
Pin dùng cả ngày, sạc nhanh.

3
00:00:01,250 --> 00:00:01,500
Thiết kế nhỏ gọn.

```

(Each cue ends with a blank line, so the file ends with `\n\n`.)

## Stored helper `narration.wav` / `timing.json`

- Input `narration.wav`: WAV mono 16-bit PCM, 48,000 Hz, 60,000 frames; admitted with `.narration`, provenance
  `.preset(engine: "VieNeu-TTS v3 Turbo", modelRevision: "fixture-rev", preset: "en-female")`, source
  "Verified VieNeu preset pack", rights "Apache-2.0 preset output", `.cleared`, byte limit 6,000,000.
- Input `timing.json`: `[{"start":0,"end":24000},{"start":24000,"end":60000}]`.
- Decoded 48 kHz stereo: 120,000 floats = 60,000 frames. Timing is contiguous, strictly increasing, and last end
  equals decoded frames.
- Script (VI): `Xin chào, đây là Bình Sao.` (line 1), `Cảm ơn bạn đã lắng nghe.` (line 2).
- Exact SRT produced:

```
1
00:00:00,000 --> 00:00:00,500
Xin chào, đây là Bình Sao.

2
00:00:00,500 --> 00:00:01,250
Cảm ơn bạn đã lắng nghe.

```

## Refusal checks measured

| Case | Input | Observed result |
|---|---|---|
| Wrong count (fewer ranges than lines) | 2 script lines, 1 measured range | `ReviewAudio.Issue.timingConflict` |
| Short/empty-interval cue | range `[0, 47]` (47 frames) | `ReviewAudio.Issue.timingConflict` (0 ms span) |
| Minimum positive cue | range `[0, 48]` | accepted, `0..1` ms |
| Exact 30 s total | range `[0, 1,440,000]` | accepted, end `30,000` ms |
| Total > 30 s across admitted files | 720,000 + 720,001 = 1,440,001 frames | `ReviewAudio.Issue.timingConflict` |
| Single file > 30 s | 1,440,001 frames WAV | `MediaAdmission.Issue.decodeLimit` |
| Empty file | 0-frame WAV | `MediaAdmission.Issue.invalidMedia` |
| Overlapping/unsorted ranges | `[0, 48001]`, `[48000, 96000]` | `ReviewAudio.Issue.timingConflict` |
| Helper wrong count | 3-line script, 2 ranges | `ReviewAudio.Issue.timingConflict` |
| Helper tampered timing past decoded audio | `[24000, 60001]` vs 60,000 frames | passed `captions` alone (end <= 30 s); caller must reject with `timingConflict` (as `VoicePack.synthesize` does) |

## Chosen bounds and rules to implement (FR-002, FR-004)

- 1–64 line files, one per non-empty script line, in script order; exact count match required.
- Per file: regular local WAV/AIFF PCM (accepted by `MediaAdmission`), non-empty, <= 32 MiB, decoded <= 1,440,000
  frames (30 s at 48 kHz); empty/non-finite/>30 s refused at admission.
- Per line minimum: 48 decoded frames (guarantees at least 1 ms span at any offset). Individual caption cue must
  have `end/48 > start/48`.
- Total decoded frames 1...1,440,000; > 1,440,000 refuses (`narrationTooLong` in the new closed failure vocabulary;
  current `ReviewAudio.captions` surfaces `timingConflict`). Never cut, trim, stretch, or pad inside the narration.
- Concatenate decoded 48 kHz stereo buffers contiguously from frame 0; ranges are cumulative
  `AudioSampleRange(start: cumulative, end: cumulative + lineFrames)`, strict order, `end <= 1,440,000`.
- Derive cues via `ReviewAudio.captions(for:measuredRanges:)`; text copied byte-for-byte from the accepted script
  (EN/VI, NFC/diacritics preserved). Helper path additionally requires `timing.count == script.count`,
  contiguous/ordered ranges, and `last.end <= decodedFrames`.
- SRT uses `ReviewExport.srt`: 1-based cue index, `HH:MM:SS,mmm` from floor sample offset / 48, UTF-8, exact cue
  text, blank line after every cue, <= 80 KiB. No word-level timing or user-entered timing.

No blockers; timing bounds and exact fixture expectations above are fixed for T008/T012/T014/T015.
