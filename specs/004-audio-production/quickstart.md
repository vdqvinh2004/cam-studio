# Quickstart: validate bilingual narration, captions, music and SFX production

Run order: offline fixture proof, real-Mac measurements, native UI checks, then owner-gated qualification/live
evidence. Run commands from the repository root with live opt-ins unset. Default tests use stored score replies,
fixture recordings, fixture helper timing, fixture cleared catalog entries and fixture pins: no provider call,
download, network, helper execution or real user media. Contracts: [narration and captions](contracts/narration-and-captions.md),
[score and SFX](contracts/score-and-sfx.md), [package and edits](contracts/package-and-edits.md).

## Artifact check (works now)

```sh
SPECIFY_FEATURE_DIRECTORY=specs/004-audio-production \
  .specify/scripts/bash/check-prerequisites.sh --json --require-spec --require-tasks --include-tasks
```

Expect this directory plus `spec.md`, `plan.md`, `research.md`, `data-model.md`, `contracts/`, `quickstart.md`
and `tasks.md` in `AVAILABLE_DOCS`. `setup-plan.sh --json` and `setup-tasks.sh --json` should resolve the same
feature directory without errors. See [plan.md](plan.md#owner-decisions) for the owner decisions that gate
dependent tasks.

## 1. Offline proof (stored replies and fixtures)

```sh
unset CAMSTUDIO_LIVE CAMSTUDIO_LIVE_PROVIDER CAMSTUDIO_LIVE_EVIDENCE CAMSTUDIO_LIVE_CODEX_STILL_EVIDENCE
unset CAMSTUDIO_RAW_RUN CAMSTUDIO_DUMP_LAUNCH CAMSTUDIO_SCENE_TRIAL_HARNESS
swift build
```

Fixture inputs live under `Tests/StudioCoreTests/Fixtures/Audio/` (score replies/schema cases) and
`Tests/StudioMediaTests/Fixtures/Audio/` (short synthetic WAV/AIFF line recordings, stored qualified-helper
`narration.wav`/`timing.json`, fixture cleared SFX catalog/clips, fixture score/expectation data). No live
provider or pack download is triggered by these suites. A filter that selects zero tests is not a pass.

| Check | Command | Expected |
|---|---|---|
| Score schema and bounds | `swift test --filter 'ScoreSchemaTests'` | Valid fixture scores decode/canonicalize; every bad score (version/tempo/track/note/program/pitch/velocity/count/polyphony/over-30 s/unknown key/truncated/oversize) is refused with its listed reason |
| Core package/audio values | `swift test --filter 'AudioAssemblyTests'` | `EpisodeAudio`/cue/plan invariants validate; `record` lists every stem/effect/mix digest; legacy packages decode with `audio == nil` and open/export; invalid/mismatched/tampered references refuse |
| Core audio scope graph | `swift test --filter 'AudioScopedEditTests'` | Narrator EN, set/remove music and SFX operations target only declared artifacts; preserved IDs include other edition/visuals/stems; stale/no-change/invalid cases refuse |
| Recording import and captions | `swift test --filter 'NarrationAssemblyTests'` | Per-line WAV/AIFF import measures ranges, concatenates in order, creates cleared `.userImport` narration, exact cues/SRT incl. Vietnamese; wrong count/empty/over-30 s/unreadable/unsupported/rights-declined refuse; no partial assets |
| Qualified helper fixture | `swift test --filter 'NarrationAssemblyTests|ReviewExportTests'` | Stored helper narration+timing derive cues and `.preset` provenance; wrong count/range/bytes/exit/timeout/cancel refuse; unqualified pack remains disabled and no System Voice enters assets/exports |
| Music render and pack | `swift test --filter 'MusicRenderTests'` | Score renders to `.music` only with a verified pinned pack; missing/tampered/unsupported-program blocks with distinct reason; provenance names pack digest; no partial render |
| SFX catalog/plan and mix | `swift test --filter 'SoundEffectPlanTests'` | Catalog manifest/bytes/hashes verify; planner deterministic ≤32 cues, fixed tags/gains/anchors, skips over-cut clips; disabled clears; invalid/tampered/over-cap refuse; mixes meet −23 LUFS ±0.5 and ≤−1 dBTP with ducking |
| Provider score fake | `swift test --filter 'ScoreCompositionTests'` | Stored reply schema/domain validation; cap 1; one explicit consent; decline/cancel/route loss/qualification loss/timeout/unknown/invalid makes no further call and accepts nothing; no attachments/tools; no fallback |
| App completion flow | `swift test --filter 'AudioCompletionFlowTests'` | Fixture EN/VI completion from recordings (and stored helper separately) reaches ready, previews/exports offline after save/move/reopen; SRT exact; other edition/visuals byte-identical; stale/cancel/fail changes nothing |
| App music/SFX flow | `swift test --filter 'MusicSfxFlowTests'` | Stored score consent/apply and SFX toggle update both mixes/readiness; explicit no-music path works; missing pack/unsupported program/unavailable route/declined/uncertain accept nothing and show recovery |
| App audio edits | `swift test --filter 'AudioEditFlowTests|AudioSelectiveRenderTests'` | Scope preview, narrator replacement, music replace/remove, SFX toggle, preserved-media byte identity, undo/redo after save, reopen offline and export readiness all pass |
| Consent/failure states | `swift test --filter 'AudioConsentTests|AudioPackNegativeTests'` | Rights affirmation before read, pack terms/size before download, unqualified voice, System Voice block, tampered helper/pack/effect, distinct EN/VI reasons and recovery; no silent substitution |
| Existing regression | `swift test --filter 'ReviewFixtureTests|ReviewExportTests|ReviewEditTests|PromptEditTests|SceneShotFlowTests|SeriesWorkflowTests'` | Existing photo/native/scene planning, export, edits, series and 002 provider gates stay green |

## 2. Measurements on the target Mac

Run the shipping audio paths through the fixture drivers (recording import + caption derivation + mix, score
MIDI validation + render with the opt-in real music pack, preview/export) and record median/worst wall times,
peak RSS and disk use for the fixture in `specs/004-audio-production/evidence/measurements.md`. The opt-in real
pack check is:

```sh
CAMSTUDIO_MUSIC_PACK=/path/to/verified/FluidR3_GM.sf2 swift test --filter RealMusicPackTests
```

Do not put the 148 MB bank in Git or default tests. Mark any unmeasured item unverified; do not treat a target
number as a cap or claim listener quality from fixture tones.

## 3. Native UI checks

Use a disposable synthetic package, never personal media. On a clean dedicated profile launch a staged app
with a synthetic project and walk: complete EN/VI editions from recordings (fixture provider only in tests);
choose preset generation in an unqualified build and see disabled reason + recording path; compose music with a
stored/fake reply, decline and cancel consent; move through missing pack, unsupported program, invalid score,
service route missing; toggle SFX; change narrator/music/SFX and inspect scope preview; undo/redo; save, move and
reopen; preview/export both editions offline; force failures/cancellations. Check EN/VI × Light/Dark, keyboard
focus order, VoiceOver labels, small/large windows, empty/loading/error/disabled states and focus restoration.
Record actual and blocked checks in `specs/004-audio-production/evidence/native-qa.md`.

## 4. Owner-gated qualification and release join

- **Owner decisions**: confirm OD-1–OD-6 in `evidence/owner-decisions.md` before dependent tasks; any change
  updates spec/contracts rather than silently differing.
- **VieNeu qualification**: only with separate owner approval, stage/verify the exact signed helper archive and
  presets, run offline arm64 EN/VI generation, collect native listener/intelligibility results and exact
  rights/licence records; update `runtimeQualified` only when all pass (`evidence/vieneu-qualification.md`). If
  not run, keep generation disabled and state recording import as the shipping path.
- **Live score/provider proof**: if separately authorized, record route, exact CLI identity, consent/call count,
  stored/redacted structural outcome and invalid/uncertain handling in `evidence/score-live.md`; fixtures never
  authorize live calls or claim vendor entitlement.
- **Final join**: after implementation run foreground `swift build`, full `swift test`, the artifact check and
  every section above; confirm all contracts/owner gates and existing 001–003 flows remain green; record
  shipped/held-back/unverified items in `specs/004-audio-production/evidence/final.md`. Do not claim a source,
  pack, qualification or feature complete without its recorded evidence.

## Done when

All offline checks pass, compatibility and scoped-edit evidence are recorded, owner decisions are confirmed,
measurements and native UI results are recorded, and any voice/provider claim has its separate qualification
evidence. Anything skipped or blocked is listed as unverified and the affected path stays disabled.
