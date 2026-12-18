# Data Model: Scene DSL (SceneV1)

`Entity.field` rows are the canonical constraints for implementation tasks. JSON is UTF-8. Scene data from a
model or a package is untrusted; model replies and package reads use the same validator. Field and element
shapes are in [contracts/scene-schema.md](contracts/scene-schema.md). Terms follow [spec.md](spec.md).

## SceneV1 (Core)

| Field | Constraint |
|---|---|
| `Scene.version` | Integer `1`; anything else refused. |
| `Scene.style` | One of `pixel`, `flat`, `motion`, `review`; must be a style currently released (OD-3) when generated; stored scenes of a later-held style still draw. |
| `Scene.palette` | 0-32 colours `#RRGGBB[AA]`; elements may use `pN` references in range. |
| `Scene.background` | Optional vertical gradient of two colours; default black. |
| `Scene.lowres` | Optional `[w,h]` from the fixed list (`[54,96]`, `[108,192]`, `[135,240]`, `[216,384]`); required for `pixel`. |
| `Scene.nodes` | 1-400 ordered elements with unique IDs; order is draw order. |
| `Scene.camera` | Optional keyframes (`t`, `scale` 0.5-3, `x`,`y` -1...1, `ease`); times strictly increasing in [0,1]; at most 16. |
| `Scene.effects` | At most 6 from the allow-list (`vignette`, `grain`, `scanlines`, `bloom`, `posterize`) with `amount` 0-1 or `levels` 2-16. |
| `Scene.canonicalBytes` | Sorted-key canonical JSON, at most 64 KiB; the digest used for identity and diff. |

## SceneNode (Core)

| Field | Constraint |
|---|---|
| `Node.id` | 1-32 chars `[a-z0-9_-]`, unique in the scene. |
| `Node.kind` | `rect`, `gradient`, `ellipse`, `poly`, `path`, `text`, `pixelGrid`, `particles`, `image`, `character`; unknown kinds and unknown keys refused. |
| `Node.depth` | 0-1 parallax factor, default 0. |
| `Node.anim` | At most 8 tracks per node: property from a per-kind list, 2-16 keys with increasing `t` in [0,1], eased. |
| Geometry | All numbers finite; coordinates in [-2,3] of canvas width/height; sizes in (0,4]; stroke widths 0-0.05. |
| `path.d` | 1-64 commands from `M L Q C Z`, first is `M`. |
| `poly.pts` | 3-256 points. |
| `pixelGrid` | Rectangular rows, at most 128x128, colour map entries valid; non-mapped characters transparent. |
| `particles` | Optional `preset` (`scatter` only), `count` 0-2000 total across the scene, signed 64-bit integer `seed`, size in (0,0.08] of width. |
| `text` | `slot` is one of `productName`, `line(id)`, `fact(id)`, `label(name)`; IDs must resolve in the episode; no literal strings. Size 0.01-0.2 of width. Resolved text per slot at most 140 characters per edition (`textTooLong`). |
| `image` | `assetDigest` of an admitted `photo` asset; export requires `Asset.exportUse` = `cleared` (otherwise refused, `badReference`); the illustrative label follows 001 rights rules and lives on the asset, not the node; no URLs or paths. |
| `character` | `ref` names an approved character; `pose` and `expression` must be in its sets; position and size bounded. No trait overrides. |
| Totals | At most 8,000 points per scene, 20,000 grid cells per scene, 400 nodes. |

## CharacterDefinition and canon (Core)

| Field | Constraint |
|---|---|
| `Character.name` | 1-32 chars `[a-z0-9_-]`, unique in canon. |
| `Character.base` | Identifier of a shipped base character (v1: one). |
| `Character.proportions` | Named parameters, each clamped to the base's published range. |
| `Character.palette` | Named colour slots, each `#RRGGBB`. |
| `Character.outfit` | One choice per outfit slot from the base's list. |
| `Character.poses`, `expressions` | Non-empty subsets of the base's sets; scenes use only these. |
| Canon rule | Stored as `CanonValue.character`; one slot per name; draft until the user approves; new episodes use the approved version of their canon revision; older revisions unchanged. `ApprovedCanon.characters` is read-only to scenes. |

## SceneShot (Core, extends 001 `Shot`)

| Field | Constraint |
|---|---|
| `ShotVisual.template` | New case `scene`; `photoMotion` and `productCard` unchanged. |
| `ShotVisual.layers` | For `scene`: exactly one `.scene(SceneV1)`; `palette`, `grade` and `keyframes` follow 001 meaning (keyframes derived from `Scene.camera`). |
| `Shot.renderAssetDigest` | Hash of accepted rendered media; absent until accepted. |
| Validation | A scene shot is valid only if its scene validates against the current episode (slots, assets, characters) and its draw cost is within budget. |
| Package format | Scene-bearing packages are refused unmodified by pre-002 readers. The mechanism (format version or refusal of an unknown template) is fixed by the R-08 evidence (T006) before T066; packages without scene shots keep their current bytes and version. |

## SceneAttempt, ValidationReport, Finding, Candidate (Core values, App state)

| Entity | Constraint |
|---|---|
| `SceneAttempt` | Request ID, base revision, shot ID, style, `callsUsed` 0-3, `callCap` 3, one batch approval record covering the shown cap (001 `Attempt.consent`), terminal outcome; not accepted history. |
| `ValidationReport` | Pass, or ordered list of `{reason, path, limit?}` from a closed reason list; never contains model text beyond the offending key name and path. |
| `Finding` | Source `lint` or `critic`; kind from the lint list; target node ID; plain-language text in EN and VI. |
| `Candidate` | A validated scene awaiting accept/discard; at most one per shot; commits only against the unchanged base head. |

## StyleRelease (App/scripts evidence)

| Field | Constraint |
|---|---|
| `style`, `route` | Style and qualified text route (`claude`/`codex`) tested. |
| `prompts`, `firstTryValid`, `afterFollowUpsValid` | Counts, with the committed prompt-set digest. |
| `released` | True only if first-try >= 80% and after follow-ups >= 95% (OD-3). |
| Use | A shipped record read by the app; absent or false hides the style from new generation. |

## Relationships and state

- Episode -> Shots -> (`ShotVisual` -> Scene -> Nodes); Nodes reference Assets (images), Characters (canon),
  Script lines/facts (text slots).
- Scene shot states: `none` -> `candidate` (validated, awaiting user) -> `accepted` (rendered asset hashed,
  new revision) ; `failed` keeps the previous accepted picture or falls back visibly to the product card.
- Cancelled, failed, late or stale attempts never change accepted state; a candidate is discarded if its base head changed.
