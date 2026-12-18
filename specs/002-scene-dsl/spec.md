# Feature Specification: Scene DSL (SceneV1)

**Feature Branch**: `main` (no branch hook; spec directory `002-scene-dsl`)

**Created**: 2026-12-18

**Status**: Draft

**Input**: User description: "SceneV1: LLM-authored declarative scenes rendered natively and animated into CamStudio shots. Styles: pixel, flat cartoon, motion graphics, product review. Keyframe animation and parallax, text critic loop, strict validator with per-node render deadlines and path/vertex caps, new shot kind in the 001 cut plan, character consistency across episodes through reusable parametric characters in series canon. Out of scope: anime, 3D, image-input critic, model-authored SVG or Lottie." Evidence: [R4 report](../../docs/research/R4-code-rendered-visuals.md) and [prototype findings](../../prototypes/scene-dsl/README.md).

Terms used here: a **scene** is a plain-data description of one shot's picture (shapes, text, pixel sprites,
colours, motion) written by the user's text model; it is never a program. The **renderer** is CamStudio's own
drawing code. A **parametric character** is a named, reusable character made of approved choices (body shape,
colours, outfit, face set, pose set) saved in series canon.

## Clarifications

### Session 2026-12-18

- Q: Who chooses a new character's traits? → A: The text model proposes values from the bounded choices (base character, proportions, palette, outfit, face set); the user approves them into canon. The model never draws a character freehand (R4 section 3).
- Q: What are the draw-time allowances? → A: 1 s per element, 5 s per scene frame, 90 s per shot's whole draw as a hard limit; exceeding any stops the work (prototype: one legal path took 30 s). Coordinator decision 2026-12-18: the per-shot hard limit is 90 s, not 30 s, because a 5 s shot is 150 frames and the measured per-frame base alone is 80-130 ms (R-03); the 60 s export time in SC-004 stays the typical-case target, not a hard cap.
- Q: Do validation repairs and critic revisions count as separate calls? → A: Yes. They share one cap: at most 2 follow-up calls after the first scene call, so 3 subscription calls per shot request; the user sees the count and approves before it starts (Constitution II). This replaces any "automatic repair" wording.
- Q: May a scene show words other than reviewed script text and facts? → A: Only fixed label words (for example "Price", "Pros", "Cons") from a bilingual label list, plus the exact product name; nothing else (001 claims rule).
- Q: Can a scene use the user's product photo? → A: Yes, as a picture element that points to an already admitted photo under 001 rights and illustrative rules; no background removal in v1.

### Owner decisions (resolved 2026-12-18)

- **OD-1 Character art**: Base character art is CamStudio's own original procedural work. Version 1 ships no third-party asset pack (no Kenney, no OpenGameArt).
- **OD-2 Call cap**: The default cap is 3 subscription calls per shot request (1 scene call plus at most 2 follow-ups), shown to the user before the run starts.
- **OD-3 Style gate**: A style ships only if live trials reach at least 80% valid on the first try and at least 95% valid after up to two follow-ups; otherwise that style is held back (hidden or disabled in the app) until it does.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Get a styled shot from a prompt, with no image model (Priority: P1)

A creator asks for a shot such as "pixel-art hero in a forest at dusk", "flat-cartoon chef in a kitchen" or
"headphone review card". The user's own text model writes a scene, CamStudio checks it, draws it, and the shot
appears in the cut with gentle camera motion, ready to preview and export in the existing 1080×1920 video.

**Why this priority**: This is the whole value: four visual styles with no image generator, no photos and no
cloud rendering. Prototype evidence: all three sample scenes were valid on the first try and drew in about
0.1 s per frame.

**Independent Test**: With a stored model reply (no live call), open a project, add a scene shot of each style,
preview it and export the cut. The exported video shows the styled picture for that shot's frames.

**Acceptance Scenarios**:

1. **Given** a cut plan and an approved text provider, **When** the user asks for a pixel, flat-cartoon, motion-graphics or product-review shot, **Then** one scene is produced, checked, drawn and shown as that shot, and the shot plays with its motion in preview and in the export.
2. **Given** a stored scene, **When** it is drawn twice on the same Mac, **Then** both pictures are identical pixel for pixel.
3. **Given** a product-review scene with a price and pros/cons, **When** the user switches between English and Vietnamese editions, **Then** the same picture shows each edition's reviewed text with all Vietnamese diacritics intact.

---

### User Story 2 - Unsafe or oversized scenes are refused, never run (Priority: P2)

A model reply may be wrong, huge, hostile or slow. CamStudio rejects anything outside the allowed vocabulary and
limits, says why in plain words, and keeps the last good picture.

**Why this priority**: Constitution rules say model output is data and nothing model-written executes. A single
legal-looking path of about 7,800 points took 30 s to draw in the prototype, so limits are a safety and
usability need, not polish.

**Independent Test**: Feed a set of bad replies (unknown element, extra field, web link, file path, too many
elements, too many points, a path that draws too slowly, non-numbers, off-canvas values, text over the limit).
Each is refused with a readable reason; the previous accepted shot is unchanged.

**Acceptance Scenarios**:

1. **Given** a reply containing an unknown element, an unknown field, a link, a file path or embedded code, **When** it is checked, **Then** it is refused with the offending item named and nothing is drawn.
2. **Given** a scene whose single element would take longer than its time allowance to draw, **When** it is drawn, **Then** drawing of that element stops at the allowance, the scene is marked failed, and the app stays responsive.
3. **Given** a refused or failed scene, **When** the user looks at the shot, **Then** the prior accepted picture (or the existing 001 product card, if none) is still used and the failure is shown, not hidden.

---

### User Story 3 - Improve a shot with a text critic loop (Priority: P3)

After a scene is drawn, CamStudio runs fixed quality checks (text fits and is readable, nothing off-canvas,
elements not stacked on each other) and may ask the user's text model for one or two revisions using those
findings as text. The user sees what changed and accepts or discards the result.

**Why this priority**: In the prototype a text-only review fixed 4 of 5 composition problems with no new faults.
It raises quality but the first draft already works, so it comes after the core shot.

**Independent Test**: Use a stored scene with known faults and a stored revision reply. The fixed checks list the
faults; the revision is applied as a new candidate; accept replaces the shot, discard keeps the old one.

**Acceptance Scenarios**:

1. **Given** a drawn scene with a text that overflows its card, **When** the fixed checks run, **Then** the finding names the text and the problem without any model call.
2. **Given** findings, **When** the user approves a revision, **Then** at most two revision calls are made, each shown before it runs, and the result is a candidate that is validated like a new scene.
3. **Given** a revision that is invalid, late or cancelled, **When** it returns, **Then** it never replaces the accepted shot.

---

### User Story 4 - Same character in episode two (Priority: P4)

A creator who made a host character in episode one starts episode two. The character looks the same: same body
shape, colours and outfit, with new poses and expressions chosen for the new shots.

**Why this priority**: It is what makes a series feel like one show, and it ties into 001's approved canon. It
needs one shipped base character to work, so it follows the core path.

**Independent Test**: Approve a character into canon in episode one, create episode two in the same package, and
draw a shot with a new pose and expression. Compare the character's fixed traits across both episodes.

**Acceptance Scenarios**:

1. **Given** an approved character in canon, **When** a scene in any episode uses it, **Then** it is drawn from the saved definition; a scene cannot alter body shape, colours or outfit.
2. **Given** a proposed new character or change to an existing one, **When** it is not yet approved, **Then** it stays a draft, earlier episodes do not change, and the user alone approves it.
3. **Given** a scene naming a pose, expression or character that does not exist in canon, **When** it is checked, **Then** it is refused with the missing name listed.

---

### User Story 5 - Change one shot, leave the rest (Priority: P5)

The user edits the prompt for shot 2 only. Only shot 2's scene is regenerated; other shots' accepted pictures
and exported pieces stay byte-identical, as in 001.

**Why this priority**: It keeps the 001 promise for the new kind of shot; it adds no new capability on its own.

**Independent Test**: Change one scene shot in a four-shot cut with stored replies; compare accepted media of the other shots before and after.

**Acceptance Scenarios**:

1. **Given** a four-shot cut with mixed shot kinds, **When** one scene shot is regenerated, **Then** the proposed scope shows only that shot and every other accepted artifact is unchanged.
2. **Given** an open package made by an app version that has no scene shots, **When** it is opened in this version, **Then** it opens and plays unchanged; and a package containing scene shots opened in an older version is refused without being modified.

### Edge Cases

- A scene that references an asset, character, pose or expression not available offline is refused naming the missing item; nothing is fetched from the internet.
- A reply that is almost valid (for example a code fence or extra sentence around the data) is either cleaned in a documented, deterministic way or refused; it is never partly drawn.
- Text that is too long for its slot is refused or shortened by a visible rule, never silently cut; Vietnamese and English strings are both checked.
- Scene text may only show reviewed script and product facts or the exact product name; free-form claims are refused (001 rule on claims).
- A shot with no valid scene after the allowed revisions falls back visibly to the existing product card; there is no silent substitute picture.
- Very small or very large values (zero-size shapes, huge blur, off-canvas coordinates) are refused or clamped by stated rules.
- Cancelling during a model call or a draw leaves the accepted cut unchanged; a late result from another window or an older head is dropped (001 rule).
- Colour contrast problems in a scene (for example text on a similar background) are reported by the fixed checks.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: CamStudio MUST add scene shots as a new kind of shot in the 001 cut plan, alongside photo motion and product card, with the shot's range, locking and revision rules unchanged.
- **FR-002**: The system MUST support four styles in v1: pixel art, flat cartoon, motion graphics and product-review layouts; each MUST have at least one stored reference scene used in acceptance.
- **FR-003**: A scene MUST be plain data in a closed vocabulary (shapes, curves, gradients, text, masks, pixel sprites with palettes, particle presets, effect presets, keyframes, character references). CamStudio MUST NOT run any model-authored code, script, shell command, or web content, and MUST NOT accept model-authored SVG or Lottie in v1.
- **FR-004**: Every scene MUST be checked before drawing: known version; only allowed elements and fields; finite, in-range numbers; colours from an allowed form; references only to installed assets and approved canon; text within length and source rules. A scene failing any check MUST NOT be drawn.
- **FR-005**: Limits MUST apply to whole scenes and to each element: maximum number of elements, points per path, points per scene, sprite size, particles and effects, and a draw-time allowance per element (1 s), per scene frame (5 s) and per shot (90 s hard limit; typical shots finish well inside the SC-004 target). Exceeding a limit MUST stop the work and report which limit was hit. Initial values are in Assumptions and are to be tuned with measurements.
- **FR-006**: Drawing MUST run off the main interaction path, be cancellable, and end at the time allowances; the app MUST stay responsive while a scene draws.
- **FR-007**: Drawing MUST be deterministic: the same scene on the same Mac gives the same pixels, including seeded particles and effects.
- **FR-008**: Scenes MUST support keyframed motion: per-element property changes over the shot's time with easing, a shot camera (zoom and shift), and depth-based parallax between layers. Motion is defined relative to shot length so it survives frame-rate and length changes.
- **FR-009**: Scenes MUST support a pixel style that draws at a low resolution and scales up without smoothing, and a flat style with solid shapes and optional outlines.
- **FR-010**: Scene text MUST draw from the shot's edition text, the exact product name, or fixed bilingual label words (such as Price, Pros, Cons), so one scene serves both language editions and no other copy appears; both editions MUST be checked for fit and diacritics.
- **FR-011**: The user's text model MUST be called only through the 001 provider rules: enabled route, user-started and user-approved call, qualified CLI version, no silent spending. Each scene generation, validation repair and critic revision is a separate call counted against one cap of 3 calls per shot request (1 scene call plus at most 2 follow-ups); the app MUST show the cap and the data sent before generating ("up to 3 calls per shot"), and one user approval covers exactly that shown, capped batch; calls beyond the shown cap, on another route or vendor, or with new data attached need a new approval; cancel stays available at any time (Constitution 2.1.0 II(b), owner decision 2026-12-18).
- **FR-012**: Fixed checks (text fit, contrast of at least 4.5:1 over the measured backdrop, safe margins at least 6% of canvas, off-canvas items, heavy overlap of a text box by a non-background node above 25% of its area, empty shot) MUST run without a model and produce readable findings. Thresholds are initial and tuned in T050 with recorded evidence.
- **FR-013**: The critic loop MUST be text-only: findings and scene data go to the text model; no image input in v1. It MUST allow at most two revision calls per shot per user request (shared with validation repairs, see FR-011), show the result as a candidate, and commit nothing until the user accepts and it validates.
- **FR-014**: Invalid, failed, cancelled, late or stale results MUST NOT replace the last good accepted picture; a failure MUST show a distinct reason and a recovery path.
- **FR-015**: A parametric character MUST be defined from approved choices (shipped base character, proportions within bounds, palette slots, outfit slots, face set, available poses and expressions) and saved in series canon; the user alone approves creating or changing it; earlier episodes keep their approved version.
- **FR-016**: Scenes MUST refer to a character by name with a pose, expression and position only; a scene MUST NOT override its fixed traits.
- **FR-017**: CamStudio MUST ship at least one original base character, with poses and expressions, whose art and license are fully ours, and record the provenance of every shipped asset. Version 1 MUST NOT ship any third-party asset pack (OD-1); a later pack needs a new owner decision and a recorded source, version and license.
- **FR-018**: Regenerating a scene shot MUST follow 001 scoped-edit rules: show the proposed scope and preserve all unaffected accepted artifacts byte for byte.
- **FR-019**: A package MUST keep each accepted scene, its character definitions and its validation result as part of the portable `.camstudio` project; scenes MUST reopen with no machine-specific paths and no network.
- **FR-020**: Packages without scene shots MUST open and export as before; packages with scene shots MUST be refused unmodified by versions that cannot read them.
- **FR-021**: The shot preview MUST show the scene picture and motion in the document window, with an accessible text description of the shot, English and Vietnamese UI text, and keyboard-reachable actions for accept, discard and regenerate.
- **FR-022**: A scene MAY place an already admitted product photo as a picture element under 001 rights and illustrative rules; it MUST NOT fetch or generate pictures. Background removal is not provided in v1.
- **FR-023**: Out of scope for this feature: anime style, 3D scenes, image-input critic, model-authored SVG/Lottie, user-supplied scene files, local image/video models, and free-form character design beyond bounded choices.

### Key Entities

- **Scene**: Versioned plain data describing one shot's picture and motion; has a style, a palette, elements and optional character references.
- **Scene shot**: A shot in the cut plan whose picture is a scene; keeps the shot's range, locks and accepted-media identity.
- **Parametric character**: Named reusable character in series canon with fixed traits and a set of allowed poses and expressions, plus approval history.
- **Asset pack**: Shipped or approved art (sprites, props) with source, version and license record.
- **Validation report**: Result of checking a scene: pass or the list of reasons, plus which limit was hit.
- **Critic finding and candidate**: A fixed-check result or text-model suggestion, and the revised scene held until accepted.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: For each of the four styles, a stored reference scene produces a shot that plays in preview and in an exported 1080×1920 video, and a reviewer judges each as usable for a review video without edits in at least 3 of 4 styles (judged by the owner on first reference set).
- **SC-002**: With stored replies, 100% of the refusal cases in the bad-reply set (at least 20 cases covering unknown fields, links, paths, code, over-limit counts, slow elements, bad numbers, long text) are refused with a readable reason, 0 draw anything, and the previous accepted shot is unchanged after each.
- **SC-003**: No scene can take the app out of responsiveness: while any bad-reply case draws, the window keeps responding, and the draw ends within the per-scene frame allowance plus 1 s.
- **SC-004**: A typical scene frame (up to 200 elements) draws in under 0.5 s on an Apple Silicon Mac, and a 5 s shot typically exports in under 60 s (a target to measure and report, not a hard cap; the hard per-shot draw limit is 90 s, FR-005); measured values are recorded per style.
- **SC-005**: Drawing the same stored scene 10 times gives 10 identical pictures.
- **SC-006**: In live text-model trials of 20 committed prompts per style (tasks T071-T072), the share of replies valid on the first try and after up to two follow-up calls (repairs or critic revisions) is reported; the gate is at least 16 of 20 (80%) first-try and at least 19 of 20 (95%) after the follow-ups (OD-3). A reply counts as valid when it passes all checks and draws within the time allowances. A style that misses the gate is reported and held back from users, not shipped.
- **SC-007**: After the text critic loop on a stored faulty scene, all fixed-check findings the revision targets are gone, and no new findings appear in at least 4 of 5 trial scenes.
- **SC-008**: A character approved in episode one looks identical in its fixed traits in episode two, in at least 3 different poses and 3 expressions, and rejecting a proposed change leaves episode one and canon unchanged.
- **SC-009**: Changing one shot of a four-shot cut leaves every other accepted media file byte-identical; cancelled, failed and late scene results never replace the accepted cut.
- **SC-010**: Zero model calls without user approval across the generation, repair and critic cases; each shown call count matches the calls made.
- **SC-011**: English and Vietnamese UI for scene preview, findings, failures and approval are complete; both language editions of a product-review scene show correct text with all diacritics; the primary flow works with keyboard and VoiceOver in Light and Dark.

## Assumptions

- Feature 001 is in place: cut plan, shots, series canon, provider rules, scoped edits and package format.
- The user's text model (`claude` or `codex`) is already qualified for text; no new provider route is added.
- Initial limits (tuned later with measurements): 400 elements per scene; 256 path commands per path; 8,000 points per scene; sprite grids up to 128×128; 2,000 particles; 6 effects; 140 characters per text; draw allowances as in FR-005.
- Scenes use the project's fixed 1080×1920 portrait frame; the model never sets output size.
- At least one shipped base character is our own original art; extra characters and styles can follow.
- Only reviewed script text and product facts may appear in scene text; this reuses 001's no-free-form-claims rule.
- Styles are released one by one: the app offers only styles whose recorded trial evidence meets OD-3.
- Anime, 3D and realistic people are not reachable here; the user's photos, Codex stills and later local models cover that (Decision 2).
- The prototype numbers (draw times, first-try validity) come from one run of three prompts and are a hint, not proof.
