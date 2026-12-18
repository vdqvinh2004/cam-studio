# Research: Scene DSL (SceneV1)

No sub-dispatch. Decisions come from [R4](../../docs/research/R4-code-rendered-visuals.md), the
[prototype](../../prototypes/scene-dsl/README.md) (one run per brief, a hint not proof), the constitution
and 001 contracts. **UNVERIFIED** means no evidence yet; each has a plan task or measurement.

## R-01 Scene format
- **Decision**: One own typed JSON format (SceneV1), strict decode, closed vocabulary.
- **Rationale**: Closed vocabulary is schema-checkable and errors are local. General LLMs write valid Lottie
  only 9-13% of the time (OmniLottie, CVPR 2026); SVG quality falls with complexity (SVGenius, ACM MM 2025).
  Prototype: 3/3 scenes valid on first try.
- **Alternatives**: SVG subset (import-only later), Lottie (play bundled, vetted files later), SceneKit/RealityKit
  (v1.5), WebKit (constitution forbids untrusted web content).

## R-02 Where a scene lives
- **Decision**: Inline in `ShotLayer.scene(SceneV1)`, canonical JSON, max 64 KiB; accepted media stays a hashed asset.
- **Rationale**: Snapshots in 001 are validated values; scenes are small (4-17 KB in prototype) and diff/undo with the revision.
- **Alternatives**: Separate content-addressed scene asset (more moving parts, dangling-reference cases).

## R-03 Enforcing per-node deadlines (open risk)
- **Finding**: A single legal 7,800-vertex path took 30 s to fill; a between-node time check cannot interrupt it.
- **Decision**: Three layers: (1) per-path cap 256 commands and per-scene point cap in the validator; (2) a cost
  estimate (points x covered area, plus blur/shadow/effect weights) rejecting scenes over budget before drawing;
  (3) draw on a cancellable worker, with a watchdog that abandons and discards a late result at the allowance.
- **Open**: Core Graphics calls are not interruptible. Task: measure the worst case allowed by the caps (256
  commands, full-canvas fill, stroke, alpha) on the target Mac. If any allowed node exceeds 1 s, tighten caps; if
  still unbounded, draw in a killable helper process (same pattern as the voice helper). Status: UNVERIFIED.

## R-04 Provider operation and consent for 3 calls
- **Finding**: Prototype scene calls took 40-132 s; the 001 planning deadline is 120 s.
- **Decision**: Scene operations get an initial 240 s deadline (to be re-measured); stdin <= 64 KiB (spec ~3 KB
  + brief + character names + findings fits), stdout <= 2 MiB, same no-tools/scratch/schema rules; one live
  call at a time app-wide, so the 3 calls run in sequence.
- **Consent**: One approval before the run names the cap (3), the data categories sent (brief text, approved
  character names, scene data, finding text) and that no new data class is added by follow-ups. Each call
  re-checks route and qualification; a follow-up never runs after a cancel, an uncertain outcome or a changed
  route. Confirm that this grouped wording satisfies 001's exact-operation consent contract (owner accepted OD-2). 
- **Alternatives**: Re-prompt per call (safer, noisier UX); rejected by OD-2.

## R-05 Characters
- **Decision**: Character definition = bounded choices over one shipped original procedural base character
  (proportion sliders in fixed ranges, palette slots, outfit slots, face set, pose set, expression set),
  stored as an approved canon fact; scenes reference name + pose + expression + position only.
- **Rationale**: Identity lives in code and canon, not in model output, so it cannot drift (no benchmark found
  for rig consistency; UNVERIFIED, tested by SC-008). OD-1 forbids third-party art.
- **Alternatives**: Model-drawn characters (drift), asset packs (rejected by OD-1).

## R-06 Determinism
- **Decision**: Fixed integer canvas, no wall-clock or system random, seeded generator, font chosen by
  explicit list with a fallback for Vietnamese diacritics, no GPU-dependent effect nondeterminism.
- **UNVERIFIED**: Core Image GPU vs software output equality and font fallback stability across macOS updates.
  Task: render x10 and compare hashes; compare GPU/software; if differ, use software or drawn effects only.
  Claim is "same Mac, same OS build".

## R-07 Motion model
- **Decision**: Keyframes use shot-relative time t in [0,1], eased; depth 0..1 scales camera shift per layer.
  At acceptance the camera track converts to the existing frame-based `CameraKeyframe`s so 001 playback is reused.
- **Alternatives**: Absolute frames (break on length edits).

## R-08 Older-app and package compatibility
- **Decision**: `Project.formatVersion` stays 1; an unknown shot template fails strict decode, so a 001 build
  refuses a scene package without writing. UNVERIFIED against the actual 001 release: add a test with a
  scene-bearing package opened by the pre-002 decoder.

## R-09 Text and localization
- **Decision**: Text nodes are slots: `productName`, `line(id)`, `fact(id)`, `label(name)`. Label words come from
  one bilingual list in Core. Fit checks run for both editions.
- **Rationale**: Keeps the 001 no-free-form-claims rule; one scene serves EN and VI.

## R-10 Style release gate (OD-3)
- **Decision**: Per style and per qualified route, run a committed prompt set (minimum 10 prompts, user
  approved, via `scripts/scene-trial.sh`). Valid = passes validator and draws within allowances. First-try rate
  >= 80% and rate within the 3-call cap >= 95%. With 10 prompts, 95% means 10/10; 20 prompts is recommended
  to make the gate less brittle (95% = 19/20). Results go to `evidence/`; the app reads a shipped
  style-release record and offers only passing styles.
- **Cost note**: 10 prompts x 4 styles = 40 first calls plus follow-ups; each is a user-approved subscription call.

## R-11 Critic loop
- **Decision**: Fixed lint first (no model), then up to two follow-ups shared with validation repair. Text-only.
  Prototype: a text critic fixed 4 of 5 composition notes (note written by a human; a lint-produced note
  has not been measured: UNVERIFIED).

## R-12 Pixel style
- **Decision**: Low-res canvases from a fixed list dividing 1080x1920 by the same integer; draw without
  smoothing then nearest upscale; sprite grids <= 128x128.
