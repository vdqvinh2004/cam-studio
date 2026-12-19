# Contract: score composition, music rendering, cleared SFX and mix

`StudioProviders` adds one text operation, `scoreCompose`, over the existing isolated stdin/schema runner.
`StudioCore` owns the closed score schema/bounds and cue values; `StudioMedia` validates/renders MIDI, verifies
the music pack, plans cleared SFX deterministically and mixes with `ReviewAudio`. No model-authored code is ever
executed. No audio, images, attachments or project media are sent to the provider.

## 1. `scoreCompose` provider operation

### Request and gate

- Purpose: new `ProviderPurpose.scoreCompose`, capability `text` (existing qualified text routes only). This
  feature does not add a vendor, paid API, model download or Pi text capability. A route is usable only when
  terms notice read, route enabled in Settings > Providers for this user, `ProviderAuthorization` includes
  `paidFallbackDisabled`, and runtime safety qualification for that installed CLI version passes. Otherwise the
  UI shows the existing missing/denied/not-cleared/unsafe state and makes zero calls.
- **Cap**: exactly **1 call** per approved request. No follow-up/repair calls, no automatic retry, no fallback
  vendor/route/API key, no paid usage. Regenerating or retrying after any outcome requires a fresh user action
  and a new approval. One live cloud attempt at a time app-wide. A pre-spawn refusal may keep admission open
  only as the existing 001 rules allow.
- Request payload is built by the app from current accepted local data: product name (≤256 UTF-8 bytes), brief
  text (≤8 KiB), approved script line text for EN/VI (existing script limits), and shot durations (3–5 half-open
  ranges within 900 frames). It contains no images, audio, asset bytes, file paths, canon secrets, credentials,
  provider history or raw prior replies. Total stdin JSON/prompt ≤64 KiB.
- Existing runner rules apply unchanged: absolute executable path, fixed arguments, stdin prompt only, no shell,
  fresh private scratch directory (0700), minimal environment, no model tools/web/shell/extensions/hooks, no
  inherited API-key or paid fallback, stdout ≤2 MiB, retained redacted stderr summary ≤16 KiB, existing text
  compliance deadline 120 s, cancellation with owned-process termination/reaping, and terminal success + schema
  + Core domain validation before accepting output. A process exit 0, progress, prose or partial object is not
  success. Uncertain completion (timeout/lost response) is not retried automatically and ends the request.

### Consent wording (confirmed in [R-04-score-consent](../evidence/R-04-score-consent.md), T003)

**English:**

> Compose music for this cut using **{vendor} — {text route}**? Allow **1 call** for this request. CamStudio
> sends the product name, the product-review brief, the approved English and Vietnamese script text, and shot
> durations. No images, audio or attachments are sent. This call may use your included subscription quota; no
> paid credits or extra usage are authorized. You can cancel at any time. Nothing is applied until you accept a
> valid score.

**Vietnamese:**

> Soạn nhạc cho bản dựng này bằng **{nhà cung cấp} — {tuyến văn bản}**? Cho phép **1 lượt gọi** cho yêu cầu này.
> CamStudio sẽ gửi tên sản phẩm, mô tả đánh giá sản phẩm, lời thoại tiếng Anh và tiếng Việt đã duyệt và thời
> lượng các cảnh quay. Không gửi hình ảnh, âm thanh hay tệp đính kèm. Lượt gọi này có thể dùng hạn mức có sẵn của
> gói đăng ký; không cho phép dùng tín dụng trả phí hoặc phát sinh phụ phí. Bạn có thể hủy bất cứ lúc nào. Bản
> nhạc chỉ được áp dụng khi bạn chấp nhận một bản nhạc hợp lệ.

The sheet shows the route/vendor, cap 1, data categories, no attachments, quota/no-paid statement and a Decline
and Approve action. Declining or cancelling sends nothing; after approval cancel is available at any time;
cancellation stops further calls and ends the request. The wording is confirmed against the 001/002 provider
contracts in [R-04-score-consent](../evidence/R-04-score-consent.md); no 001/002 contract amendment is needed.

### Closed score response schema and bounds (`ScoreV1`)

The provider must return one JSON object; no prose/fence/extra object. Unknown keys, duplicate keys, wrong types,
non-finite/special numbers and missing fields are refused. Optional trailing data is ignored only as the existing
structured-output parser deterministically strips it; a code fence/prose around a non-structured reply is refused.

```json
{"version":1,"tempo":120,"tracks":[{"program":0,"notes":[{"startTick":0,"endTick":1920,"pitch":60,"velocity":96}]}]}
```

| Rule | Bound |
|---|---|
| `version` | Integer `1` only |
| `tempo` | Integer 40–240 BPM; derived max tick covers exactly 30 s |
| `tracks` | 1–4 objects, each only `program` (integer 0–127) and `notes` (1–255 objects) |
| `notes[]` | Only `startTick`, `endTick`, `pitch`, `velocity`, all integers; `startTick >= 0`, `endTick > startTick`, `endTick <= maxTick`; `pitch` 0–127; `velocity` 1–127; no overlapping active note on the same channel/pitch |
| Totals | `sum(tracks.notes.count * 2 + 1) <= 512`; at most 16 simultaneous active notes across tracks; canonical MIDI bytes 14–8,192 |
| Encoding | One canonical MIDI encoding (`ReviewScore.midiBytes`) for a given score; no sysex, lyrics, samples, program changes beyond the first per track or external references |

The adapter validates the decoded object against this closed schema and Core's semantic validator **before**
creating any MIDI or music asset. Out-of-range, invalid, truncated, multi-object or over-limit replies are a
distinct invalid-output/domain failure; no partial MIDI/music/render is returned. Stored replies and fake
children cover every refusal; a real provider call is separate owner-approved evidence only.

### Provenance and asset creation

- Score: `.score` asset, format `.mid`, `exportUse = .cleared`, canonical bytes digest. `Asset.provenance` names
  the exact source: provider vendor + qualified CLI identity/version (and any model identity recorded by the
  existing qualification evidence) for a provider reply, plus non-empty source/rights text and no raw prompt/reply.
- Music: `.music` asset produced by `ReviewScore.render(midiAsset, bank: installedVerifiedMusicPack)`, format
  `.wav`/`.aiff`, decoded 48 kHz stereo 1,440,000 frames, exportable. Provenance names the exact FluidR3 GM 3.1
  pack edition/digest and the score source/original-arrangement statement; includes the pinned MIT notice path.
  The score and music digests are stored in `Episode.audio` (`scoreAssetDigest`, `musicAssetDigest`) on commit.
- Removing music sets both digests nil; there is no score-only accepted state. The creator may explicitly choose
  "No music" when no provider is used/allowed; no local composer, different bank or different route is
  substituted silently.

### Music pack verification

- Only the existing pinned FluidR3 GM full bank or the owner-documented 4-program subset is accepted: exact file
  bytes/SHA-256, manifest, Frank Wen MIT notice and bank structure verified by `MusicPack`; installation requires
  affirmative consent after showing source, bytes and terms links, uses atomic activation and a fixed app-owned
  location. No app runtime downloads scripts or executes pack content.
- Full bank supports programs 0–127; subset supports only 0 (piano), 32 (bass), 48 (strings), 73 (flute). A score
  using an unsupported program in the installed pack blocks with a distinct full-pack-required action and renders
  nothing; no automatic downgrade/substitution. Missing/tampered/changed-hash pack blocks before rendering.

## 2. Cleared SFX catalog and deterministic plan

### Catalog manifest (owner-approved source, OD-3)

- v1 ships a small owner-approved cleared catalog as pinned app resources manifest, e.g.
  `Sources/CamStudio/Resources/SoundEffects/manifest.json` with files beside it. No network at runtime, no
  third-party/generated packs unless the owner amends OD-3. At release/load, verify exact file bytes/SHA-256,
  the manifest itself and all files; unknown/extra/missing/tampered entries fail closed. Each entry includes:
  `{id, tag, file, bytes, sha256, licence, source, provenance}`; `file` is a plain relative name with no path
  separators/traversal; `id`/`tag` unique/closed; `licence`/`source`/`provenance` non-empty; owner source
  statement recorded in `specs/004-audio-production/evidence/` and release checks.
- Each catalog file is decoded finite 48 kHz stereo PCM, non-empty, at most 3 s (144,000 frames), and must fit
  before the 30 s cut end for its cue. An entry/tag has exactly one asset digest for v1; extra entries not mapped
  to a closed tag are refused. Catalog tags are closed: `transition`, `productIntro`, `claim`, `closing`.

### Planner and cue rules

`SoundEffectPlan` derives cues deterministically from the accepted cut and catalog; no model/provider/tool call,
no random/time/seed dependence. Candidate events are collected in canonical event order:

| Tag | Anchor | Gain (fixed v1) |
|---|---|---|
| `transition` | Each internal shot boundary: `startSample = shot.range.start * 1600` (30 fps → 48 kHz) for every shot after the first | 0.25 |
| `productIntro` | Start sample of the first caption cue (first script line) | 0.20 |
| `claim` | Start sample of each caption cue whose script line has a `factID`, in line order | 0.15 |
| `closing` | `endSample` of the last caption cue | 0.20 |

- Each tag maps to its cleared catalog asset; a cue is `{tag, assetDigest, startSample, gain}` (array order is
  canonical; equality compares those fields). Emit events sorted by `(startSample, canonical event order)` and
  stop at **32 cues**. Skip any candidate whose decoded clip length (`clipFrames`) does not satisfy
  `startSample + clipFrames <= 1,440,000` (for example a closing cue near 30 s); do not shift or trim it.
- Validation at candidate acceptance and mix/export checks: 0–32 cues; unique/closed tag; asset present,
  `.effect`, `.cleared`, from the verified catalog matching `assetDigest`; `0 <= startSample < 1,440,000`;
  `gain` finite in 0...1 and equal to the fixed mapping; clip decoded frames finite/positive and fits the
  remaining cut. When `soundEffectsEnabled == false`, `effectCues` is empty; when true, the list equals the
  deterministic planner output for the current accepted shots/captions/catalog. Any mismatch/tamper/over-cap is
  refused before commit; no partial plan or asset is accepted.
- UI exposes enabling/disabling the plan (no arbitrary timing/gain editor in v1); `setSoundEffects(enabled)`
  creates the canonical plan or clears it and rebuilds both mixes on commit.

## 3. Mix, ducking and delivered loudness

- `ReviewAudio.mix(edition:narration:music:effects:)` is the single mix path: validates voice/captions; decodes
  narration/music/effects; adds narration plus music bed lowered beneath that edition's dialogue activity using
  the existing smoothed attack/release; adds each effect cue additively at `startSample * gain`; applies the
  existing two-pass gain/limiter; verifies final −23 LUFS integrated ±0.5 LU and ≤−1 dBTP. Effects must not
  push the mix outside the target; if the result cannot meet it, refuse with `loudnessOutOfRange` and keep the
  previous accepted edition, with no silent fallback to another gain/track/pack.
- Both language editions share the episode score/music/effect plan and are mixed independently against their own
  narration/caption timing. Mix assets are `.mix`, 48 kHz stereo 1,440,000 frames, `exportUse = .cleared`, with
  provenance for cleared stems; score, music, every effect asset and mix digests are all recorded in the accepted
  episode snapshot.
- `ReviewExport.export` keeps publishing MP4 (1080×1920, 30.0 s within one frame, H.264 SDR Rec.709, AAC 48 kHz
  stereo) plus matching UTF-8 SRT; after encoding it independently decodes the delivered AAC, requires the
  existing sample-count/timing bounds, measures loudness/peak within target and verifies captions bytes before
  atomic no-replace publication. Preview/export make no network/provider call once assets are accepted. Failed,
  cancelled or stale preview/export leaves prior outputs and the accepted package intact.
- Evidence must include fixture mixes with (a) narration+recording only, (b) +music, (c) +effects, (d) +music and
  effects; inspect ducking/loudness and a real-pack opt-in render; do not claim listener quality from fixtures.
