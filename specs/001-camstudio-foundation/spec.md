# Feature Specification: CamStudio Foundation

**Feature Branch**: `main` (first feature, no branch hook)

**Created**: 2026-12-17

**Status**: Draft for implementation

**Input**: [Owner decisions, especially the first vertical slice](../../docs/research/DECISIONS.md#owner-decisions-after-research-2026-12-17), plus the CamStudio document app, Providers settings, and default-on updates.

## Clarifications

### Session 2026-12-17

- Q: Does “bilingual” mean one mixed soundtrack or two editions? → A: Two narration and caption editions of the same cut, one language per export (R2 and R3).
- Q: Must image generation work to make the review? → A: No. Codex is the only AI stills route; use explicitly chosen photo/native graphics when it is unavailable (Decisions 1–2 and R1).
- Q: Does detecting a signed-in CLI make it safe to generate? → A: No. The user reads the vendor terms notice, enables the route in Providers and confirms each call. Each version and capability needs runtime safety qualification and subscription-only use; vendor written permission is not a gate (owner decision 2026-12-17).
- Q: Does saving an episode make its new facts canon? → A: No. Canon approval is separate from saving a draft; episode one stays unchanged (Decision 6 and R3).

## User Scenarios & Testing

### User Story 1 - Make a bilingual product review from a prompt (Priority: P1)

A creator enters a product-review prompt, optionally adds photos they have rights to use, and reviews
and exports a 30-second vertical cut in English and Vietnamese. CamStudio plans the cut, animates
photos or native graphics, and adds narration, music, effects and timed captions. The creator works
in a normal Mac document and can save, close and reopen it.

**Why this priority**: A real, portable video is the smallest complete CamStudio result.

**Independent Test**: Create a project from an original product brief and cleared bilingual media;
save and reopen it, export both language editions, and play them back outside CamStudio.

**Acceptance Scenarios**:

1. **Given** a brief and an available authorized planning route, **When** the creator selects
   Generate and confirms what may leave the Mac, **Then** CamStudio shows progress and provides
   a preview of the product review with the requested narration and captions.
2. **Given** a valid plan and no usable Codex still-image route, **When** the creator chooses native
   visuals, **Then** existing photos and native graphics suffice without any image-service call.
3. **Given** a saved cut and cleared narration in both languages, **When** the creator reopens it
   offline and exports both editions, **Then** both videos play at the promised size and duration
   with matching caption files, without contacting a provider.
4. **Given** missing or preview-only narration, **When** the creator tries to export that edition,
   **Then** export is blocked with a reason and an option to supply eligible narration.

### User Story 2 - Change only the requested part (Priority: P2)

A creator asks to darken scene 3 or change the narrator. They review what will change before
regenerating. Other shots and media stay as they were, even when a job fails or is cancelled.

**Why this priority**: Prompt edits must save time and preserve approved creative work.

**Independent Test**: Open a saved review fixture, apply each edit, compare the retained media, undo
and redo, then cancel a new edit and reopen the saved revision.

**Acceptance Scenarios**:

1. **Given** an approved cut, **When** the creator accepts “darken scene 3”, **Then** only scene 3's
   visual treatment and its dependent preview and export change; narration and other shots remain.
2. **Given** an approved cut and a second cleared voice, **When** the creator accepts “change the
   narrator”, **Then** affected narration, caption timing and mix update without replacing visuals.
3. **Given** a change in progress, **When** it fails, is cancelled, or a newer change is saved first,
   **Then** the last good revision remains current, and the creator can resume only from accepted work.

### User Story 3 - Make episode two with the same canon (Priority: P3)

A creator approves the product identity, palette and narrator for a series. After moving or reopening
its document, they start episode two with those choices intact and decide whether to accept any new facts.

**Why this priority**: A series needs portable continuity, not memory tied to a chat or account.

**Independent Test**: Move a saved episode-one package with approved canon, create episode two in it,
then reject a conflicting fact and inspect both episodes.

**Acceptance Scenarios**:

1. **Given** approved product facts, a visual reference, palette, and narrator, **When** the creator
   starts episode two in a moved package, **Then** the new cut reuses those approved choices.
2. **Given** a contradictory proposal, **When** the creator rejects it or saves the draft without
   approval, **Then** the approved canon and episode one remain unchanged.

### User Story 4 - Know what is connected and stay up to date (Priority: P4)

A creator opens CamStudio, learns how their own providers are used, checks what is installed, switches
between English and Vietnamese, and controls update checks in native Settings.

**Why this priority**: Separate setup and status from creative work. Never surprise the user with a
provider call, charge, or restart.

**Independent Test**: Use a fresh profile and offline provider/update fixtures. Inspect first-run and
Settings in both languages; switch update checks off, relaunch, and exercise a blocked install.

**Acceptance Scenarios**:

1. **Given** no providers or mixed installed versions, **When** the creator opens Providers, **Then**
   they see status and terms links for Claude Code (`claude`), Codex (`codex`) and OpenCode (`opencode`),
   without signing them in or querying a model.
2. **Given** a fresh profile, **When** CamStudio checks for updates, **Then** checks default to on and
   run at most daily automatically; disabling checks persists after relaunch.
3. **Given** a newer compatible release, **When** the creator declines it, verification fails or
   a save, render or recovery is active, **Then** CamStudio does not replace the app. Only an
   explicit confirmation permits download and restart after verification.

### Edge Cases

- Missing, unsupported, unapproved or out-of-quota providers show distinct recovery advice; no
  silent account, provider, plan, or payment change. An uncertain result is not retried automatically.
- If a photo or other asset cannot be opened or its rights are unknown, CamStudio names the issue
  and leaves the prior accepted cut intact. A mockup must not masquerade as the real product.
- A malformed or newer package must not be overwritten. An interrupted save or export must not
  replace the last good file with a partial file. A stale result from another window cannot win.
- If narration cannot fit the cut without compromising intelligibility or locked material, show
  the conflict for review instead of silently dropping or replacing content.
- A conflicting canon proposal requires a decision; unresolved or rejected proposals stay drafts.

## Requirements

### Functional Requirements

- **FR-001**: CamStudio MUST provide a regular Mac document app: New, Open, Save, Close, Undo and
  Redo, export for the active project, native Settings, and accessible keyboard and VoiceOver controls.
- **FR-002**: The app MUST turn a single product brief, with or without authorized product photos,
  into a previewable 3–5-shot, 30-second vertical review. Product claims must come from supplied or
  approved facts; preserve the product and labels in supplied media and identify illustrative imagery.
- **FR-003**: The app MUST support photo motion and native layouts/graphics without image generation,
  and offer Codex as the only AI still-image source where enabled. If unavailable, explain the limit
  and offer photo/native visuals; do not switch modes or upload references without consent.
- **FR-004**: The app MUST offer English and Vietnamese narration and caption editions of the same
  cut. Support rights-cleared recordings and the optional app-managed VieNeu-TTS v3 Turbo preset
  engine after qualification. Show pack size and terms before download. System Voices are private
  preview only; block export if narration is missing or has ineligible rights.
- **FR-005**: The app MUST add locally rendered music from a bounded score and vetted sound effects,
  lower accompaniment beneath dialogue, and verify final loudness against the slice's EBU R128 target.
- **FR-006**: The app MUST export a playable 1080×1920 MP4 for the chosen language with an accompanying
  matching timed SRT file. Caption text retains Vietnamese diacritics. A failed or cancelled export
  leaves prior exports intact and no new completed export. Rendering a saved cut needs no internet.
- **FR-007**: The app MUST save a portable `.camstudio` package with accepted revisions, copied media
  and rights records, and approved canon. It MUST reopen after moving without original media paths or
  provider history. Credentials and raw provider traces never travel with the project.
- **FR-008**: The app MUST preview a prompt edit's intended changes, preserved material and any remote
  work before applying it. Regenerate only affected artifacts and their dependents, retain undo/redo,
  and reject failed, cancelled or stale results without replacing accepted work.
- **FR-009**: The app MUST start episode two in the same package using the approved facts, visual
  references, palette and narrator. New or conflicting facts require separate user approval before
  becoming canon. Approval or rejection does not rewrite an earlier published episode.
- **FR-010**: The app MUST detect the three existing CLIs without installing them, advertising mere
  presence as usability, or asking for credentials. Show the notice and vendor terms links on first
  run and in Providers. Sign-in happens through the respective vendor CLI outside CamStudio.
- **FR-011**: The app MUST use the user's own installed, signed-in, unmodified CLI. A call is allowed
  only when: (a) the user has read the vendor terms notice and enabled that route in Settings >
  Providers; (b) the user started the action and explicitly approved the provider, prompt,
  attachments and quota implications; and (c) runtime safety qualification passes for that installed
  CLI version. Qualification checks an absolute executable path, stdin prompt, fixed argv, no model
  tools, web or shell access, a fresh scratch directory, a minimal environment, schema-validated
  output, cancellation, and no API-key or paid fallback. Verified versions may use built-in
  qualification records. A different installed version or binary requires a user-consented local
  self-qualification: a tiny no-tools structured-output probe over stdin that checks terminal
  success, schema decode and absence of tool/web events, recorded per vendor and version in app
  storage. Keep detection free of account queries. Codex stills may use only the built-in image
  tool and need separate qualification. Vendor written permission is not a gate. Block unsafe or
  unverifiable subscription use; never send unapproved media, use paid extra usage or API fallback,
  or silently switch routes.
- **FR-012**: The app MUST show progress, offer cancellation, and report missing setup, exhausted
  quota, provider refusal, invalid output, timeout or unknown completion distinctly. Failed, late or
  uncertain results cannot advance the saved project; resuming uses accepted checkpoints only.
- **FR-013**: Update checks MUST default to on, run at most daily automatically, and honor persisted
  opt-out. Checks retrieve release information only. Download and install require confirmation;
  verify integrity and identity, name failures, defer replacement during save, render or recovery,
  and preserve the prior app for manual rollback.
- **FR-014**: English and Vietnamese UI MUST be complete, including status, errors and accessibility
  labels, independent of output language. State must not rely on color alone. Verify both languages
  and appearances, focus, keyboard, VoiceOver, resizing and system accessibility choices.
- **FR-015**: The app MUST fail without modifying the original on unsafe, corrupted or unsupported
  packages and prevent overlapping saves or jobs from displacing a newer accepted revision.
- **FR-016**: Release evidence MUST include local fixture tests, real Mac measurements per stage, and
  EN/VI playback and intelligibility review. Do not represent fixture provider success, installs,
  optional engine or media-route tests as live authorization or release validation.

### Key Entities

- **Series project and revisions**: Portable package, accepted head and immutable accepted history.
- **Episode and cut**: Product brief, script, shots, timeline, narration, mix and language editions.
- **Canon fact and reference**: Approved facts, product/look, palette and narrator choices with history.
- **Media asset**: A copied or produced file with identity, provenance, clearance and use limits.
- **Edit and generation attempt**: Requested scope, preserved work, approval and bounded job outcome.
- **Provider route and preferences**: Local CLI detection and qualified capability, terms, language and update choices.

## Success Criteria

### Measurable Outcomes

- **SC-001**: One prompt produces two language editions of one 3–5-shot cut; both videos play outside
  the app at 1080×1920 and 30 seconds ± one output frame. Both caption files match the approved
  language text, contain no out-of-bounds cues and retain all Vietnamese diacritics.
- **SC-002**: English and Vietnamese listeners each check the matching edition and can repeat the
  product name and two verified facts without reading captions. Dialogue is audible over music, and
  each final file measures −23 LUFS integrated (±0.5 LU) and at most −1 dBTP.
- **SC-003**: For each of the two reference edits, every unaffected accepted media file stays
  byte-identical. Cancellation and late work never replace the accepted cut; undo and redo restore
  the expected revisions after save.
- **SC-004**: A moved project opens offline with all accepted media. Episode two reuses the approved
  identity, reference, palette and narrator, and rejecting one conflict changes neither canon nor
  episode one. Invalid/newer files remain unchanged.
- **SC-005**: Across missing CLI, unapproved route, disallowed upload, blocked billing, exhausted
  quota, cancellation and unknown outcome cases, there are zero unapproved calls or paid fallbacks.
  Each of the three CLI entries shows the corresponding terms link and honest status.
- **SC-006**: A fresh profile checks for updates at most once in an automatic 24-hour window; opt-out
  persists across relaunch. No declined, invalid or busy update replaces the app. A confirmed valid
  update in an isolated release test retains a prior copy for rollback.
- **SC-007**: Complete the primary journey and Settings in the four English/Vietnamese × Light/Dark
  combinations. Verify keyboard and VoiceOver operation, active-window targeting and no loss of
  controls at supported sizes. Record which accessibility choices were exercised and any gaps.
- **SC-008**: Record cold and warm stage time, export speed, peak memory and disk use on an Apple
  Silicon Mac for the full fixture. Record one separately authorized live text-planning proof before
  claiming live prompt generation. Stills and preset voice claims each need separate route evidence.

## Assumptions

- Target user: a solo creator working on a Mac, not a collaborator or account administrator.
- The first slice is portrait HD only. Landscape, square and UHD remain v1 targets outside feature
  001. General-purpose film generation, arbitrary styles, local image/video/text models, BYOK,
  voice cloning and manual timeline editing are out of scope here.
- Same visual cut; choose one narration language per export and receive its matching captions. Use
  approved recordings for the offline proof or when the optional voice engine is not available.
- A local test fixture can stand in for authorized planning in acceptance runs. It is not a user
  provider and does not satisfy live qualification. The user's unmodified CLI is the only live route
  in scope. A route stays off until the user opts in and the exact installed runtime is qualified.
- The app uses the shared CamKit document-app standard, not a menu-bar utility workaround.
  Built-in macOS menu labels follow the system language; app-owned labels follow app language.
