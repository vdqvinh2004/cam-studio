# R4 — Code-rendered visuals (LLM writes a scene, CamStudio draws it)

**Decision, 2026-12-18:** Build one typed JSON scene DSL (`SceneV1`) drawn by our own Core Graphics/Core Image
renderer. Do not ship SVG, Lottie or a 3D scene format as a model-facing format in v1. Add a strict SVG-subset
*importer* and Lottie *playback of vetted, bundled files* later. The LLM picks, recolours, poses and composes
assets and primitives; it never writes code.

**Evidence rules:** primary sources only; paper numbers are the authors' own, not CamStudio's. **UNVERIFIED** means
no adequate evidence found. Today's text LLMs (`claude`/`codex`) are general models, not the fine-tuned models
in most papers below, so published numbers are an *upper bound* for fine-tuned systems and a *warning* for
general ones.

Repo note: the public types named in the task live in `Sources/StudioCore/CutPlan.swift` (not `PlanModel.swift`).
Today `ShotVisual` = `template` (`photoMotion` | `productCard`) + `palette` (`neutral|warm|cool`) + `layers`
(`photo | productName | accent`) + `keyframes` (`CameraKeyframe`: frame, scale, x, y) + `grade`
(`neutral|darker|brighter`). `ShotRenderer` already draws these with Core Graphics. The DSL below extends these
types; it does not replace them.

## 1. Formats an LLM can write, and what each reaches

| Format | License / source | Apple Silicon fit | LLM writes it well? | Verdict |
|---|---|---|---|---|
| **Own typed JSON scene DSL** (shapes, Bezier paths, gradients, text, masks, pixel grids + palettes, particles, keyframes) | Ours (MIT) | Core Graphics/Core Animation/Metal; CPU rasteriser at 1080×1920 is fine for ≤ few hundred elements, GPU not required | Best: closed vocabulary, schema-checkable, errors are local and fixable by re-prompt | **USE (v1 core)** |
| **SVG Tiny / strict subset**, own parser | [W3C SVG Tiny 1.2](https://www.w3.org/TR/SVGTiny12/) spec; our parser | Same renderer once parsed into DSL nodes | Good for static icons/illustration (see §2); weak on animation, weak at complex coordinates | **USE as import/normalise only**: parse into DSL nodes, drop everything unlisted |
| **Lottie JSON** | [lottie-ios](https://github.com/airbnb/lottie-ios/blob/master/LICENSE) Apache-2.0 (v4.6.1 on [CocoaPods](https://cocoapods.org/pods/lottie-ios)); Core Animation engine default since 4.0 ([Airbnb](https://medium.com/airbnb-engineering/announcing-lottie-4-0-for-ios-d4d226862a54)); dotLottie spec/SDKs MIT, ThorVG renderer MIT ([dotLottie](https://lottiefiles.com/dotlottie)) | Native, good | **Poor** from general LLMs: [OmniLottie](https://arxiv.org/abs/2603.02138) (CVPR 2026) reports valid-render rates DeepSeekV3 9.3 %, GPT-5 12.7 %, Qwen2.5-VL-3B 0 % on text-to-Lottie; its own fine-tuned model 88.3 % | **DEFER**: play vetted bundled Lottie (spinners, confetti) chosen by id; never accept model-authored Lottie |
| **SceneKit / RealityKit scene description** | Apple frameworks, no weights. SceneKit [soft-deprecated](https://developer.apple.com/documentation/realitykit/bringing-your-scenekit-projects-to-realitykit) | Native Metal | Layout from relations works (§2); raw coordinates do not | **DEFER to v1.5**: DSL node `scene3d` with primitives + vetted USDZ ids, RealityKit offscreen capture |
| **Core Image filter graphs** | Apple, no weights | Native, GPU | Fine when restricted to enumerated filters + numeric params | **USE** as `grade`/`effect` nodes from an allow-list (blur, vignette, bloom, pixellate, posterize, colour-controls, halftone) |
| **Metal shader presets**, numeric params only | Our shaders (MIT) | Native, GPU | Fine: LLM sets numbers, never source | **USE (small set)**: gradient-noise bg, scanlines, glow, film grain; 5–8 presets |

Why not model-authored SVG/HTML rendered by WebKit: R1 already allows WKWebView only for *trusted* templates, and
the constitution forbids rendering unsanitised SVG/HTML with code or network. A subset parser into our own node
types gives the same reach with no script, no external refs, no `foreignObject`, no filters beyond our list.

## 2. Evidence of LLM quality

### Vector / SVG
- [StarVector](https://arxiv.org/abs/2312.11556) (CVPR 2025): VLM emitting SVG code; strong on icons/logos/diagrams;
  the [OmniSVG paper](https://papers.nips.cc/paper_files/paper/2025/file/a510f05a574d4203ef3952973672fe2f-Paper-Conference.pdf)
  reports it fails on complex SVGs.
- [OmniSVG](https://github.com/OmniSVG/OmniSVG) (NeurIPS 2025): parameterised-command tokenisation on a VLM; MMSVG-2M
  dataset; MMSVG-Bench (icon, illustration, character subsets) released 2025-12-02. Reaches anime-character SVGs,
  but this is a fine-tuned open model, not the user's CLI. Weights licence: UNVERIFIED here (check before v2 use).
- [SVGenius](https://arxiv.org/abs/2506.03139) (ACM MM 2025): 2,377 queries, 22 models; proprietary models beat open
  ones; **all models degrade as complexity rises**; reasoning-trained models help more than scale.
- [IntroSVG](https://arxiv.org/abs/2603.09312): generator–critic loop using rendering feedback. Direct support for
  the critic loop in §3.
- Chat2SVG (CVPR 2025), LLM4SVG (CVPR 2025), IconShop (SIGGRAPH Asia 2023): same pattern (LLM drafts shapes, a
  refinement stage fixes them); I did not re-fetch these three: treat figures as UNVERIFIED.
- **Reading:** LLMs draw recognisable *simple* flat vector subjects (icons, props, backgrounds, 10–60 paths).
  Quality collapses on characters with consistent proportions and on high path counts.

### Pixel art
- [PixelBench (Zhang et al.)](https://arxiv.org/abs/2611.02540): model outputs palette + index grid. Strongest
  models make recognisable images from text; **quality rises with resolution up to a point, then falls**. So grids
  must stay small (target 16–64 px sprites, 128×~228 backgrounds then integer upscale).
- [PixelBench (Hong et al.)](https://arxiv.org/abs/2611.20628): index-matrix canvas, tool-calling environment, 1,200
  human-ranked artworks. Tool-style drawing (rects/lines/fills on a grid) is a studied alternative to raw grids.
- **Reading:** the palette+index-grid shape is the one LLMs handle best; we add rect/line/mirror/fill ops so the
  LLM edits symmetric shapes without writing every cell.

### Lottie / animation
- OmniLottie numbers above; [LottieGPT](https://openaccess.thecvf.com/content/CVPR2026/papers/Chen_LottieGPT_Tokenizing_Vector_Animation_for_Autoregressive_Generation_CVPR_2026_paper.pdf)
  (CVPR 2026) also fine-tunes. [Graphic-Design-Bench](https://arxiv.org/abs/2604.04192): Lottie generation
  "feasible but far from solved", validity falls with image input. **Reading:** do not make Lottie the model-facing
  format; our keyframe track (property + easing + time) is a tiny subset the LLM gets right.

### 3D layout
- [Holodeck](https://openaccess.thecvf.com/content/CVPR2024/papers/Yang_Holodeck_Language_Guided_Generation_of_3D_Embodied_AI_Environments_CVPR_2024_paper.pdf)
  (CVPR 2024): LLM outputs **relations** ("table in front of sofa"); a solver turns them into coordinates. Its
  ablation vs direct numeric placement (LayoutGPT-style) favours relations.
  LayoutGPT (NeurIPS 2023): direct numeric layout via in-context examples; limited spatial reasoning
  ([later surveys](https://arxiv.org/abs/2506.05341) say the same). SceneCraft (ICML 2024, Blender-code agent)
  needs code execution: **rejected by the constitution**.
- **Reading:** for 2.5D/3D the LLM names assets and relations (`left_of`, `on`, `behind`, `near`) plus camera
  preset; our code solves positions. Never numeric xyz from the LLM beyond coarse slots.

### Character consistency
- No benchmark found that measures consistency for *LLM-posed parametric rigs* (UNVERIFIED). Reasoning: a rig fixes
  identity in code (proportions, outfit, palette, face set); the LLM only varies pose/expression/position from
  enumerated ids. This is how a series canon (decision 6) stays stable across episodes. Raster models and free
  SVG both drift.

## 3. Hybrid ideas

1. **Open asset kits.** [Kenney](https://kenney.itch.io/kenney-game-assets): all CC0, 200+ packs, ~60k assets, no
   attribution needed. [OpenGameArt](https://opengameart.org/) mixes CC0/CC-BY/GPL: ingest **CC0 only**, record
   per-asset source URL + version + licence in the pack manifest (constitution: exact-version provenance).
2. **Pick + recolour + compose.** LLM emits `{asset:"kenney.ui.button_round", tint:"#ff7a30", at:[x,y]}`.
   Recolour = palette remap (pixel) or tint/hue-rotate (vector). Cheapest, highest-quality path for anything
   with a human shape.
3. **Parametric character rig.** One bundled 2D rig (head, torso, limbs, 6 expressions, 8 poses, ~20 outfit slots,
   palette slots). LLM sets `rig:"host_a", pose:"point_right", expression:"smile", outfit:{...}`.
   We author one rig by hand (art budget is the real cost) and later a second.
4. **Ken Burns / parallax over layers.** Layers carry `depth` 0–1; camera keyframes move layers by `depth`
   factor. Already half there (`CameraKeyframe`). Gives 2.5D without a 3D engine; works on AI stills and photos
   too (decision 2).
5. **Critic loop.** Render frame 0 + mid + last at 512 px, send as image input to the same CLI, ask for a JSON patch
   (RFC 6902-style, ops on node ids) plus pass/fail on a rubric (overlap, text legibility, off-canvas, palette
   contrast). Cap at 2 rounds. Backed by [IntroSVG](https://arxiv.org/abs/2603.09312). Qualify first that each
   CLI accepts image input under our sandbox rules (R3); if not, fall back to rule-based lint only.
6. **Lint first, critic second.** Deterministic checks (text contrast ≥ 4.5:1, safe margins, text fits box,
   element overlap ratio) catch most defects with no model call.

## 4. Safety and limits

**No code execution is needed.** The renderer interprets a closed set of node kinds; every field is data. This
satisfies the constitution rule that model output is data and never executed Swift/JS/shell, and the rule against
unsanitised SVG/HTML.

Validation pipeline (all before any pixel is drawn):
1. **Decode** with strict `Codable` (unknown keys/kinds → error, not ignore); `version` field required.
2. **Schema bounds:** canvas fixed by project (never LLM-set); numbers finite; coordinates in −2…3 of canvas;
   sizes ≤ 4× canvas; colours `#RRGGBB[AA]` or palette-slot id; durations ≤ shot length; text ≤ 140 chars, from
   reviewed script/product facts only (matches the existing "no free-form copy" rule on `ScriptLine`).
3. **Caps:** ≤ 400 nodes, ≤ 64 path segments/path and ≤ 8,000 vertices total, ≤ 12 gradient stops, ≤ 256×256
   pixel grid, ≤ 16 palette entries/grid, ≤ 4 particle emitters × 500 particles, ≤ 6 effects, ≤ 8 mask depth 1.
   Starting numbers; **tune with the prototype**.
4. **References:** `asset` ids resolve only inside installed packs; no URLs, no file paths, no `data:`.
5. **Time budget:** render each shot on a cancellable task; measure first frame; abort if frame > 250 ms estimated
   (cost model = nodes × area) or total > N s; failure returns a lint report to the LLM (max 2 repairs), then falls
   back to the `productCard` template. No silent substitute: surface the failure in the UI (constitution).
6. **Determinism:** seeded particles/noise; same DSL → same pixels, so revisions diff and cache by digest.
7. **Sandbox:** DSL parse + render run in-process only on already-validated structs; the CLI call itself keeps
   the R3 rules (stdin prompt, empty scratch dir, no tools).

**Cannot reach:** photoreal people/products, realistic materials, complex hair/cloth, believable lip-sync faces,
painterly anime shading, real 3D characters. **What fills the gap:** the user's own photos (Ken Burns, parallax
cutouts, grade; already the v1 path), Codex `$imagegen` stills where terms allow (decision 2), and v2 local models
(FLUX.2 Klein 4B etc.) behind the media-provider interface. The DSL stays useful there as the *layout/overlay*
layer (captions, price tags, arrows) on top of raster plates.

## 5. Recommended DSL shape

```json
{
  "version": 1,
  "style": "flat",
  "palette": ["#101820", "#f2f2f2", "#ff7a30", "#3b82f6"],
  "background": {"kind": "gradient", "angle": 90, "stops": [[0, "p0"], [1, "p3"]]},
  "nodes": [
    {"id": "n1", "kind": "asset", "ref": "pack.flat.phone_01", "tint": "p2",
     "at": [0.5, 0.55], "size": 0.5, "depth": 0.3},
    {"id": "n2", "kind": "rig", "ref": "host_a", "pose": "point_right",
     "expression": "smile", "at": [0.25, 0.7], "size": 0.6, "depth": 0.6},
    {"id": "n3", "kind": "path", "d": "M0.1 0.9 C0.3 0.8 0.7 1.0 0.9 0.9 L0.9 1 L0.1 1 Z",
     "fill": "p1", "depth": 0.1},
    {"id": "n4", "kind": "pixelGrid", "w": 16, "h": 16, "colors": ["p0","p2","p1"],
     "rows": ["0000111100001111", "…"], "at": [0.8, 0.2], "size": 0.2, "scale": "nearest"},
    {"id": "n5", "kind": "text", "slot": "productName", "style": "title", "at": [0.5, 0.12]},
    {"id": "n6", "kind": "particles", "preset": "sparkle", "count": 80, "seed": 7,
     "region": [0.2, 0.2, 0.8, 0.5]}
  ],
  "effects": [{"kind": "vignette", "amount": 0.3}, {"kind": "grain", "amount": 0.05}],
  "camera": [
    {"t": 0.0, "scale": 1.0, "x": 0, "y": 0, "ease": "inOut"},
    {"t": 1.0, "scale": 1.08, "x": 0.02, "y": -0.01, "ease": "inOut"}
  ],
  "anim": [{"node": "n1", "prop": "y", "keys": [[0, 0.58], [1, 0.55]], "ease": "out"}]
}
```

Notes: `t` is 0…1 of the shot (avoids frame-rate coupling; converts to today's `CameraKeyframe.frame`).
`p0…pN` are palette indices. Coordinates are canvas fractions. `slot` text pulls reviewed copy, never free text.
Migration: `ShotVisual.layers` gains `.scene(SceneV1)`; `template`, `grade`, `keyframes` stay.

## 6. Per-style verdict

| Style | Reach with DSL + kits | Main risk | Verdict v1 |
|---|---|---|---|
| Pixel art | **High.** Palette+index grid, nearest-neighbour upscale, CRT/posterize effects; LLMs OK at ≤ 64 px ([PixelBench](https://arxiv.org/abs/2611.02540)) | Sprite recognisability; animation frames drift | **SHIP** |
| Flat / cartoon | **High** with asset kit + rig + paths; free-drawn characters weak | Character consistency, art cost of the rig | **SHIP** (kit-first) |
| Motion graphics | **Highest.** Shapes, text, keyframes, particles, easings | Needs good motion templates, not model taste | **SHIP** |
| Product-review layouts | **Highest.** Cards, ratings, pros/cons, price tags over user photos | Copy must stay tied to reviewed facts | **SHIP** (extends `productCard`) |
| Anime-like | **Low–medium.** Flat anime needs a rig with anime proportions + shading layers; free generation reaches only simple faces (OmniSVG shows it with a fine-tuned model) | Quality bar, art cost | **LATER**: one hand-authored anime rig, or v2 local model |
| 2.5D / 3D | **Medium.** Parallax layers now; RealityKit primitives + vetted USDZ with relation-based placement later | Solver + asset licensing | **Parallax SHIP; 3D scene v1.5** |
| "Realistic" | **None** from code | Not reachable | **NO**: user photos, `$imagegen`, v2 models |

## 7. Size of v1 work (task terms)

| Task | Size |
|---|---|
| `SceneV1` types + strict decode + validator (bounds, caps, id resolution) | M |
| Renderer: shape/path/gradient/mask/text/image nodes in Core Graphics, depth-parallax camera | L |
| Pixel grid node + palette remap + nearest upscale | S |
| Core Image effect allow-list (6 effects) | S |
| Particle presets (3, seeded) | S |
| Keyframe/easing evaluator, `t`→frame mapping | S |
| Asset pack format + manifest (licence, source, version) + Kenney CC0 import of one 2D pack | M |
| Parametric rig v1 (1 character, poses/expressions/outfits) | L (mostly art) |
| Prompt + JSON-schema output contract + repair loop (2 rounds) | M |
| Deterministic lint (contrast, margins, overflow) | M |
| Critic loop with thumbnails (after image-input qualification per CLI) | M |
| Tests: validator fuzz, golden-pixel render per style, determinism, time-budget abort | M |
| UI: scene preview, lint/failure report, locked-shot regenerate scope | M |

Rough total: 2 L + 7 M + 4 S. Critical path: validator → renderer → prompt contract. Rig and critic loop can slip
without blocking the pixel/product/motion styles.

## 8. One-day prototype plan (throwaway, outside `Sources/`)

Goal: learn whether `claude -p` / `codex` text writes DSL that renders acceptably, and the failure rate.

1. **(1.5 h)** Hand-write `SceneV1` Swift `Codable` + validator (caps above) in a scratch package; a CLI
   `scene-render in.json out.png --frames N` using Core Graphics.
2. **(2 h)** Node kinds for the three samples only: rect/roundedRect, path, gradient, text, pixelGrid, asset
   (3 hand-picked Kenney CC0 sprites), particles(sparkle), camera keys.
3. **(1 h)** Prompt + JSON-schema contract; run each CLI 10× per sample; record decode-pass %, validator-pass %,
   render time.
4. **(1.5 h)** Three shots, 1080×1920, 3 s each:
   - **Pixel:** 32×32 sprite phone hero on a 64×114 night-city background, integer-upscaled, posterize + scanlines.
   - **Flat cartoon:** kit shapes + 1 rigless character from assets, parallax camera, gradient sky.
   - **Product review:** user product photo cut-out card, title from `productName` slot, 4-star bar, 2 pros, price tag,
     slow zoom.
5. **(1 h)** Add the thumbnail critic round on one sample; compare score before/after by eye.
6. **(1 h)** Write up: pass rates, render ms/frame on M-series, which node kinds the LLM misused, cap tuning.

**Pass bar:** ≥ 80 % first-try validator pass and ≥ 95 % after 2 repairs; ≤ 50 ms/frame for flat scenes;
pixel and product shots judged usable by the owner without the critic. If the flat-cartoon sample fails the
bar without a rig, v1 ships pixel + motion + product only and cartoon waits on the rig.

## Unverified / not done
- CLI image-input behaviour under our sandbox (needed for the critic loop).
- Chat2SVG / LLM4SVG / IconShop figures; OmniSVG weights licence; Apple Silicon render timings (no measurement).
- No benchmark found for rig-based character consistency.
- Cap values in §4 are initial guesses.
