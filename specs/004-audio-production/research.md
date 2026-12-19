# Research: Bilingual narration, captions, music and SFX production

No sub-dispatch. Inputs: [gap audit](../../docs/research/gap-audit-2026-12-19.md),
[R2 audio research](../../docs/research/R2-audio-assembly.md), [owner decisions 1–12](../../docs/research/DECISIONS.md),
the existing 001/002 contracts and the `main` source at 2026-12-19. **UNVERIFIED** means no evidence yet; each
item maps to a plan task or qualification gate below.

## R-01 Narration sources and timing

- **Finding**: The existing `ReviewFixture`-style fixture path proves mix/export but the app has no narration UI. The existing
  `VoicePack.synthesize` helper accepts 1–16 lines × 256 UTF-8 bytes and emits `narration.wav` plus `timing.json`
  line ranges; `ReviewAudio.captions` already builds cues from measured ranges and rejects non-increasing ms.
- **Decision (recommended OD-1/OD-2)**: v1 exportable narration is either per-line rights-cleared WAV/AIFF
  recordings (decode to 48 kHz stereo, measure decoded sample lengths, concatenate in script order) or the
  optional VieNeu v3 Turbo preset helper once qualified. No ASR/forced alignment, cloning, trimming, pitch/rate
  change or other TTS engine in v1. Per-line recordings are simple, deterministic and rights-auditable.
- **Alternatives**: WhisperKit/forced alignment of a single full recording (new dependency, uncertain VI quality,
  needs alignment rights); native Swift TTS port (large, unproven quality); allow a full file with manual cue marks
  (more UI state and timing edits). Deferred.
- **UNVERIFIED**: real recording decode sample counts/resampling on arbitrary WAV/AIFF variants; VieNeu EN/VI
  quality, latency and output rights (already tracked as 001 T047/T048 and OD-2). Fixtures use WAV 48 kHz PCM.

## R-02 Preset helper safety and provenance

- **Finding**: `VoicePack.runtimeQualified` is `false`; the pinned arm64 Python helper `render.py` runs offline with
  a 90 s watchdog and exact model/preset pins, and `VoicePack.synthesize` already rejects unqualified installs.
  `render.py` outputs mono 16-bit 48 kHz narration plus `timing.json`; current fixture caps are 6,000,000 bytes.
- **Decision**: keep the existing signed-helper path and `runtimeQualified` gate. App generation is an explicit
  local action (no vendor call, no quota) requiring the verified installed pack; exact preset/model/engine are
  recorded in `VoiceBinding.preset` and asset provenance. If the build is unqualified or the pack is missing or
  tampered, show the reason and offer recording import; never substitute System Voice or another pack.
- **Alternatives**: run the helper from a shipped but unsigned draft (forbidden by Principle III/II); build a new
  native TTS runtime (out of v1); relax line/length caps (no evidence for >30 s cut). None chosen.

## R-03 Caption timing and SRT

- **Finding**: `CaptionCue.range` is 48 kHz sample offsets; `ReviewAudio.validateCaptions` requires one cue per
  script line, exact text match, non-overlap, end in [0, 1,440,000] and increasing milliseconds
  (`start/48` / `end/48`). `ReviewExport.srt` writes UTF-8 SRT from cues and tests exact Vietnamese bytes.
- **Decision**: derive cue ranges directly from the measured narration line ranges (recording import: decoded
  sample frames per line concatenated contiguously from 0; preset: helper `timing.json` verified against decoded
  narration frame count). One cue per script line, text copied byte-for-byte from the accepted script, no gaps,
  no word-level alignment, no auto-trim. Refuse empty/non-positive-millisecond cues, count mismatches, over-30 s
  narration and range overflow with `timingConflict`/typed issues before accept.
- **Alternatives**: karaoke/word timing (out of scope); ASR alignment (deferred); automatic time-stretch to fit
  30 s (would manipulate speech and rights; refused). **UNVERIFIED**: behavior under all AIFF encodings; fixture
  matrix covers advertised PCM WAV/AIFF.

## R-04 Music source and provider score output

- **Finding**: `ReviewScore` already validates tempo 40–240, 1–4 tracks, programs 0–127, 1–255 notes/track,
  ≤512 events, ≤16 simultaneous notes, 30 s-max ticks and canonical MIDI ≤8 KiB, and renders with pinned FluidR3
  GM. `MusicPack` verifies an exact 148 MB full bank or 4-program subset; no app caller composes or binds music.
- **Decision (OD-4)**: one shared episode-level score from one explicitly approved text-provider request, using
  the existing qualified text routes and runner with a closed `ScoreV1` JSON schema (same bounds as `ReviewScore`,
  plus a version field). The provider receives only bounded text data (product name, brief, approved script EN/VI
  and shot durations); no attachments, tools or audio. Validate → canonical MIDI → verify installed pack → render
  `.music`; persist both score and music stems with provider/model/engine and bank digest provenance. Explicitly
  allow "no music" when the creator chooses; never silently substitute a local composer, bank or route.
- **Alternatives**: local deterministic composer template (small but does not satisfy DECISION 4's
  LLM-composed MIDI and adds a second musical path); generative AI music ML model (non-MIT/NC traps and size; R2
  rejects for v1); import user MIDI (useful future, not in this slice). All deferred.
- **UNVERIFIED**: First-try validity of a 4-track bounded score schema on the real qualified text routes; test
  stored replies and a fake child first, live trial only by separate owner approval. Real pack render is covered by
  existing opt-in `RealMusicPackTests` and fixture pack mock tests.

## R-05 Score request consent, cap and failure

- **Finding**: 001 text operations cap one call per approval; 002 allows a shown capped batch of up to 3 scene
  calls under Constitution 2.1.0; `ProviderProcess` enforces stdin 64 KiB, stdout 2 MiB, no tools, one live cloud
  attempt app-wide, no uncertain retry. ProviderPurpose currently has plan/edit/still/qualification/
  characterPropose/scene calls; none compose scores. Existing text deadline is 120 s.
- **Decision (OD-5)**: add `ProviderPurpose.scoreCompose` with text capability, **cap 1** and no follow-ups.
  Consent names vendor/route, 1 call, the exact data categories, no attachments and included-quota/no-paid note.
  Decline/cancel sends nothing; invalid/truncated/out-of-bounds reply is refused without render; timeout or lost
  response is uncertain and not retried; any route loss/qualification change stops. Each new score composition is
  a fresh action/consent. No API-key fallback or vendor fallback.
- **Alternatives**: allow 1 draft + 1 repair (more quote use, more consent complexity; not needed if schema is
  simple); reuse the plan consent (forbidden: different operation/data); auto-retry invalid reply (forbidden).
- **UNVERIFIED**: exact wording fit with existing localized consent sheet; T003 compares 001/002 wording and
  records the confirmed text before UI implementation.

## R-06 Cleared SFX source and deterministic plan

- **Finding**: `ReviewAudio.EffectCue` accepts asset, start sample and gain (0–1), mixture enforces ≤32 cues, each
  clip must fit inside the 30 s mix; `Asset.kind .effect` exists; no sample catalog or planner exists. R2 advises
  bundled cleared one-shots/ambiences with per-file manifest, no NC/ambiguous licensing, deterministic event layer
  first.
- **Decision (OD-3)**: use a small CamStudio-owned original SFX set (commissioned/in-house) with an exact manifest
  (id, tag, file, bytes, SHA-256, rights/provenance) validated at release and load. Closed tags map canonical
  cut events to one catalog asset each; planner is deterministic, local, no provider call, ≤32 cues, fixed gains
  and anchors: shot transitions at internal shot boundaries, product intro at the first line start, claims at
  fact-line starts, closing at the last caption end when its clip fits; skip clips that would overrun the cut;
  process events in canonical order and stop at 32. Disabling effects removes all cues.
- **Alternatives**: generated SFX (model/licence/size; v2), third-party sample packs (more licence/attribution
  surface; only if owner changes OD-3), arbitrary freehand SFX editor (out of v1). **UNVERIFIED**: exact owner
  asset list and per-file provenance; fixed now only as a pending owner gate in T001 and release checks.

## R-07 Mix, ducking and loudness

- **Finding**: `ReviewAudio.mix` already takes narration/music/effects, lowers music under speech with smoothed
  attack/release, applies two-pass gain/limiter targeting −23 LUFS ±0.5 LU and ≤−1 dBTP, and `ReviewExport`
  re-measures delivered AAC; existing tests cover fixture export and real music pack.
- **Decision**: reuse `ReviewAudio.mix` and `ReviewExport` unchanged in behavior; extend provenance/source checks
  for assembled recordings, composed music and catalog effects. Both editions share music/effects and duck
  independently from each edition's caption cues. No FFmpeg; no alternate loudness target; no silent gain-only
  fallback when loudness fails — refuse with `loudnessOutOfRange` and keep accepted edition.
- **Alternatives**: per-edition music or loudness presets (product surface not asked); real-time DSP (not needed
  offline). **UNVERIFIED**: measured loudness on new fixture combinations (music+SFX, SFX only, recording import);
  tests and measurements cover them.

## R-08 Package persistence and legacy compatibility

- **Finding**: existing `CutEdition` stores voice/captions/mix; `Episode.record` currently lists only voice/mix
  audio digests. Score/music/effect assets are not referenced in episode snapshots, so they would not survive
  move/reopen or scoped edit rebuild. `ArtifactGraph` already names `.score`→`.music` and `.mix` dependencies on
  narration, music and effect digests.
- **Decision**: add optional `Episode.audio` (`scoreAssetDigest`, `musicAssetDigest`, `soundEffectsEnabled`,
  `effectCues`) with validation rules; include all referenced narration/score/music/effect/mix assets in snapshot
  records; keep legacy packages decoding to nil audio. For pre-004 readers, run the compatibility spike (T002):
  either a format/version guard so audio-bearing packages are refused unmodified, or archived-reader proof that
  no silent stripping/rewriting is possible. Prefer a minimal version guard only if legacy packages still open.
- **Alternatives**: store stems only inside mix (cannot re-mix on narrator/music/SFX edits); change all packages to
  a new format version unconditionally (forces unnecessary migration); rely on old readers ignoring optional
  fields (unsafe). **UNVERIFIED**: exact old-reader behavior and chosen guard mechanism; spike T002 records it
  before Core implementation.

## R-09 Scoped edits and artifact ownership

- **Finding**: `EditOperation` currently supports gradeScene, changeNarrator and replaceScene; `changeNarrator`
  already recalculates captions from `measuredRanges` and creates a mix but requires the narration asset to be
  available and has no first-binding UI. `ArtifactGraph.review` models audio dependencies but has no music/SFX
  operation targets; `EditScope.targetIDs` is a set while `scope(target:)` accepts one target.
- **Decision**: reuse `changeNarrator` for first/REPLACEMENT narration completion (voice nil or different) and add
  typed operations for score/music replacement/removal and SFX plan toggle; extend Core artifact graph/scope to
  support a set of effect targets and to declare dependents `.mix(en)`, `.mix(vi)`, previews/exports. Producer
  candidates only return mix/score/music/effect assets they created; app/commit rechecks base head, epoch, scope
  and unchanged preserved IDs. All preserved media are byte-identical.
- **Alternatives**: a separate audio document/editor (duplicates package/undo/revision rules); regenerate whole
  episode on any audio edit (violates scoped regeneration and wastes renders); hand-edit package fields (no
  validation/approval). None chosen.

## R-10 Native UI, consent and blocked states

- **Finding**: existing `ReviewView`, `PromptEditView`, `ReviewExportCommands` have photo import, grade edit and
  export readiness but no narration/music/SFX controls. Existing `VoicePack`/`MusicPack` offer source/size/terms
  and atomic consent flows; `ReviewExportCommands` already blocks on missingNarration/missingMix/missingCaptions
  and private System Voice. `Localizable.xcstrings` covers EN/VI.
- **Decision**: add an edition audio panel with status rows and actions: narration source (recording import /
  preset if qualified), captions preview, music (compose/remove/no music), SFX toggle, mix/rebuild, blockers and
  preview/export. Consent sheets show exact OD-5 wording and pack/terms details; failures show distinct reason +
  recovery; every action has keyboard/focus/VoiceOver labels. No new window/scene; stays inside the document.
- **Alternatives**: force all audio completion before showing any readiness (less recovery); hide disabled sources
  (violates honest status); use sheets for file picking without rights text (rights risk). **UNVERIFIED**: spoken
  VoiceOver and real keyboard matrix for new panels; native QA task records actual results.

## R-11 Evidence separation

- **Finding**: 001 has media qualification gaps (T047/T048/T050) and 002 has live style trials pending; fixture
  tests currently prove path wiring but not listener quality, live provider behavior or signed release truth.
- **Decision**: keep default tests synthetic (stored replies, fixture recordings/catalog/pins, fake helper),
  collect real-Mac measurements separately and record owner-gated qualifications (VieNeu runtime/listener,
  live score route, real music pack) only when actually run. Mark every skipped item unverified; do not enable
  unqualified voice/route or ship unprovenanced SFX/music. **UNVERIFIED**: listener intelligibility (EN/VI), real
  provider score first-try rate, live pack download/install on clean profile; tasks record them separately.
