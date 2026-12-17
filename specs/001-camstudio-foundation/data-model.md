# Data Model: CamStudio Foundation

`Entity.field` rows are the canonical field constraints for implementation tasks. JSON is UTF-8.
Package data is not a trusted source; publication and read admission use the same structural checks.
Transport and file layouts belong to the [contracts](contracts/document-and-ui.md).

## Project and Revision

| Field | Constraint |
|---|---|
| `Project.formatVersion` | Required integer `1`; reject other values without writing. |
| `Project.id` | Stable UUID for this series across moves. |
| `Project.headRevisionID` | Exactly one reference to an accepted `Revision`; its episode graph must resolve. |
| `Project.saveToken` | Required UUID unique to each published package snapshot, even when undo revisits an old head. Compare the last observed token under write coordination before replacement. |
| `Project.episodeIDs` | Unique ordered UUIDs, at most two in feature 001; edits do not change order. |
| `Revision.id` | Unique immutable UUID; same ID cannot name different accepted contents. |
| `Revision.parentID` | Null at root, otherwise one existing prior revision in the series; no cycles. |
| `Revision.snapshot` | Immutable accepted episode, asset and canon references; all refs resolve within the package. Undo/redo changes the active presentation head, not stored history. |

## Episode, Shot and CaptionCue

| Field | Constraint |
|---|---|
| `Episode.id` | Unique stable UUID within the project. |
| `Episode.brief` | Nonempty, trimmed, at most 8 KiB UTF-8; claims for export must map to user-supplied or approved facts. |
| `Episode.canonRevisionID` | Reference to a prior or current accepted canon snapshot. A new series starts with an accepted empty canon snapshot; an unapproved proposal never becomes the source for a later episode. |
| `Episode.shots` | Completed cut has 3–5 ordered shots, nonoverlapping and with no gaps; draft may be empty. |
| `Episode.editions` | At most one each of `en` and `vi` on the same shots; each edition contains its script, approved voice binding or recording, timed cues and mix asset. A completed bilingual review has both. |
| `Shot.id` | Stable per planned shot across edits; no duplicates within the episode. |
| `Shot.range` | Nonempty half-open 30 fps frame range, within frames `[0,900)` for this slice; together the shots cover all 900 frames. |
| `Shot.visual` | Closed data: allowed product template/layers, typed palette and finite crop/scale/translation keyframes; only validated asset IDs, no expressions, executable text, URLs or paths. |
| `CaptionCue.text` | Nonempty UTF-8 from approved script, preserving spelling, graphemes and Vietnamese accents. |
| `CaptionCue.range` | Nonempty half-open time range based on measured script-line audio offsets, ordered and nonoverlapping per edition, within 30 s; derive SRT millisecond times without going out of range. |

## Asset and CanonFact

| Field | Constraint |
|---|---|
| `Asset.digest` | Lowercase SHA-256 of actual copied bytes; derives relative locator with a decoder-approved extension, never from submitted paths. |
| `Asset.kind` | `photo`, `shotRender`, `narration`, `score`, `music`, `effect`, or `mix`; only decoded and bounded assets can be accepted. |
| `Asset.provenance` | Required source, rights/consent and attribution record; include exact provider, engine/model/preset or asset-pack revision when applicable. No auth material. |
| `Asset.exportUse` | `cleared`, `privatePreview`, or `unknown`; only `cleared` can be exported. System Voices are always `privatePreview` and never persisted in the package. |
| `CanonFact.id` | Stable UUID; keep source and version through approved updates. |
| `CanonFact.status` | `draft`, `approved`, or `retired`; explicit user approval is required to enter or change the approved set. |
| `CanonFact.value` | Typed approved product identity/claim, visual reference, palette or narrator binding; voice binds exact rights-cleared preset/recording per locale. A missing reference or conflicting value blocks continuity until reviewed. |

## EditIntent, Artifact and Attempt

| Field | Constraint |
|---|---|
| `EditIntent.baseRevisionID` | Must equal expected accepted head when committing; app also checks attempt epoch and current disk save base. |
| `EditIntent.scope` | Resolved existing target IDs, one allowed operation (`gradeScene` or `changeNarrator`), preserved IDs, and the transitive dependent set; no preserved ID can be rewritten. |
| `Artifact.fingerprint` | Content identity from canonical relevant inputs, dependency asset digests, locale/settings and schema/tool/provider revisions; accepted cache hit requires the actual output digest too. |
| `Artifact.dependencies` | Stable references in an acyclic graph; only downstream work invalidates, not unrelated nodes or old revisions. |
| `Attempt.id` | Unique job ID and epoch tied to a base revision. Close, cancel or replacement revokes commit rights, even after a late success. |
| `Attempt.status` | `queued` → `running` → `succeeded`, `failed`, `cancelled` or `unknown`; uncertain completion never retries automatically or publishes a candidate. |
| `Attempt.consent` | App-local, single-operation provider/route, disclosed prompt scope, attachments, quota/no-charge policy, and deadline; not persisted with a project and not reusable. |

## ProviderRoute and AppPreferences

| Field | Constraint |
|---|---|
| `ProviderRoute.identity` | Claude, Codex or OpenCode, plus `text` or `still` capability; `still` allowed only for Codex. Evidence binds installed binary identity and qualified version/capability. |
| `ProviderRoute.availability` | Distinguish `missing`, `detected`, `unsupported`, `notCleared`, `signInNeeded`, `ready`, `quotaBlocked`; detected alone cannot become ready. Call failures have separate terminal reasons. |
| `AppPreferences.language` | UI English or Vietnamese, independent of cut edition. |
| `AppPreferences.autoCheckUpdates` | Defaults to `true`; only explicit user opt-out changes it, persisted per local profile. |
| `AppPreferences.lastAutomaticCheck` | Local time of the last automatic check attempt; automatic requests cannot occur less than 24 hours apart across relaunch. Fail closed on clock reversal. |

## Relationships and publication

The project owns its accepted revision tree and two episodes; each episode pins approved canon and
points to the exact media it uses. Accepted bytes are immutable even if an edit is undone. New canon
approval creates a new snapshot for later episodes; it does not retarget the canon pointer on an
existing published episode. Preview-only material stays outside the accepted graph. A candidate
has no publication authority until checks pass and app coordination compares the attempt to both
its active revision and the last package state observed on disk. Documents carry only accepted
artifacts and typed history, not login data, unparsed provider output, live job state or caches.
