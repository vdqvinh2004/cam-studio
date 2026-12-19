# Contract: narration and captions

`StudioMedia` exposes bounded local narration assembly and caption derivation. `StudioCore` owns value/schema
checks; `StudioApp` (via `StudioMedia`/`StudioProviders` composition) builds each request from current project
data and records user consent/affirmations. No Media or Providers module imports App UI. No vendor CLI is
involved in either narration path. System Voice remains a private preview path and is never admitted here.

## 1. Per-line recording import

### Preconditions and input

- One accepted edition with a script of 1–64 non-empty lines, one `WAV` or `AIFF` recording assigned by the
  creator to each script line **in script order**. The creator sees and affirmatively confirms the rights
  statement before any selected file is read:
  > "I have the rights to use these recordings in this review and for the exports I create. CamStudio copies
  > them into this project; it does not send them to a provider."
  The exact EN/VI copy is localized; declining/omitting confirmation reads no file and changes nothing.
- File selection is through native file pickers/security-scoped access; only regular local files are accepted.
  Symlinks, directories, device files, missing/unreadable files and paths containing a `.camstudio` package
  traversal are refused before admission. No path is persisted in the package.
- Each file is read through the existing `MediaAdmission` byte/size guards and decoded with AVFoundation to
  finite 48 kHz stereo float PCM. Supported inputs are the app's existing admitted audio formats `wav`/`aiff`
  (PCM); empty, non-finite, >30 s or >32 MiB per file is refused with a typed issue. Total decoded frames across
  all lines must be in `1...1,440,000` (30 s); each individual line decoded must be at least 48 frames so its
  caption has a positive millisecond interval. No trimming, stretching, resampling pitch change, gap insertion or
  speech editing is applied.
- The input limits are: 1–64 files matching the script line count exactly; per-file decoded <= 30 s; total
  decoded <= 30 s; no duplicate/missing line assignment. The assembled narration is a single 48 kHz stereo
  asset; the source files are not required to be retained separately.

### Assembly and result

1. Decode each line in script order; record its decoded frame count; concatenate all lines contiguously from
   frame 0 to form one stereo PCM buffer of `total` frames (`<= 1,440,000`). Because the existing mix timeline is
   30 s, shorter narration is padded with silence by the mix, never by changing the narration file's measured
   ranges. Longer narration is refused (`narrationTooLong`), never cut.
2. Derive one `AudioSampleRange(start: cumulative, end: cumulative + lineFrames)` per script line in order; require
   start/end strict order, `end <= 1,440,000`, every cue `end/48 > start/48`, and total `<= 1,440,000`.
3. Build caption cues with `ReviewAudio.captions(for:measuredRanges:)`; text is the accepted script line text
   byte-for-byte, EN or VI as selected. If captions or counts do not match, refuse (`timingConflict` /
   `invalidCaptions`) before admission.
4. Encode the concatenated buffer as one `.narration` asset (format `.wav`/`.aiff`, 48 kHz stereo):
   `Asset.provenance.origin = .userImport`, non-empty source "Per-line cleared narration recordings" and
   rights "User confirmed rights for this review", `exportUse = .cleared`; digest is SHA-256 of actual copied
   bytes. No original filenames or machine paths are persisted. The result is returned as an
   `Admitted` narration asset plus measured ranges/captions; no accepted revision is changed by import alone.
5. The caller creates a candidate via the scoped `changeNarrator(language, voice: .recording(assetDigest), ...)`
   path, passing the admitted narration and measured ranges. Commit follows the normal scope, stale-head and
   atomic publication rules. If any step fails/cancels, no narration/mix/caption asset is admitted to the
   accepted graph and the previous edition/readiness remains.

### Refusals (closed `AudioFailure` reasons; EN/VI text + recovery)

| Condition | Reason |
|---|---|
| Rights not confirmed, file not readable/unsupported, empty, non-finite, >32 MiB/cap | `missingNarration` / `unsupportedRecording` / `unreadableRecording` |
| File count/order mismatch, duplicate/missing line, empty line | `wrongNarrationCount` |
| Decoded total >1,440,000 frames | `narrationTooLong` |
| Cue <48 frames, overlapping/unsorted, >30 s, > narration frames, non-increasing ms, text mismatch | `timingConflict` / `invalidCaptions` |
| Non-cleared/incorrect provenance/asset kind or cancelled/stale commit | `invalidVoice` / `staleBase` |

## 2. Qualified preset generation (VieNeu v3 Turbo, optional)

### Preconditions

- The build has `VoicePack.runtimeQualified == true` only from the owner-recorded OD-2 qualification evidence; the
  exact pinned offer/model/codec files are installed and verified (bytes + SHA-256 + signature/identity) and the
  chosen preset is in the offer roster. An unqualified build, missing/tampered pack, unverified file, changed
  preset roster or unsupported route shows the distinct reason and **never** generates or substitutes a source.
- The edition script has 1–16 lines, each non-empty, single-line (no CR/LF/NUL/control), ≤256 UTF-8 bytes,
  matching the existing helper roster; non-matching scripts are refused (`unsupportedRecording`/`invalidRequest`)
  and directed to per-line recording import.
- The creator explicitly starts "Generate narration with {preset}" for one edition and confirms the shown local
  processing/pack terms; this is not a vendor call and consumes no provider quota. The UI states if the pack must
  be installed first; pack download/consent uses the existing `VoicePack` offer showing revision, bytes, source
  and terms links, pinned verification and atomic activation. Declining/cancelling downloads nothing and leaves
  the previous edition unchanged.

### Helper invocation and validation

- Run only the app-bundled signed runtime (`python/bin/python3.12 -I -B render.py <installed-pack-dir>`), with a
  fresh app-owned private scratch directory (`0700`), minimal environment (`HF_HUB_OFFLINE=1`, no network, no
  inherited API credentials), current dir scratch, fixed argv, no shell, stdout/stderr bounded/null; request JSON
  via stdin only with exactly `{ "preset": string, "lines": [string] }`, ≤9216 bytes. One owned child, deadline
  90 s; timeout/cancel terminates/reaps only that child and admits nothing.
- The helper writes only `narration.wav` and `timing.json` in scratch; no model download, reference audio,
  cloning, streaming or other files. The parent checks regular-file type/size bounds (existing helper narration
  cap 6,000,000 bytes; timing list ≤ script count), decodes narration as finite 48 kHz PCM (≤1,440,000 frames),
  requires `timing.count == script.count`, contiguous/ordered ranges matching the decoded narration frame count,
  and derives captions via `ReviewAudio.captions`. A mismatch, unzipped/extra file, non-zero exit, timeout,
  cancellation or tampering is refused (`helperFailed` / `timingConflict`) with no partial asset.
- Admit one `.narration` asset with `Asset.provenance.origin = .preset(engine: PresetVoice.engine,
  modelRevision: installed.offer.revision, preset: preset)`, non-empty source "Verified VieNeu preset pack",
  rights naming the exact pack/preset licence (existing offer evidence) and `exportUse = .cleared`. Store
  `VoiceBinding.preset(PresetVoice(...), assetDigest)` in the accepted edition after the scoped commit. Record
  exact model/codec revision and preset; no raw prompt/output transcript enters the package.

## 3. Captions and SRT

- `ReviewAudio.captions(for:measuredRanges:)` returns one cue per script line in order; each cue's `lineID` and
  text are the accepted line's values verbatim (NFC preserved, no normalization or translation); timing is the
  measured `AudioSampleRange`. `ReviewAudio.validateCaptions` and `CutEdition.validate` enforce: 1–64 lines,
  unique line IDs, cue count == script count, cue text byte-identical, non-empty/no newline/NUL/≤1024 bytes,
  `range.start >= previousEnd`, `range.end <= 1,440,000`, `range.endMilliseconds > range.startMilliseconds`.
- SRT uses existing `ReviewExport.srt`: cue index 1-based, timestamps `HH:MM:SS,mmm` from `startMilliseconds =
  start / 48` and `endMilliseconds = end / 48`; UTF-8, exact text, blank separators, ≤80 KiB. The SRT must be
  reproducible byte-for-byte from the accepted cues and is written only to the staged export folder; export
  checks delivered bytes equal generated bytes and refuses before publication on mismatch.
- No word-level/karaoke timing, no auto-trim/stretch, no captions from unapproved user-entered timing. If
  timing/speech exceeds 30 s, or a caption has 0 ms span, refuse and keep the last good accepted edition.

## 4. System Voice boundary

- Existing `SystemVoicePreview` (`AVSpeechSynthesizer`/OS voice) remains private, personal preview only. It is
  never admitted as a `.narration` asset, never written into a voice binding, package or export, and never
  silently selected as a fallback for recording/preset failure. Existing readiness blocker `.privatePreviewVoice`
  remains; preview/export with it stays blocked with the existing EN/VI reason and a recovery to supply cleared
  narration.
