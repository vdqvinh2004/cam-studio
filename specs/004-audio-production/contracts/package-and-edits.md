# Contract: package persistence, scoped audio edits and readiness

This contract defines the accepted-package additions, scoped-edit and publication behavior, and the app's
readiness/consent surface. It extends 001 `contracts/media.md`/`document-and-ui.md` and 002 scoped-edit
contracts; it does not create a second package writer or editor.

## 1. Package additions and asset references

- Add optional `Episode.audio: EpisodeAudio?` with `{scoreAssetDigest?, musicAssetDigest?,
  soundEffectsEnabled, effectCues[]}`. `scoreAssetDigest` is present iff `musicAssetDigest` is present;
  `effectCues` is empty iff `soundEffectsEnabled` is false and otherwise equals the deterministic cleared plan.
  Legacy packages decode `audio == nil` and keep working/exporting with their existing voice/captions/mix.
- `CutEdition.voice`, `CutEdition.captions` and `CutEdition.mixAssetDigest` remain the edition's export truth.
  `Episode.record(revisionID:)` must include every digest in the accepted snapshot: existing visual digests plus
  for each edition voice + mix, and `audio.scoreAssetDigest`, `audio.musicAssetDigest` and every
  `effectCues[].assetDigest`. Referenced digests must resolve in package media with admissible kind, format,
  provenance, export use and bounds; unreferenced/candidate assets do not become accepted dependencies.
- Asset kinds/formats used: narration/score/music/effect/mix as existing declared kinds; score `.mid`;
  narration/music/effect/mix `.wav`/`.aiff` (existing admitted PCM formats). Content addressing is lowercase
  SHA-256 of copied bytes; identical digest must have an identical full `Asset` record (including provenance)
  or the commit is refused; no duplicate records with differing provenance. Package contains no original
  recording filenames, machine paths, provider prompts/replies, credentials or live job state. All accepted
  stems and provenance are portable and reopen offline without original source files.
- Provenance requirements: recording narration `.userImport` + confirmed rights/source; preset narration exact
  `.preset(engine:modelRevision:preset:)`; score exact provider/route/CLI identity (or owner-approved built-in
  source) with source/rights; music exact pinned FluidR3 GM 3.1/edition bank digest; effects catalog manifest/file
  identity and licence; mix cleared stems. Every asset used in an export must have `exportUse == .cleared`.
  Provenance text is bounded and cannot be empty or contain raw model prose.
- **Compatibility gate (T002)**: run an archived pre-004 reader against a new audio-bearing fixture. A pre-004
  reader must not open-and-silently-strip accepted audio data. The implementation must add the minimal guard
  selected by the spike (for example a package-format-version bump that new readers accept for legacy and new
  packages while old readers refuse new packages unchanged, or archived-reader proof that refusal already
  occurs). If a guard changes format/version, all old packages must still open/export. Record the exact mechanism,
  old-reader output/refusal and new-reader legacy/new round-trip in evidence before implementation; if no safe
  mechanism fits, stop for owner decision instead of silent field ignore.

## 2. Scoped audio edit operations

All operations use the existing `EditIntent`/`ArtifactGraph`/compare-and-commit flow: base revision must equal
the live accepted head and expected document epoch, scope is recomputed locally (never trusted from UI), and the
app shows the target/preserved scope before applying. Only target + dependent artifacts may be rewritten; every
preserved accepted media file must remain byte-identical. Cancelled, failed, stale, late, superseded or
uncertain results never publish; old accepted revisions remain immutable. `Asset` dedupe requires identical
record. Candidate asset creation returns only new assets and the candidate episode; publication is atomic via
the existing package writer and normal save path.

| Operation | Target artifact IDs | Dependent artifact IDs | Preserved IDs | Validation / behavior |
|---|---|---|---|---|
| `changeNarrator(language, voice)` (extended first binding) | `.narration(language)` | `.captions(language)`, `.mix(language)`, preview/export(language) | all shots/visuals, other edition (narration/captions/mix), `.score`, `.music`, every `.effect(digest)` | Accepts `edition.voice == nil` or a different cleared voice; requires admitted narration matching `voice` (kind `.narration`, exportable, origin/provenance matching recording/preset) and measured ranges for every script line; builds captions via `ReviewAudio.captions`, mix via `ReviewAudio.mix` using shared accepted music/effects if present; records created narration+captions/mix assets; refuses no-change/stale/invalid voice; no other edition or visual byte changes. |
| `setMusic(scoreAssetDigest?, musicAssetDigest?)` | `.score` and/or `.music` | `.music` when score changed; `.mix(en)`, `.mix(vi)`; preview/export both editions | all shots, both narrations, both captions, every `.effect(digest)` | Both digests present or both nil. Present: assets exist/cleared, score canonical valid, music verified rendered from that score/pack with provenance; rebuild both edition mixes using existing narration/captions/effects. Nil: remove score/music; rebuild both mixes without music; editions remain exportable. No partial state/invalid pack/unsupported program; stale/cancel no change. |
| `setSoundEffects(enabled)` | set of affected `.effect(digest)` IDs (old cues ∪ new cues) | `.mix(en)`, `.mix(vi)`; preview/export both editions | all shots, both narrations, both captions, `.score`, `.music` | `enabled == true` requires canonical deterministic plan from current accepted cuts/catalog (0–32 valid cues); `false` clears cues. Rebuild both mixes; invalid/tampered/over-cap/over-cut cue refused before commit. No arbitrary cue editor in v1. |
| Common no-op/stale rules | Scope target IDs must resolve to the operation's sanctioned targets and changed values; `scope` equality checked against UI-approved scope | Any preserved ID changed → `changedPreservedInputs`/`scopeChanged` | Preserved accepted media digests and unrelated edition bytes unchanged | Stale base/epoch → `staleBase`; no-op (same voice/music state/enabled plan) → no revision; asset same digest different record → refuse; failure/cancel drops candidate; old accepted revision stays head. |

Undo/redo restores the prior accepted revision and its media/readiness exactly; redo restores the candidate
without rewriting unrelated media. Reopen after move reproduces digests, readiness, captions/SRT, mixes and
playback offline.

## 3. Readiness, preview and export behavior

- Per selected edition, the app computes and displays a readiness state: narration (`missing`, cleared
  recording, cleared preset, preview-only, unqualified, tampered), captions (`missing`, `measured`, `invalid`),
  mix (`missing`, `built`, `stale`), music (`none`, verified, pack missing, program unsupported, tampered),
  SFX (`disabled`, planned, catalog invalid) and provider route state where applicable. Each unresolved state has
  a distinct EN/VI reason and a recovery action (import, install/verify pack, compose/remove music, enable/disable
  SFX, retry with new consent, discard stale work). Status must not rely on color alone.
- Export is enabled only when a completed edition has cleared narration, valid measured captions and a valid
  accepted mix (and build/readiness checks pass); explicitly choosing no music is valid, and SFX is optional.
  Saved accepted audio previews/exports offline; failed/cancelled export publishes nothing and leaves previous
  outputs/accepted project intact. Preview uses the same accepted stems/captions/mix or the staged candidate
  view; preview/export never contacts a provider or downloads a pack automatically.
- Blocking/waiting rules: one live cloud attempt app-wide; provider score request owner is exclusive; while an
  audio job/export runs, overlapping conflicting operations show busy/disabled states rather than starting.
  A late provider/helper result after cancel, close, head change, route loss or qualification change is dropped.
  An unconfirmed publication is reported without silent retry.
- UI strings: complete EN and VI copy for all states/actions/errors/accessibility labels; keyboard focus order,
  focus restoration, VoiceOver labels/values, small/large windows and Light/Dark are checked in native QA. The
  consent sheet uses the exact score wording in `contracts/score-and-sfx.md`; recording rights text and pack
  offer source/size/terms are confirmed in research T003 and shown before the corresponding read/download.
- Source/pack consent: recording rights affirmation before reading any file; voice pack install terms/size and
  exact pin verification before download/activation; music pack terms/source/size before consent; SFX catalog
  is bundled/local with no download; no A/V System Voice or Personal Voice enters an export. Declining any
  consent reads/downloads nothing and leaves accepted state unchanged.
