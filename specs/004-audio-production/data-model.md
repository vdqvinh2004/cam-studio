# Data Model: Bilingual narration, captions, music and SFX production

`Entity.field` rows are canonical constraints for implementation tasks. Existing 001/002 types keep their
meaning; new fields are additive and optional for legacy packages. JSON is UTF-8. Package and provider data are
untrusted; admission/read use the same strict validation. Field shapes and wire contracts are in the [contracts](contracts/).

## AudioSampleRange and CaptionCue (Core, existing with new sources)

| Field | Constraint |
|---|---|
| `AudioSampleRange.start` / `.end` | Integer 48 kHz sample offsets; `0 <= start < end <= 1,440,000` (30 s); ordered, non-overlapping when listed per edition; at least 48 samples (1 ms) so SRT milliseconds strictly increase. |
| `AudioSampleRange` source | Measured from decoded narration line samples: per-line recording files concatenated in script order from 0, or the qualified helper's `timing.json` verified by decoding the output narration. No user-entered absolute offsets or time stretch. |
| `CaptionCue.lineID` | UUID of the corresponding script line in the same edition; exactly one cue per script line in script order. |
| `CaptionCue.text` | Non-empty UTF-8 equal byte-for-byte to the accepted script line text (including Vietnamese diacritics), no newline/NUL; ≤1024 UTF-8 bytes (existing limit). Media-derived timing never edits text. |
| `CaptionCue.range` | The measured `AudioSampleRange`; `ReviewAudio.validateCaptions` rules apply: ordered, non-overlapping, inside 30 s, endMilliseconds > startMilliseconds. |
| `ReviewExport.srt` output | UTF-8 sidecar derived from cues; timestamps are `start/48` and `end/48` milliseconds, zero-padded; cue count/order/text match cues; ≤80 KiB (existing limit). |

## Narration assets and edition completion (Core/Media/App)

| Field | Constraint |
|---|---|
| `CutEdition.voice` | Optional until completed; completed edition requires a `VoiceBinding`. `.recording(assetDigest)` requires an exportable `.narration` asset with origin `.userImport`; `.preset(PresetVoice, assetDigest)` requires exact provenance origin `.preset(engine:modelRevision:preset:)` and an exportable narration asset. |
| `CutEdition.captions` | For completed edition: one `CaptionCue` per script line; derived from measured ranges; empty only on an incomplete edition. |
| `CutEdition.mixAssetDigest` | Optional until completed; completed edition requires an exportable `.mix` asset; mix must be built from the edition's cleared narration, accepted music (or none) and accepted effect plan. |
| Recording import input | One regular WAV/AIFF file per non-empty script line in script order, selected only after an affirmative rights confirmation. 1–64 files for the edition (matching script count); each file admitted through existing media checks, decoded to finite 48 kHz stereo; decoded total ≤1,440,000 frames; each line non-empty; input file ≤32 MiB and total read bounded; no symlink/path traversal; source paths never stored. |
| Assembled recording narration | One `.narration` asset (format `.wav` or `.aiff`) produced by concatenating decoded lines in order with no gaps; origin `.userImport`; source/rights record the confirmation and that it was assembled from the user's per-line recordings; `exportUse` `.cleared`; decoded length ≤1,440,000 stereo frames; asset digest is SHA-256 of the actual copied bytes. |
| Preset generation request | Explicit user action per edition; only when `VoicePack.runtimeQualified` is true and the exact pinned pack is installed/verified. Helper stdin request `{preset, lines}` with 1–16 lines, each ≤256 UTF-8 bytes and single-line; existing preset roster only; no reference audio/cloning/streaming; no network. |
| Preset generation output | Existing helper `narration.wav` (mono 16-bit 48 kHz, ≤30 s / 1,440,000 frames, bounded bytes matching existing helper cap) plus `timing.json` (list of `AudioSampleRange`, count == script lines, ordered/contiguous). App decodes output and verifies ranges against actual sample frames before admitting a `.narration` asset with exact preset provenance and `.cleared` export use. Failure/timeout/cancel/tamper admits nothing. |
| System Voice | `SystemVoicePreview` may remain in the UI private preview only; never persisted, never a narration asset/voice binding, never exportable. Existing `.privatePreviewVoice` readiness blocking for preview/export remains in force; this feature does not weaken it. |
| Caption timing conflict | Wrong line count, missing/extra timing, empty/short line (<48 samples or ≤0 ms), overlap, unsorted ranges, range >1,440,000, last cue end > decoded narration frames, mismatched text, or narration >30 s: refused with a typed timing/invalid issue; accepted edition and assets unchanged; never trim/stretch. |

## Episode audio assembly (Core, new optional field on `Episode`)

| Field | Constraint |
|---|---|
| `Episode.audio` | Optional `EpisodeAudio`; absent (`nil`) in legacy packages and while no accepted music/effects exist. If present, all references validate; absence never blocks read/export of legacy completion. |
| `EpisodeAudio.scoreAssetDigest` | Optional digest of an exportable `.score` asset (`.mid`, canonical MIDI ≤8 KiB). Present iff `musicAssetDigest` is present. |
| `EpisodeAudio.musicAssetDigest` | Optional digest of an exportable `.music` asset rendered from `scoreAssetDigest` with the verified pinned FluidR3 GM pack; decoded length exactly 1,440,000 stereo frames at 48 kHz (or existing render contract); provenance names exact score source/provider identity and music pack identity/digest. Absent means explicit "no music". |
| `EpisodeAudio.soundEffectsEnabled` | Boolean, default `false` when `Episode.audio` is absent. Controls the deterministic SFX plan. |
| `EpisodeAudio.effectCues` | Ordered canonical list of 0–32 `SoundEffectCue`; empty iff `soundEffectsEnabled == false`; when enabled equals the deterministic plan from the accepted shots/captions and the verified cleared catalog (see below). Each referenced `.effect` asset is exportable and from the owner-approved catalog. |
| `EpisodeAudio` provenance | Score asset records exact composer source: provider vendor + qualified CLI/version or explicit built-in source, with non-empty source/rights and no raw prompt/reply. Music records exact pinned bank digest/edition and "Original note arrangement"/licence notice. Effect assets record per-file source/licence manifest identity. All exportable assets are `.cleared`. |
| `Episode.record` / Revision snapshot | `Episode.record` MUST include digests of voice, score, music, every effect cue asset and mix in the accepted snapshot's `assetDigests`; no referenced stem may be omitted. Package validation checks all referenced digests exist, have admissible kinds/provenance/export use and decode bounds; unreferenced/stale assets are not accepted as dependencies. |
| Legacy/forward compatibility | Legacy packages decode `audio = nil` and open/export with existing voice/mix/captions. Audio-bearing packages must carry the compatibility guard chosen in T002 so a pre-004 reader cannot open-and-strip them; if the guard is a format-version bump, readers accept legacy and new format versions while old readers refuse new ones unmodified. No silent migration on read. |

## ScoreV1 and music (Core/Providers/Media)

| Field | Constraint |
|---|---|
| `ScoreV1.version` | Required integer `1`; any other value refused. |
| `ScoreV1.tempo` | Required integer 40–240 BPM; combined with ticks/notes must keep all notes within 30 s. |
| `ScoreV1.tracks` | Required array 1–4; each object only `program` (integer 0–127) and `notes` (1–255 notes). Unknown keys refused. |
| `ScoreV1.tracks[].notes[]` | Required `startTick`, `endTick`, `pitch`, `velocity`: integers; `startTick >= 0`, `endTick > startTick`, `endTick <= maxTick` (30 s at tempo), `pitch` 0–127, `velocity` 1–127. No duplicate/overlapping active voice on the same pitch/channel. |
| Score totals/encoding | Events `tracks.reduce(0, { $0 + notes.count * 2 + 1 }) <= 512`; at most 16 simultaneous active notes across all tracks; canonical MIDI bytes 14–8,192; no sysex/lyrics/samples/external refs; one canonical encoding for a given score. |
| `ScoreV1` request | Provider purpose `scoreCompose`, text capability, exactly 1 call per approved request, no follow-ups. stdin bounded to the existing text limit 64 KiB (payload includes product name ≤256 bytes, brief ≤8 KiB, approved script EN/VI lines within existing limits, shot durations); stdout ≤2 MiB; stderr retained ≤16 KiB; deadline existing 120 s text capability; one live cloud attempt app-wide. No attachments/tools. |
| Score response handling | Strict schema decode + Core validation before any render; truncated/multiple/prose/fence/unknown-key/out-of-bounds/over-limit replies refused with distinct `invalidOutput`/domain reason; no partial MIDI or music asset; uncertain timeout/lost response never retried automatically; late reply after cancel/route loss dropped. |
| Music rendering | Only after pack verification: full bank or subset accepted programs 0,32,48,73 only; program outside installed subset returns explicit full-pack-required block, never substitutes. `ReviewScore.render` produces `.music` with rendered PCM exactly 30 s (1,440,000 frames stereo 48 kHz), exportable, provenance naming `FluidR3 GM 3.1 / <bank digest>` and source/rights; no new music model or bank fallback. |
| Score provenance | `.score` asset records whether from qualified text route (vendor/CLI identity) or owner-approved alternative; no raw prompt/reply; the accepted score and music are content-addressed and immutable. |

## Sound-effect catalog and plan (Core/Media/App/scripts)

| Field | Constraint |
|---|---|
| `SoundEffectCatalog` | Owner-approved pinned set (recommended OD-3: CamStudio-owned original); each entry `{id, tag, file, bytes, sha256, licence, source, provenance}` in a manifest/resource bundle. Exact bytes/SHA verified before load/use; unknown/missing/tampered entry refused; no network at render; per-file provenance recorded in admitted `.effect` assets. |
| `SoundEffectTag` | Closed set `transition`, `productIntro`, `claim`, `closing`; each tag maps to exactly one cleared catalog asset for v1. No free-form tag/model text. |
| `SoundEffectCue` (Core) | `assetDigest` of an admitted cleared `.effect` asset from the catalog; `startSample` integer `0 <= startSample < 1,440,000`; `gain` finite in `0...1`; `tag` in the closed set. Array order is canonical; equality compares `(tag, assetDigest, startSample, gain)`. At most 32 cues per episode; every clip must decode to fit within `1,440,000 - startSample` frames. |
| `SoundEffectPlanner` rules | Deterministic local plan, no provider call. Canonical event order: internal shot boundaries after the first (`transition` at shot start sample), first script line start (`productIntro` at its measured `range.start`), each fact-line start (`claim` at its measured `range.start`), and `closing` at last caption end when its clip fits. Fixed catalog/gain mapping is defined in the contract; emit at most 32 cues, skip any cue whose clip would overrun the cut, same accepted cut+catalog → identical cues. `ReviewAudio` mix adds them additively after music bed; no cue may defeat the loudness target. |
| `sfxEnabled` toggle | `false` removes all cues and leaves narration/music/mix exportable; `true` produces the canonical plan; no arbitrary timing/gain editor in v1. Invalid/over-cap/tampered cues or clips are refused before commit. |

## Audio operations, scope and artifacts (Core/Media/App)

| Operation | Target(s) | Dependent IDs | Preserved IDs | Rules |
|---|---|---|---|---|
| `changeNarrator(language, voice)` (existing, extended for first binding) | `.narration(language)` | `.captions(language)`, `.mix(language)`, preview/export(language) | all shots/visuals, other edition incl. its narration/captions/mix, `.score`, `.music`, all effect IDs | Allows first binding when `edition.voice == nil`; requires admitted cleared narration + measured ranges; builds captions and mix with accepted music/effects; refused stale/no-change/invalid voice; only one edition changes. |
| `setMusic(scoreAssetDigest?, musicAssetDigest?)` | `.score` (and/or `.music`) | `.music` if score changed, both `.mix(en/vi)`, previews/exports both editions | all shots, both narrations, both captions, all effect IDs | Either both digests present or both nil (remove); assets must exist/verified/cleared; both edition mixes rebuilt with their existing narration/captions/effects; removal keeps export valid; no partial state. |
| `setSoundEffects(enabled)` (canonical plan; or replace cue list only if owner approves custom editor—not v1) | affected `.effect(digest)` IDs (old ∪ new) | both `.mix(en/vi)`, previews/exports both editions | all shots, both narrations, both captions, `.score`, `.music` | Enabled plan must equal deterministic planner output and catalog/limits; disabled clears cues; both mixes rebuilt; invalid/tampered/over-cap refused before commit. |
| Common commit rules | Scope plan shown to user before apply; candidate has no publication authority | Only returned created assets plus accepted revision; compare-and-commit against live head/epoch/scope | Preserved accepted media bytes identical; revoked commit on close/cancel/newer save; late results dropped | Asset dedupe requires identical full Asset record; same digest with different provenance refused; old heads remain immutable; no retry of uncertain publication; App coordinates single writer. |

## Consent, pack and readiness state (App/Providers/Media, volatile)

| Field | Constraint |
|---|---|
| `ScoreCompositionRequest` | App-local volatile record: id UUID, base revision/episode id, route (enabled qualified text route), purpose `scoreCompose`, call cap 1, data categories disclosed (product name, brief, approved script EN/VI, shot durations), no attachments, quota/no-paid notice, deadline ≤120 s; not persisted/reusable. |
| `ProviderConsent` | One-use exact-operation consent; decline/cancel sends nothing; reused/other-purpose consent fails pre-spawn; uncertain timeout/lost response closes admission and requires reconciliation + fresh consent; no API-key/paid fallback; route must be enabled + terms read + qualified at each call. |
| `VoicePackOffer` / `PresetVoice` | Existing exact pinned offer: presets from authorized roster, model revision, codec/model file pins, bytes, SHA-256, licence/source/terms links. Installation requires affirmative consent after showing size/terms; unverified/tampered/already-installed/unqualified fails closed; `runtimeQualified` remains false until owner evidence (OD-2). |
| `MusicPackOffer` / SFX catalog offer | Music uses existing pinned FluidR3 GM full/subset pack with source/size/SHA/terms and atomic activation; SFX uses owner-approved manifest/resources verified at release/runtime (no third-party download unless owner amends OD-3). Missing/tampered/unsupported program/tag blocked with recovery; no substitution. |
| `ReadinessState` | For a selected edition: narration source/state (`missing`, `recordingCleared`, `presetCleared`, `previewOnly`, `unqualified`, `tampered`), captions state (`missing`, `measured`, `invalid`), mix state (`missing`, `built`, `stale`), music state (`none`, `composedVerified`, `packMissing`, `programUnsupported`), SFX state (`disabled`, `planned`, `catalogInvalid`), plus typed blocker/recovery. Export enabled only when narration cleared + captions valid + mix valid (music/SFX optional per explicit choice); preview/export never contact network; delete/cancel/failure leaves prior accepted state. |
| `AudioFailure` reasons | Closed distinct reasons (at least): missingNarration, wrongNarrationCount, unsupportedRecording, unreadableRecording, narrationTooLong, timingConflict, invalidCaptions, unqualifiedVoicePack, missingVoicePack, tamperedVoicePack, helperFailed, invalidScore, scoreOutOfBounds, providerUnavailable, consentDenied, cancelled, timeout, unknownCompletion, missingMusicPack, unsupportedMusicProgram, tamperedMusicPack, invalidEffects, tamperedEffectCatalog, loudnessOutOfRange, staleBase, invalidScope. Each maps to EN/VI text and a recovery; no silent fallback. |

## Relationships and publication

- `Episode` → optional `EpisodeAudio` (score/music/effect cues) and editions (`CutEdition` each with script,
  optional voice, captions, optional mix). `Episode.audio` is shared by both editions; narration/captions/mix are
  per edition. Every asset digest resolves in the package's content-addressed media store and is listed in the
  accepted revision record.
- Narration is independent of music/score/effects; captions depend on narration and script; music depends on
  score and pinned pack; mix depends on narration, captions, music (if any), effect cues (if any) and the loudness
  target; preview/export depend on visuals, captions and mix. This is the same dependency direction as the
  existing `ArtifactGraph`, extended for the new operations.
- Accepted bytes are immutable even if undo visits an older head. An audio candidate has no authority until scope
  check, validation, current base/epoch check and normal revision commit succeed. Cancelled, failed, late or stale
  work never changes the accepted package or export readiness.
