# Implementation Plan: Bilingual narration, captions, music and SFX production

**Target**: `main` (Spec Kit feature `004-audio-production`) | **Date**: 2026-12-19 | **Spec**: [spec.md](spec.md)

**Input**: [Feature specification](spec.md), [gap audit](../../docs/research/gap-audit-2026-12-19.md),
[R2 audio research](../../docs/research/R2-audio-assembly.md), [owner decisions 1–13](../../docs/research/DECISIONS.md)
and [Constitution 2.2.0](../../.specify/memory/constitution.md).

## Owner decisions

These product, licensing, source and consent choices need owner confirmation before dependent tasks. Each row
recommends one option; a different choice updates the affected requirements and contracts.

| ID | Choice | Recommended option | Alternative |
|---|---|---|---|
| **OD-1** | Narration sources and recording timing | Per-line rights-cleared WAV/AIFF recording import concatenated in script order; line offsets are caption timing. No ASR/forced alignment, cloning, other TTS or trimming in v1. | WhisperKit alignment of one full recording (new dependency). |
| **OD-2** | VieNeu qualification and enablement | Keep VieNeu v3 Turbo optional and disabled until the owner records the exact signed helper archive, offline arm64 run, preset/output rights and native EN/VI listener/intelligibility checks; enable only via that evidence, never a toggle, download or fixture. Recording import remains the fallback path. | Enable without listener evidence (fails Principle III/V) or replace VieNeu (new licensing). |
| **OD-3** | Where cleared SFX come from | Small CamStudio-owned original one-shot/ambience set created for this feature, pinned as app resources with a per-file provenance/licence manifest and fixed closed tags; no third-party/generated/network SFX in v1. | Owner-approved CC0 pack with per-file manifest; reject CC-BY/NC/ambiguous samples. |
| **OD-4** | Music source and provider score output | Existing LLM-composed bounded score: one shared episode score from a qualified text provider, rendered locally with pinned FluidR3 GM 3.1 (MIT, optional download). No music model, AI song or new bank; explicit no-music allowed. | Local deterministic template composer or imported user MIDI. |
| **OD-5** | Score request consent and call cap | One consent for exactly 1 `scoreCompose` call on an enabled/qualified text route, showing vendor/route, cap 1, data sent (product name, brief, approved script, shot durations), no attachments, and included quota with no paid credits/fallback. Regeneration needs fresh action/consent; no follow-up, retry or route fallback. | Capped 2-call batch (draft plus repair). |
| **OD-6** | Recording, pack and SFX consent/rights | Affirmative recording-rights confirmation before any file read; pack consent showing source/bytes/revision/terms with pinned atomic install; local SFX with no vendor call; System Voice private preview only; no silent fallback. | Warning-only rights for unknown recordings or bulk pack download (both fail Principle III). |

**Owner confirmation (2026-12-20):** The owner confirmed OD-1 through OD-6 exactly as recommended in Decision 13 of [DECISIONS.md](../../docs/research/DECISIONS.md). The chosen options and date are recorded in [evidence/owner-decisions.md](evidence/owner-decisions.md); no choice-driven requirements or contracts changed.

## Summary

Complete the gap between an accepted bilingual plan and a finished video inside the app. Add per-edition
narration completion from cleared per-line recordings or the existing qualified preset helper, measured caption
cues and SRT timing, one-call provider-composed bounded MIDI scores rendered with the pinned FluidR3 GM pack,
a deterministic cleared SFX plan, and a persisted episode audio assembly that keeps every stem/provenance in the
portable `.camstudio` package. Reuse the existing `ReviewAudio` mix/ducking/R128 path, `ReviewScore`/`MusicPack`
renderer, `VoicePack` helper gate, scoped-edit artifact graph and export readiness; add only the missing models,
adapters, views and checks. No new target, third-party dependency, model runtime or export format.

## Technical Context

- **Language/Version**: Swift 6 language mode in the existing SwiftPM package; Apple Silicon macOS 27.0+; no
  new target or dependency. Existing pinned voice helper stays optional and unqualified until OD-2 evidence.
- **Primary dependencies**: Apple AVFoundation/AVFAudio/AudioToolbox for PCM import/mix/moving-picture audio;
  existing `StudioLoudness` EBU R128 meter; existing pinned FluidR3 GM SFX/SF2 music pack and CAMSTUDIO
  audio libraries. `StudioCore` owns new typed values/validation; `StudioProviders` adds one text operation over
  the existing isolated stdin/schema runner; `StudioMedia` owns recording assembly, captions, effect planning,
  score rendering provenance, mix and selective rendering; App owns UI/consent/readiness/package commit. No
  Media→Providers or Providers→Media import.
- **Storage**: `.camstudio` packages keep existing asset kinds (`narration`, `score`, `music`, `effect`, `mix`)
  and add an optional `Episode.audio` assembly (score/music digests, SFX enabled flag and cues) referenced from
  the accepted snapshot; `CutEdition.voice`, captions and mix stay the edition's export truth. All assets are
  copied, hashed and validated; no source paths, raw provider output or credentials in the package. Legacy
  packages without the field open/export unchanged; new audio packages obey the compatibility gate below.
- **Testing**: Swift Testing per lane with stored score replies and fake child for the provider, fixture line
  recordings WAV/AIFF, stored qualified-helper `narration.wav`/`timing.json`, fixture cleared SFX catalog and
  fixture pins. Default tests make no live provider call, network request, pack download or helper execution.
  Existing opt-in real music pack test remains separate. Native UI and qualification evidence are separate
  sections of the quickstart.
- **Performance goals**: Recording import/caption/mix completion target under 10 s for a fixture edition on the
  target Mac (record measured median/worst, not an SLA or cap); existing export ~5.5 s stays a separate measured
  baseline. Score compose uses the existing text deadline (120 s); the preset helper keeps its existing 90 s
  watchdog. No new frame/render budget.
- **Constraints**: 30 s / 900 frames / 1080×1920 unchanged; PCM 48 kHz stereo; captions one per script line,
  non-overlapping, within 1,440,000 frames; preset scripts 1–16 lines × 256 UTF-8 bytes; recordings match the
  accepted script line count (1–64 lines overall) and decoded total ≤ 1,440,000 frames; ≤32 effect cues; score
  limits as listed in [contracts/score-and-sfx.md](contracts/score-and-sfx.md); one live cloud attempt app-wide;
  score cap 1; EBU R128 −23 LUFS ±0.5 LU and ≤ −1 dBTP on the delivered mix; offline preview/export after assets
  exist.
- **Scale/Scope**: One shared episode score/music, two language editions (each one narration/captions/mix),
  one deterministic SFX plan, up to two episodes as in 001. No new aspect ratios, durations, captions formats,
  story planning, voice cloning, music models, SFX generation or CLI surface.

**Compatibility gate (must decide before Core/App implementation):** Because a pre-004 package reader would
ignore optional unknown fields and could save away accepted audio references, the implementation must either
(a) make a pre-004 reader refuse audio-bearing packages unmodified through a version/format guard, or (b) prove
with an archived pre-004 decoder fixture that it refuses or preserves the data without rewriting. T002 records the
chosen mechanism and test; legacy packages must keep opening/exporting. If no safe mechanism fits, stop and ask
the owner before changing `Project.formatVersion` or package rules.

## Constitution Check

*Gates checked against Constitution 2.2.0 before research and rechecked after design.*

| Gate | Before research | After design |
|---|---|---|
| I. Native macOS/CamKit/EN+VI | Pass: completion lives in the document window, controls localized | Pass: narration/music/SFX panels, scope preview, consent/pack/error states use native controls, complete EN/VI text, keyboard/VoiceOver and Light/Dark checks |
| II. User-owned providers and bounded effects | Pass: mid-plan note chooses existing text route, cap 1, explicit consent | Pass: one `scoreCompose` text operation reuses stdin/no-tools/schema runner and three-part gate; no token/paid fallback; no provider calls for narration or SFX; decline/cancel/uncertain stop with no retry |
| III. Rights-clean media and honest exports | Pass: recording rights, pinned packs, System Voice excluded | Pass: per-line rights confirmation; only verified preset/music packs and owner-cleared SFX catalog; exact provenance; no silent substitution; missing/private/tampered assets block export |
| IV. Portable projects, approved canon, scoped regeneration | Pass: new stems travel in package; scoped edits preserve unaffected artifacts | Pass: `Episode.audio` is accepted revision data with content-addressed stems; narrator/music/SFX edits declare targets/preserved sets; stale/cancelled/failed work never commits; legacy compatibility gate protects existing packages |
| V. Testable claims and evidence | Pass: offline fixture tests before live/listener checks | Pass: stored replies, fixture recordings/catalog/pins; separate native UI, real-Mac measurement and owner-gated qualification; no fixture claim of live authorization or listener quality |
| Release gates | Pass: existing provider/style gates unchanged | Pass: exact pinned pack/helper provenance and release checks; OD-2/Owner decisions record gates; unverified items stay disabled |

No violations; Complexity Tracking is empty. Two checks need recorded evidence during implementation rather than
waivers: the pre-004 compatibility gate above and the owner's confirmation of the Owner decisions before dependent
tasks. Exact consent wording is confirmed against the 001/provider contract in T003 and recorded under evidence.

## Project Structure

### Documentation (this feature)

```text
specs/004-audio-production/
├── spec.md
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── checklists/requirements.md
├── contracts/
│   ├── narration-and-captions.md
│   ├── score-and-sfx.md
│   └── package-and-edits.md
└── tasks.md            # later, /speckit.tasks
```

### Source Code (extends the 001/002 layout; lanes unchanged)

```text
Sources/StudioCore/
├── AudioScore.swift          # ScoreV1 closed values, bounds, canonical schema
├── AudioAssembly.swift       # EpisodeAudio, SoundEffectCue/Plan, validation/record helpers
├── CutPlan.swift             # optional Episode.audio + captions/asset checks
├── ScopedEdit.swift          # new narration/music/SFX edit targets and artifact graph
└── AudioSchema.swift         # closed score JSON schema/spec for provider input
Sources/StudioProviders/
├── ScoreComposition.swift    # one-call scoreCompose over existing text runner/schema
└── ProviderRoute.swift       # ProviderPurpose.scoreCompose (text capability, cap 1)
Sources/StudioMedia/
├── NarrationAssembly.swift   # per-line recording decode/concatenate/measure/provenance
├── VoicePack.swift           # existing helper gate; wire stored helper output in US1
├── SoundEffectPlan.swift     # cleared catalog, deterministic planner, cue adapter
├── ReviewAudio.swift         # edits: provenance/effect hooks; reuse mix/loudness
├── ReviewScore.swift         # score provenance and pinned pack render
├── MusicPack.swift           # existing pack verify; no substitution
├── SelectiveRender.swift     # setMusic/SFX and narration completion candidate paths
└── ReviewExport.swift        # unchanged export; uses accepted edition truth
Sources/CamStudio/
├── AudioAssemblyView.swift   # edition completion panel, narration/SFX/music status
├── NarrationSourceView.swift # per-line import, rights confirm, preset pack offer
├── ScoreComposeSheet.swift   # one-call consent/data/source display
├── ReviewSession.swift       # prepare/commit audio operations and staleness
├── ReviewWorkspace.swift     # source/readiness state, no photo-only limitation
├── ReviewExportCommands.swift# extended blockers/readiness and preview/export wiring
├── PromptEditView.swift      # audio edit scope preview for narrator/music/SFX
├── Resources/SoundEffects/   # owner-approved cleared catalog + manifest/provenance
└── Resources/Localizable.xcstrings
scripts/
├── release.sh                # check SFX manifest/provenance and audio pack pins
└── measurements/audio-*.sh   # optional reproduction commands for evidence
Tests/{StudioCoreTests,StudioProvidersTests,StudioMediaTests,CamStudioTests}/
├── Fixtures/Audio/           # fixture recordings, stored helper timing, score replies, catalog
└── Evidence/                 # media/native QA references
specs/004-audio-production/evidence/  # spikes, joins, measurements, qualification
```

**Structure Decision**: Keep the same lane ownership as 001/002: Core owns values, score schema/validation and
artifact graph; Providers owns the single score operation; Media owns recording/timing/captions/score render/SFX
planning/mix/selective render; App + scripts owns UI/consent/resources/readiness/package commits/checks. Core
never imports Media/Providers; Media consumes Core values; Providers returns untrusted data validated by Core.
Any new files in `Package.swift` resources are owned by the App/scripts lane; one writer per lane/file.

**Dependency order**: Owner decisions and compatibility/consent/timing spikes first → Core values/schema/graph →
US1 narration/captions/mix → US2 score/SFX/music → US3 scoped audio edits → US4 consent/failure polish → measurements,
native QA and final join. App joins are single-writer tasks; other lanes report defects to the owner.

## Delivery and verification

1. **Owner gates and spikes (Phase 1)**: owner confirms OD-1–OD-6 and exact score consent; pre-004 package
   compatibility gate; text score schema/consent check (no live call); recording/caption timing fixture. Fail
   closed if the compatibility or timing gate has no safe design.
2. **Foundational models (Phase 2)**: Core `ScoreV1` schema/validation, `EpisodeAudio`/`SoundEffectCue` values and
   validation, legacy-default decoding, new scoped edit targets/artifact graph; first tests fail for the intended
   reason and the same fixtures turn green.
3. **US1**: recording import→measured captions→mix and the qualified-helper path (stored reply first) plus native
   completion UI; fixture EN/VI export offline and other-edition byte identity.
4. **US2**: provider `scoreCompose` with fake child/cap 1/consent, SFX catalog/planner, score render with real pack
   opt-in, Apply music/effects UI and readiness; invalid/missing/declined cases publish nothing.
5. **US3**: scoped narrator/music/SFX edits on completed fixture with byte-identity, undo/redo, stale/cancel/fail
   and reopen; joins with existing `ArtifactGraph`/`SelectiveRender`.
6. **US4 and release (Polish)**: consent/rights/fail-closed states in EN/VI, negative pack/helper tests, release
   checks, real-Mac measurements, native UI matrix, owner-gated qualification evidence and final join. Do not
   enable a source, pack, provider call or style that lacks its recorded gate.

## Complexity Tracking

None. The feature extends existing audio libraries and one artifact graph rather than adding a second editor,
provider stack, package format family or audio runtime.
