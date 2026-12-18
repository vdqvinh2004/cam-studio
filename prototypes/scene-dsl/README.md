# SceneV1 prototype (R4 follow-up, throwaway)

Judge real quality of "LLM writes JSON, native renderer draws". Not product code. Spec the LLM saw: `prompts/spec.md`.

- Renderer: `Sources/scene-render/main.swift` (Core Graphics + Core Text + Core Image, one file).
  `swift build -c release && .build/out/Products/Release/scene-render scenes/pixel.json out/pixel.png`
- Input is JSON only. Strict allow-list of kinds and keys (unknown => reject), numeric bounds, colour/palette-ref checks.
  No script, URL, path or code is ever interpreted. Caps: 400 nodes, 8000 vertices, 256 commands/path, 20000 grid cells,
  2000 particles, 6 effects, 140-char text, 5 s render budget (checked between nodes).
- LLM: `claude -p --output-format json --tools "" --no-session-persistence --disable-slash-commands --strict-mcp-config
  --setting-sources ""`, prompt on stdin, empty scratch cwd (`run_claude.sh`). 4 calls total (limit 6). Model = the owner's
  default `claude` 2.1.351 config (not pinned). Raw replies in `raw/`.
- No Kenney or other third-party assets used; everything is procedural. Nothing to license.

## Results (1080x1920 PNG, Apple Silicon, release build)

| Shot | Scene | PNG | Nodes | Render | LLM time / API-equiv cost | Verdict |
|---|---|---|---|---|---|---|
| Pixel hero in forest | `scenes/pixel.json` | `out/pixel.png` | 45 | 73 ms | 40 s / $0.13 | Good, usable first try |
| Flat cartoon chef kitchen v1 | `scenes/cartoon_v1.json` | `out/cartoon_v1.png` | 165 | 102 ms | 132 s / $0.36 | Good; 5 composition flaws |
| Cartoon v2 (after critic) | `scenes/cartoon_v2.json` | `out/cartoon_v2.png` | 182 | 103 ms | 109 s / $0.47 | Better; 4 of 5 notes fixed |
| Product review, headphones | `scenes/product.json` | `out/product.png` | 49 | 128 ms | 54 s / $0.17 | Very good, near ship-quality layout |

Every scene decoded and validated on the first attempt (0 repairs needed). Costs are the CLI's reported
`total_cost_usd`; on a plan they are not billed per call, but latency (40-130 s) is real.

## What worked
- Pixel: `lowres:[108,192]` + nearest upscale + a `pixelGrid` hero sprite gave genuine 16-bit look; layered pines,
  sun, fireflies, vignette/scanline effects all read well. The LLM kept to a small palette.
- Product card: layout, hierarchy, stars, pros/cons, price tag and headphones from paths/ellipses were clean.
  Text rendering via Core Text is crisp. (Prototype allows free text; product should restrict to reviewed facts.)
- Cartoon: a full kitchen with props came from rect/ellipse/path primitives, coherent palette, consistent outlines.
- Rendering is cheap: 70-130 ms per frame, so Ken Burns/parallax over a static scene costs nothing.

## What looked bad
- Cartoon v1: hat covered the window, pot floated with no cooktop, arm is a thin detached outline, empty floor, no shadows.
- Cartoon v2 (critic fixed): window clear, cooktop, rug, stool, shadows added. Still: arm thin, a stray white rectangle on the oven door.
- Pixel: hero sprite is small and a bit muddy; face has one-eye look. No animation frames tested.
- Characters stay "clip-art": no consistent proportions guarantee across shots (need a rig, see R4 report).

## Critic pass (call 4)
No image input was attempted (needs extra setup; `--tools ""` blocks the Read tool). The critic input was the scene JSON plus
text notes I wrote after looking at the render, so this measures "LLM revises a scene from feedback", not a model-vision critic.
The LLM applied the notes faithfully with no regressions in the rest of the scene. Whether the CLI can see thumbnails is still open.

## Safety checks (tests/)
`reject_kind.json` (script kind), `reject_key.json` (href key), `reject_nodes.json` (401 nodes), `reject_vertices.json`
(9001 vertices), `slow_single_node.json` (one path, 2600 cubic commands): all rejected with a message.

## Finding that changed the caps
Before adding the 256-commands/path cap, a single legal path of 7,800 vertices passed validation and took **30 s** to fill,
because the render budget is only checked between nodes. Per-node caps (or rendering on a cancellable task with a hard
deadline) are required, not just whole-scene caps. The R4 report suggested 64 segments/path; 256 here is enough for the
LLM's output (largest observed path is far smaller) but time-limits per node remain unsolved.

## Verdict
The DSL route is viable for pixel, flat cartoon and product-review in v1. Quality ceiling for characters is clip-art
unless we ship a hand-made rig/asset kit; use one critic round (it helped). Not measured: anime-like, 2.5D, animation,
repeatability (one sample per brief, no variance), vision critic.
