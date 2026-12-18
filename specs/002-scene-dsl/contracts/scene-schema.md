# Scene schema contract (SceneV1)

Data only. The text model sees this contract as a short spec (about 3 KB, see
[prototype spec](../../../prototypes/scene-dsl/prompts/spec.md)) plus the brief; the validator in `StudioCore`
is the authority. Anything not listed is refused. Constraints per field are in [data-model](../data-model.md).

## Coordinates and colour

x is a fraction of canvas width, y a fraction of canvas height (origin top-left). Canvas is fixed 1080x1920.
Sizes marked "of width" are fractions of width. Colour is `#RRGGBB`, `#RRGGBBAA` or palette ref `p0`..`pN`.

## Top level (no other keys)

`version`(=1), `style`, `palette`, `background{top,bottom}`, `lowres`, `nodes`, `camera`, `effects`.

## Nodes (draw order = array order)

| Kind | Keys (besides `id`, `kind`, `depth`, `anim`) |
|---|---|
| `rect` | x,y,w,h, fill, radius, stroke, strokeW |
| `gradient` | x,y,w,h, top, bottom |
| `ellipse` | cx,cy,rx,ry, fill, stroke, strokeW |
| `poly` | pts, fill, stroke, strokeW |
| `path` | d (`M`,`L`,`Q`,`C`,`Z`), fill, stroke, strokeW |
| `text` | slot, x, y, size, color, align, weight (no literal text) |
| `pixelGrid` | x, y, w, rows, colors |
| `particles` | preset, seed, count, x,y,w,h, size, color |
| `image` | assetDigest, x,y,w,h, fit (`cover` or `contain`) |
| `character` | ref, pose, expression, x, y, size |

Text `slot` forms: `{"slot":"productName"}`, `{"slot":"line","id":"<script line id>"}`,
`{"slot":"fact","id":"<fact id>"}`, `{"slot":"label","name":"price|pros|cons|rating|..."}`.
The label list is bilingual and fixed in `StudioCore`.

## Animation

`camera`: `[{t,scale,x,y,ease}]`. Node `anim`: `[{prop,keys:[[t,value],...],ease}]` with `prop` from a per-kind
list: that kind's geometry keys (`x,y,cx,cy,w,h,rx,ry,size` where supported), `scale`, `rotation`, `opacity`, and
`fill` for filled shapes. `ease`: `linear|in|out|inOut`. `t` is shot-relative.

## Limits (initial; tune with measurement)

| Limit | Value |
|---|---|
| Scene bytes (canonical) | 64 KiB |
| Nodes | 400 |
| Path commands per path | 256 |
| Points per scene | 8,000 (rect 4, ellipse 16, poly pts, path by segment) |
| Grid | 128x128 per grid, 20,000 cells per scene |
| Particles / effects | 2,000 / 6 |
| Text | from slots only; label list fixed |
| Draw allowance (hard) | 1 s per node, 5 s per frame, 90 s per shot (60 s export is a typical target, not a cap) |
| Cost estimate | Over budget refuses before drawing (see render contract) |

## Refusal reasons (closed list)

`unsupportedVersion`, `unknownKey`, `unknownKind`, `badNumber`, `outOfRange`, `badColor`, `duplicateID`,
`badReference` (asset, character, pose, expression, slot ID, palette index), `textSource`, `tooManyNodes`,
`pathTooLong`, `tooManyPoints`, `gridTooLarge`, `tooManyParticles`, `tooManyEffects`, `sceneTooLarge`, `textTooLong` (resolved text over 140 characters),
`badKeyframe`, `costOverBudget`, `deadlineExceeded`, `styleNotReleased`. Each carries a path (for example
`nodes[3].d`) and is shown with plain EN/VI text.

## Example

```json
{
  "version": 1, "style": "review",
  "palette": ["#0b1020", "#f5f5f7", "#ff7a30"],
  "background": {"top": "p0", "bottom": "#1b2540"},
  "nodes": [
    {"id": "hero", "kind": "image", "assetDigest": "sha256:...", "x": 0.1, "y": 0.1, "w": 0.8, "h": 0.4, "depth": 0.3},
    {"id": "title", "kind": "text", "slot": "productName", "x": 0.5, "y": 0.58, "size": 0.08, "color": "p1", "align": "center", "weight": "bold"},
    {"id": "price", "kind": "text", "slot": "label", "name": "price", "x": 0.5, "y": 0.9, "size": 0.04, "color": "p2", "align": "center"}
  ],
  "camera": [{"t": 0, "scale": 1.0, "x": 0, "y": 0, "ease": "inOut"}, {"t": 1, "scale": 1.06, "x": 0.01, "y": -0.01, "ease": "inOut"}],
  "effects": [{"kind": "vignette", "amount": 0.3}]
}
```
