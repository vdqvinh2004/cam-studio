# Data model: SceneV1 agent CLI and skill

Public JSON uses the field names below. Required unless marked nullable or optional. UUIDs are plain UUID strings; `Digest` is a lower-case, 64-hex-character SHA-256 digest; `Language` is `en` or `vi`; `Localized` is `{en: string, vi: string}`. Existing Core/package limits and types are inherited, not a second scene schema. `saveToken` is a public concurrency witness, not approval.

## CLI results

| Field | Type and constraint |
|---|---|
| `Envelope.schema` | Literal `camstudio.v1`. |
| `Envelope.ok` | Boolean; true iff `result` is present and `error` is absent. |
| `Envelope.result` | Optional object of the command-specific shape; present only on success. |
| `Envelope.error` | Optional `CommandError`; present only on failure. |
| `CommandError.code` | Closed key set in the [exit table](contracts/cli.md#invocation-and-output). |
| `CommandError.exit` | Matching nonzero process exit in `1...6`. |
| `CommandError.issues` | First 0–64 sanitized `Issue` entries, ordered by validation; `[]` when there are none. |
| `CommandError.issuesTruncated` | Boolean, true only when more issues exist. |
| `Issue.path` | Schema-owned JSON path including array indices, never a verbatim unknown key or user value. |
| `Issue.rule` | Closed SceneV1 reason code, not localized or user content. |
| `Issue.limit` | Nullable integer from the validator; `null` if not applicable. |

## Scene context and target

| Field | Type and constraint |
|---|---|
| `SceneContext.target` | `Target` (no shot selected for `context`); resolved from one saved head. |
| `SceneContext.productName` | Exact saved name used in scene slot resolution; not the free-form brief. |
| `SceneContext.languages` | Unique available `Language` values, `en` before `vi` when both exist. |
| `SceneContext.lines` / `SceneContext.facts` | Maps from usable slot ID to `Localized` text; use Core's paired-line and merged-fact resolution for this episode only. |
| `SceneContext.characters` | Map keyed by pinned approved character name; each value contains only `poses` and `expressions` arrays of approved choice IDs. |
| `SceneContext.photos` | Array of `{digest: Digest, kind: "photo", exportUse: "cleared" or "pending"}`: admitted eligible photo inputs only; no paths or bytes. |
| `SceneContext.shots` | Eligible saved shots in cut order; each has `shotID` (UUID), `startFrame` and `endFrame` (integer, a nonempty half-open interval), `template` (`photoMotion`, `productCard`, `scene`) and `acceptedStyle` (nullable SceneV1 style). |
| `SceneContext.releasedStyles` | Unique ordered list of SceneV1 styles authorized for new candidates by shipped release evidence; may be empty. |
| `Target.projectID` | UUID of the saved project, not an identity proof on its own. |
| `Target.episodeID` | UUID in the selected saved head. |
| `Target.shotID` | Optional UUID scoped to `episodeID`; required for shot commands, absent in `context`. |
| `Target.baseRevisionID` | UUID of the selected saved head. |
| `Target.saveToken` | UUID from the same saved snapshot as `baseRevisionID`. |

## Candidate, preview and acceptance

`SceneCandidate` is ephemeral. Validate and resolve references against the **same** saved target used to lint, render or review. An `Issue` in a failure is adapted from Core's `ValidationReport`; a passing report is `{ "issues": [] }`. Lint returns the existing `Finding` shape (`source:"lint"`, closed `kind`, optional `nodeID` if a node is targeted, bilingual `text`); findings are neither failure nor an authorization decision. Schema discovery returns the shared `sceneSchema` and optionally `specText`, not a different SceneV1 version.

| Field | Type and constraint |
|---|---|
| `SceneCandidate.bytes` | Strict UTF-8 SceneV1, raw ≤128 KiB, canonical ≤64 KiB. No paths, code or unknown fields; existing SceneV1 bounds, style and rights policies apply. |
| `SceneCandidate.sceneDigest` | `Digest` of the canonical bytes; add it to successful validate/lint results. |
| `SceneCandidate.validation` | Passing local report for the exact bytes and target. Add it to successful validate/lint results; lint also returns `findings`. |
| `PreviewResult.path` | Absolute physical path of the newly published external PNG. |
| `PreviewResult.sha256` | `Digest` of the actual PNG bytes, not source JSON. |
| `PreviewResult.width` / `PreviewResult.height` | Integer constants `1080` and `1920`. |
| `PreviewResult.time` / `PreviewResult.frame` | Requested normalized finite time in `[0,1]` and integer zero-based shot-relative frame sampled by the contract. |
| `PreviewResult.language` | Available requested `Language`. |
| `PreviewResult.target` | Saved `Target` including shot, so consumers can detect a newer context. |
| `AcceptanceResult.outcome` | `committed` or `noChange`; no-change does not create a new revision or token. |
| `AcceptanceResult.revisionID` / `AcceptanceResult.saveToken` | UUIDs for the resulting saved head/witness; existing values for no-change. |
| `AcceptanceResult.renderAssetDigest` | Nullable `Digest` of accepted shot media; non-null on a committed render (may reuse identical asset); null for a no-change on a legacy shot with no stored render. |
| `AcceptanceResult.validation` | Recomputed passing draft report for the accepted candidate. |

## One-use confirmation and reload (volatile, not package JSON)

| Field | Type and constraint |
|---|---|
| `ConfirmationGrant.scope` | Frozen operation (`sceneAccept` only), exact canonical bytes/digest and `Target`, physical path and package identity, and open document session/edit generation. No rebinding. |
| `ConfirmationGrant.requestID` | UUID valid only on the originating authenticated local connection. |
| `ConfirmationGrant.token` | Opaque random 256-bit value, unpadded base64url; app issues only on explicit approval, same live connection only, consume once; never persisted or printed. |
| `ConfirmationGrant.deadlines` | Monotonic review/issuance/transaction windows and bounded wire frames in the [confirmation contract](contracts/confirmation.md#messages-and-lifecycle). |
| `ConfirmationGrant.state` | `pending → granted → consumed → terminal`, or straight to terminal on pre-publication failure/revocation. No reset, refund or resumption. |
| `ReloadState.installed` | Last good coordinated project ID, head and save token; self-save reconciliation doesn't imply a CLI update is installed. |
| `ReloadState.pending` | Optional latest observed change or read fault; still not the saved baseline until validated and applied. |
| `ReloadState.generation` | Document identity/URL and local edit generation; recheck with disk witness at application. |
| `ReloadState.blockers` | Dirty conflict latch or active render/export/save/recovery; see [state table](contracts/app-reload.md#state-and-recovery). |

The original package schema is unchanged. A successful `committed` change extends immutable accepted history by one child revision and at most one distinct content-addressed render asset. No context dumps, grant state, helper paths, skill files or agent traces are persisted in `.camstudio`.
