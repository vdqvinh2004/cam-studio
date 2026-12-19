# Feature Specification: Bilingual narration, captions, music and SFX production

**Feature**: `004-audio-production` | **Created**: 2026-12-19 | **Status**: Draft for owner review

**Input**: [Delivery gap audit](../../docs/research/gap-audit-2026-12-19.md#1-spec-004--bilingual-narration-captions-music-and-sfx-production),
[owner decisions 1–12](../../docs/research/DECISIONS.md), [R2 audio research](../../docs/research/R2-audio-assembly.md),
[CamStudio foundation spec](../001-camstudio-foundation/spec.md) and [Constitution 2.2.0](../../.specify/memory/constitution.md).
The proposed source, licensing, consent and call-cap choices that need the owner are listed with recommended
options at the top of [plan.md](plan.md#owner-decisions). Where the owner chooses a different option, the
affected requirements follow that choice.

This feature closes the gap between an accepted plan and a finished video. Today the app has audio libraries and
fixture tests, but a creator cannot supply or generate narration, time captions from it, add music and effects,
or produce an exportable mix inside the app. After this feature, each language edition can be completed from
cleared sources and exported offline.

## User Scenarios & Testing *(mandatory)*

### User Story 1 — Narrate and caption one language edition from a cleared source (Priority: P1)

A creator has an accepted 30-second bilingual product-review plan with shots and an English and Vietnamese
script. For one selected edition, the creator either imports one rights-cleared WAV/AIFF recording per script
line or, when the optional preset voice pack is installed and qualified for this build, generates the narration
with a chosen preset. CamStudio measures each line, builds timed captions from the approved script, previews the
narration and captions, and accepts them into the project. The other edition and all visuals stay as they were.

**Why this priority**: An edition without narration, captions and a mix cannot be exported; this is the missing
minimum for a finished bilingual video.

**Independent Test**: Start from the committed fixture plan with cleared fixture line recordings (and separately
a stored qualified-helper reply), complete EN and VI editions, verify measured caption ranges and SRT bytes,
save, move, reopen offline and export both native editions without a provider call.

1. **Given** an accepted plan with script lines and confirmed cleared recordings, **when** the creator imports one
   recording per line and accepts, **then** a cleared narration asset, measured caption cues and an edition mix
   are produced, the preview plays them, and only that edition's narration, captions and mix change.
2. **Given** an accepted plan and a verified installed preset pack in a build where generation is qualified,
   **when** the creator confirms generation for a language edition, **then** the local helper produces the
   narration and line timing, the captions use that measured timing, and the asset records the exact engine,
   model revision and preset.
3. **Given** a recording whose decoded audio exceeds the 30-second cut, is unreadable, has the wrong line count
   or is not cleared for export, **when** the creator tries to complete the edition, **then** the operation is
   refused with a distinct reason, nothing is accepted and the previous edition stays intact.
4. **Given** a preview-only System Voice or a build where the preset engine is not qualified, **when** the creator
   looks for narration, **then** System Voice remains private preview only and the preset path is disabled with
   its reason, while recording import remains available; export stays blocked until cleared narration exists.

---

### User Story 2 — Add locally rendered music and cleared sound effects (Priority: P2)

A creator wants background music and subtle sound effects on the accepted cut. The creator explicitly requests
a music score from a qualified text provider (one shown, capped call), or explicitly chooses to continue without
music. CamStudio validates the bounded score reply, renders it locally with the pinned music pack, adds a
deterministic plan of cleared sound effects at shot and line events, previews the result, and applies it. The
narration, captions and visuals are preserved, and both language mixes are updated and ready to export.

**Why this priority**: Music and effects are part of the promised finished review, but narration/captions can
already deliver a playable edition without them.

**Independent Test**: With a fixture bilingual edition, a stored score reply, a fake provider child and a fixture
cleared sound-effect catalog, compose and accept the score and effects; inspect the MIDI, rendered music stem,
effect cues, both mixes and exported audio; repeat with a missing music pack, an unavailable route, a declined
consent, an invalid score and an oversized effect plan and verify nothing is accepted or called silently.

1. **Given** an enabled qualified text route and an accepted edition, **when** the creator approves the shown
   one-call music request and a valid stored score reply returns, **then** the score is validated, rendered with
   the verified pinned music pack, saved with provenance, both edition mixes are rebuilt with ducking and the
   delivered mix still meets the loudness target.
2. **Given** no installed or verified music pack, or a score requiring a program outside the installed pack,
   **when** the creator asks to add music, **then** the app blocks rendering with a clear pack-install or
   unsupported-program recovery and does not substitute another bank; the creator may explicitly apply the cut
   with no music instead.
3. **Given** a qualified route, **when** the creator declines, cancels, loses the route or receives an invalid,
   truncated or out-of-bounds score, **then** no further provider call is made, no candidate is accepted and the
   previous accepted audio stays unchanged.
4. **Given** the cleared sound-effect catalog and an accepted cut, **when** the creator enables effects, **then**
   a deterministic plan of at most 32 cues is derived from shot and script-line events with bounded gain and
   timing, no provider call is made, the cues enter both mixes, and disabling effects removes them from the mixes.

---

### User Story 3 — Change one audio part without disturbing the rest (Priority: P3)

After an edition is complete, the creator changes one audio element: replaces the narrator for one language,
replaces or removes the music score, or turns the sound-effect plan on or off. CamStudio shows the exact scope
before applying it. Only the selected target and its dependent captions/mixes/previews/exports change; unrelated
accepted media stays byte-identical. Undo, redo, reopen and failed or stale attempts follow the same rules as the
existing visual edits.

**Why this priority**: Audio will be revised often after a first pass; scoped regeneration is a 001 promise and
must not silently rewrite other accepted work.

**Independent Test**: On a completed two-edition fixture, apply a narrator change for EN, a score replacement,
a music removal and a sound-effect toggle one at a time; compare accepted media digests before and after, undo and
redo after save, reopen offline, and exercise cancelled, failed and stale proposals.

1. **Given** a completed bilingual cut, **when** the creator accepts a new cleared narrator for EN, **then** only
   EN narration, captions and mix change; VI narration, captions and mix, all visuals, score, music and effects
   remain byte-identical, and export readiness stays valid.
2. **Given** a completed cut, **when** the creator replaces or removes the score/music, **then** score, music and
   both edition mixes change while all visuals, narrations, captions and effect cues stay byte-identical;
   removing music leaves both editions exportable.
3. **Given** a completed cut, **when** the creator changes the sound-effect plan, **then** only the affected
   effect set and dependent mixes change; invalid cue counts, gains or over-cut clips are refused before commit.
4. **Given** a proposal is cancelled, fails or becomes stale because the document moved, **when** it ends,
   **then** the accepted edition and readiness are unchanged and no late result can publish.

---

### User Story 4 — See clear rights, consent and blocked states (Priority: P4)

A creator always knows which audio source will be used, what leaves the Mac, how many provider calls a request
may make, what a pack download contains and why an edition cannot export. Declining or cancelling sends nothing.
The app never silently falls back to another voice, bank, recording or provider.

**Why this priority**: Audio introduces new downloads, licensed assets and a provider call; trust and rights must
be visible before users rely on the feature.

**Independent Test**: Walk the consent, rights, missing-pack, unqualified-engine, blocked-route, decline, cancel,
timeout and tampered-pack fixtures; verify exact disclosed route/call count/data/size/terms, zero unauthorized
provider calls or reads, distinct EN/VI reasons and recovery actions, and unchanged accepted state.

1. **Given** the creator selects a preset voice pack that is not installed, **when** they open its offer, **then**
   they see the pack source, size and terms before any download and must affirmatively approve it; an unqualified
   build shows a clear reason and never enables generation.
2. **Given** a music score request, **when** the consent sheet is shown, **then** it names the exact route/vendor,
   a cap of one call, the data categories sent, that quota may be used and no paid credits are authorized;
   declining or cancelling makes no call and the accepted music stays unchanged.
3. **Given** recording import, **when** files are chosen, **then** the creator confirms they have rights to use
   the recordings before any file is read; ineligible, unreadable, tampered or missing assets never enter an
   export and never silently fall back to another source.
4. **Given** any audio operation, **when** it fails or is blocked, **then** the UI uses complete EN and VI text
   and accessible controls for the progress, reason and recovery, and the editable states remain keyboard and
   VoiceOver operable in both appearances.

### Edge Cases

- Scripts may contain 1–64 lines, but preset generation accepts only 1–16 non-empty single-line utterances of at
  most 256 UTF-8 bytes each, matching the existing helper. Longer scripts can still use per-line recording import.
- Imported recordings must match the edition's line count and order; each decoded line must be non-empty, finite
  and within the 30-second cut in total. A shorter narration is padded by the existing mix timeline; a longer one
  is refused, never trimmed, stretched or sped up.
- Caption cues must be non-empty, ordered, non-overlapping and inside 30 s, with at least 1 ms per cue so SRT
  millisecond stamps stay strictly increasing; Vietnamese text and diacritics are preserved byte-for-byte from
  the accepted script.
- A score must be valid bounded data: 40–240 BPM, 1–4 melodic GM tracks, 1–255 notes per track, at most 512
  events, at most 16 simultaneous notes, notes within the 30-second timeline, valid pitches/velocities/programs,
  and a canonical MIDI file of at most 8 KiB. No sysex, lyrics, samples, code or external references.
- Missing, corrupt, changed-hash or incomplete voice, music or SFX packs fail closed with a distinct reason; a
  subset music pack that lacks a requested program reports the full-pack requirement instead of substituting.
- System Voices and Personal Voice are never persisted, packaged or exported. An edition with private-only or
  unknown-rights narration cannot be exported, and System Voice preview never makes an exportable edition.
- Provider calls: one live cloud attempt at a time app-wide; an uncertain timeout/lost response is never retried
  automatically; late replies after cancel, route loss, changed qualification or a moved document are dropped.
- Two windows or a competing save may move the accepted head while audio work is running; a stale proposal must
  not publish. An already accepted file is immutable even if undo later revisits an older head.
- Opening an older package without the new audio assembly must keep working and exporting. A package with new
  audio reference data must be protected from a pre-004 reader silently stripping it; the compatibility gate
  decides whether that is refusal by version or an equivalent guard.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: CamStudio MUST provide a per-edition audio completion workflow for each `en` and `vi` edition of an
  accepted cut, showing the narration source, measured captions, music state, sound-effect plan, mix and export
  readiness, with preview and recovery actions, without leaving the document window.
- **FR-002**: CamStudio MUST support rights-cleared narration recording import for an edition: one WAV or AIFF
  file per non-empty script line in script order, an affirmative rights confirmation shown before any file is
  read, admitted and decoded at 48 kHz, measured per line, concatenated in order into one cleared narration asset,
  with exact provenance for source, rights and export clearance. Wrong count, unreadable, unsupported, empty or
  over-length input MUST be refused without changing accepted work; input paths MUST NOT be stored in the package.
- **FR-003**: CamStudio MUST support optional preset narration generation for an edition using the existing
  app-managed VieNeu-TTS v3 Turbo preset engine only when that exact runtime and pack are installed, verified and
  marked qualified for this build. It MUST run locally from a pinned signed helper with bounded input, verify the
  output and recorded line timing, store exact engine/model/preset provenance, and record the language edition
  binding. Unqualified, missing or tampered packs MUST fail closed with a clear recovery; System Voices remain
  private preview only and MUST never become package or export media.
- **FR-004**: CamStudio MUST derive caption cues from measured script-line audio offsets and the accepted script:
  one cue per script line with the line's ID and exact text, ordered, non-overlapping within the 30-second cut,
  preserving EN/VI spelling and diacritics. Caption timing MUST be persisted with the edition and produce the
  existing timed SRT without out-of-range or non-increasing millisecond stamps. Mismatched or over-length timing
  MUST be refused, never silently trimmed or stretched.
- **FR-005**: CamStudio MUST complete an edition into an exportable mix from cleared narration, optional music
  and cleared sound effects using the app's local mix pipeline, lowering music beneath dialogue and verifying the
  delivered audio against the slice's EBU R128 target (about −23 LUFS integrated, ±0.5 LU, and at most −1 dBTP),
  with the matching SRT and offline preview/export. Missing, uncleared or preview-only media MUST block export
  with a recovery action; failed or cancelled preview/export leaves prior outputs intact.
- **FR-006**: CamStudio MUST offer music composition through one explicitly approved text-provider request on an
  already enabled, qualified route, with the existing three-part provider gate: terms notice/route enabled, user
  starts and approves the exact shown request, and runtime qualification passes. Before the request the app MUST
  show the exact route/vendor, a cap of one call, the data categories sent (product name, brief, approved script
  text and shot durations), that no attachments are sent, and that included subscription quota may be used with
  no paid credits or fallback. The request MUST NOT add tools or attachments; declining or cancelling makes no
  call; timeout, lost response, route loss or changed qualification ends the request without automatic retry.
  The creator may explicitly choose to continue with no music; the app MUST NOT silently substitute another
  source or provider.
- **FR-007**: CamStudio MUST validate the provider score as bounded closed data matching the app's score limits
  (tempo 40–240 BPM, 1–4 GM program tracks, 1–255 notes per track, at most 512 events, at most 16 simultaneous
  notes, valid pitches/velocities/programs, all notes within 30 seconds, canonical MIDI at most 8 KiB) before any
  render. It MUST render the accepted score locally with the existing pinned FluidR3 GM pack after exact pack
  verification, and record the score and music provenance, including the exact provider/engine identity and
  music-pack digest. Invalid, truncated or over-bounds replies MUST be refused with no partial render; missing
  or tampered packs and unsupported programs MUST block with a clear recovery, with no bank substitution.
- **FR-008**: CamStudio MUST offer a cleared, vetted sound-effect catalog with per-asset provenance and a closed
  event vocabulary mapping shot boundaries and script-line starts to at most 32 cues with bounded gain and
  start timing. The plan MUST be deterministic from the accepted cut and catalog (same cut gives the same
  cues), MUST make no provider call, MUST reject out-of-range/tampered cues or clips that do not fit the cut, and
  MUST be removable as a whole. Sound effects MUST enter both edition mixes additively without defeating dialogue
  intelligibility or loudness.
- **FR-009**: CamStudio MUST persist accepted narration, captions, score, music, sound-effect plan and mix
  references in the portable `.camstudio` package with all referenced assets and provenance, so moving and
  reopening offline preserves them and readiness, and undo/redo/reopen keep the exact accepted bytes. Legacy
  packages without audio assembly MUST open and export unchanged; packages carrying new audio data MUST be
  protected so a pre-004 reader cannot silently strip accepted stems or effects.
- **FR-010**: CamStudio MUST extend scoped edits to narration completion/replacement, score/music replacement or
  removal, and sound-effect plan changes. It MUST show the proposed scope before applying, regenerate only the
  target and its dependent artifacts, and keep every preserved accepted media file byte-identical. A narrator
  change for one language MUST preserve the other edition, visuals, score, music and effects; a music change MUST
  preserve visuals, narrations, captions and effects; an effect change MUST preserve visuals, narrations,
  captions and score/music. Undo/redo, compare-and-commit against the live head, stale/failed/cancelled
  protection and asset deduplication follow the existing edit rules.
- **FR-011**: CamStudio MUST keep the edition readiness, preview and export flow truthful after audio completion
  and edits: it MUST name missing or ineligible narration, missing captions, missing mix, unqualified voice pack,
  missing/unsupported music pack, unavailable provider route or invalid state distinctly, enable actions only
  when their prerequisites are met, and make local preview/export work without network. A completed audio result
  is not applied until the user accepts; late or stale results never advance the project.
- **FR-012**: CamStudio MUST enforce bounded, fail-closed handling for every audio input and dependency: bounded
  recording files and totals, bounded helper input/output and timing lists, strict score/JSON decode, bounded
  SFX manifest and cue counts, exact pinned pack hashes, verified provenance and no execution of model-authored
  code or paths. A tampered, mismatched, missing or unreadable dependency MUST produce a distinct reason and no
  substitution; raw prompts, replies, credentials and machine paths MUST NOT enter the package.
- **FR-013**: CamStudio MUST use complete English and Vietnamese UI text, errors and accessibility labels for
  the audio completion panel, source choices, rights confirmation, provider consent sheet, pack offers, progress,
  cancellation, failures and recovery. Every primary action MUST be keyboard reachable with logical focus and
  VoiceOver semantics, with Light/Dark, empty/loading/error/disabled states checked.
- **FR-014**: Evidence for this feature MUST separate offline fixture proof (stored score replies, fixture
  recordings/helper timing, fixture catalog and packs), real-Mac measurements, native UI checks and separately
  authorized live/listener qualification. Fixture success MUST NOT claim live provider authorization, voice
  quality, listener results, signed-helper release readiness or licensing approval.

### Key Entities

- **Audio assembly**: optional per-episode record of the shared score, rendered music stem and sound-effect plan,
  plus per-edition narration binding, measured caption cues and mix reference. Older packages may omit it.
- **Narration source and asset**: either a cleared user-imported per-line recording set assembled into one
  narration asset, or a locally generated preset asset with exact engine/model/preset provenance.
- **Measured caption cue and timing range**: one script-line text with its sample-accurate audio range, used to
  build timed captions and SRT; order and diacritics must match the accepted script.
- **Bounded score and music asset**: provider-composed, schema-validated note/track/tempo data and its locally
  rendered music stem from the pinned FluidR3 GM pack, with provenance.
- **Sound-effect catalog and plan**: vetted catalog entries with tags and rights/provenance, and a deterministic
  list of timed cues (asset, event tag, start, gain) for the current cut.
- **Audio edit scope and artifact graph**: the set of target and dependent artifacts for a narrator, music or
  effect change and the preserved-media set that must remain byte-identical.
- **Audio pack offer and consent**: disclosed source, size, revision, terms and exact call cap/quota implication
  for a voice/music/SFX download or a music composition request.
- **Readiness and failure state**: the explicit missing/unqualified/tampered/stale/error condition and its
  recovery action for an edition, preview or export.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Starting from a fixture plan, EN and VI editions completed from cleared fixture recordings (and,
  separately, a stored qualified-helper reply) preview and export offline after save, move and reopen: each MP4
  is 1080×1920 and 30.0 s within one frame, its SRT contains the exact script text including all Vietnamese
  diacritics with ordered in-range cues, and unrelated visuals and the other edition stay byte-identical.
- **SC-002**: A stored valid music reply and fixture cleared sound-effect catalog produce a schema-valid score,
  verified rendered music stem and deterministic effect plan (≤32 cues); both edition mixes and delivered exports
  measure within −23 LUFS ±0.5 LU integrated and at most −1 dBTP, with music lower beneath dialogue. A missing,
  unsupported or tampered pack, invalid score, over-cap effect plan or missing route produces zero rendered
  candidates and zero unapproved calls.
- **SC-003**: Across the reference audio edits (EN narrator replacement, music replacement, music removal, SFX
  toggle), every unaffected accepted media file stays byte-identical; undo/redo after save restores expected
  revisions; cancelled, failed, late and stale proposals never replace the accepted cut; export readiness is
  correct after each accepted edit.
- **SC-004**: In provider fixtures, at most one score call is made per approved request; decline, cancel, timeout,
  lost response, route loss, unqualified route or invalid reply makes no further call, triggers no paid fallback
  and accepts nothing; recording import, preset generation and SFX planning make zero vendor calls; no System
  Voice or private asset enters a package or export.
- **SC-005**: Accepted packages with audio data round-trip after moving and reopen offline with every narration,
  score, music, effect and mix asset and its provenance intact; legacy packages open and export unchanged; the
  compatibility gate demonstrates that a pre-004 reader cannot silently strip or rewrite accepted audio data in a
  new package (or the chosen version guard refuses it unmodified).
- **SC-006**: The native UI supports the complete flow in EN and VI, Light and Dark, keyboard and VoiceOver,
  small/large windows and empty/loading/error/disabled states; consent shows exact source/route/call cap/data and
  pack size/terms before action; every refusal has a distinct reason and recovery; actual checks and any blocked
  or unavailable checks are recorded without claiming unverified ones.
- **SC-007**: Measurement and qualification evidence is recorded separately: fixture import/caption/mix/render
  timings and peak memory on the target Mac; test fixtures use no live provider, download or real user data; any
  VieNeu runtime/listener qualification, music license check or live provider score proof has explicit owner
  approval and is reported only for what actually ran.

## Assumptions and Boundaries

- Extends the existing 001/002 document app, package, provider gate, audio library and scoped-edit rules. No new
  provider vendor or paid API, no native TTS model, no speech-recognition/forced-alignment model, no voice cloning,
  no full AI song generation, no new export dimensions or durations (still 30 s, 1080×1920, MP4 + SRT), no
  burned-in captions and no story/film planning.
- v1 narration timing is measured from per-line recording files or the local preset helper's line timing; a
  single-file recording with automatic transcript alignment is deferred. Recording import does not trim, stretch
  or edit spoken lines.
- v1 music is one shared episode score rendered locally from the pinned FluidR3 GM pack; the existing optional
  app-managed pack download/terms flow is reused, and the creator can explicitly leave music out.
- v1 sound effects come from the small owner-approved cleared catalog with fixed tags and gains; no third-party
  or generated SFX are introduced without a separate owner/licence decision.
- Approved product facts and script remain authored by the existing flow; this feature consumes the accepted
  script/captions rather than adding new claim-entry or story-editing UX.
- Default tests use stored replies, fixture audio, fixture catalog entries and fixture pins only; live provider,
  listener, signed-helper and real-pack checks remain separately approved evidence.
