# CamStudio Constitution

## Core Principles

### I. Native macOS, with CamKit as the Standard

Current Apple platform behavior and the Apple HIG come first. CamStudio MUST be a regular Dock
and document app with native windows, active-document commands, Settings, and accessible input.
CamKit defines shared Cam behavior and controls. Add shared gaps to CamKit first; do not copy a
sibling app or bypass a checker. UI strings MUST be complete in English and Vietnamese, including
errors and accessibility labels. Interface language is independent of narration and caption language.

### II. User-Owned Providers, Bounded Effects, No Silent Spending

CamStudio MUST use only the user's already-installed, signed-in, unmodified vendor CLIs
(`claude`, `codex`, `opencode`) for subscription calls, as that user on that Mac. Show the terms
notice with vendor links on first run and in Settings > Providers. A call is allowed only when:
(a) the user has read the notice and enabled that route in Settings > Providers; (b) the user
started the action and explicitly approved the operation, its shown capped batch of calls and any data sent; and (c) runtime safety
qualification passes for that installed CLI version. Vendor written permission is not a gate;
detection proves neither authorization nor entitlement. Keep subscription-only behavior and no
silent spending: no token extraction, account sharing, credential proxy, API-key fallback, paid
fallback, or silent charges. If subscription-only use or isolation cannot be established, block
the call.

Runtime safety qualification MUST verify an absolute executable path, prompt delivery over stdin,
fixed arguments, no model tools, web or shell access, a fresh private scratch directory, a minimal
environment, schema-validated output, cancellation and owned-process cleanup, and no API-key or
paid fallback. Codex stills may enable only their built-in image tool and need separate
qualification. Deny project/home access by model tools, external integrations, hooks, and inherited
API credentials. A working directory or a CLI flag alone is not proof of isolation. Bound time,
concurrency and input/output; drain streams separately, cancel and reap owned work, and never
retry an uncertain billable outcome automatically. Require terminal success and schema plus domain
validation before accepting outputs. Model output is data, never executable code.

The three-part provider call gate and runtime qualification apply to all provider calls initiated by
CamStudio, including its one-click workflow. CamStudio MAY also ship a local deterministic CLI and an
opt-in skill for an agent the user starts and controls separately. That CLI, the skill installer and
the app's agent-facing bridge MUST NOT launch, configure, authenticate, proxy or schedule agents or
vendor CLIs, contact vendors or handle provider credentials. They MUST NOT execute model-authored text.
The trust boundary is bounded, strictly validated local input. Before sharing project context, the
skill MUST disclose that the user's agent can send it to its vendor and use the user's plan quota.
CamStudio does not qualify, meter or sandbox that external agent. A skill instruction or an agent's
consent prompt is not CamStudio authorization.

### III. Rights-Clean Media and Honest Exports

Each shipped or downloaded dependency, model, voice, and asset MUST have exact-version provenance
and rights for distribution and intended output use. Check code, model weights, preset consent and
assets separately. Do not copy restricted reference implementations or accept unknown rights for
export. System Voices are for private personal previews only and MUST NOT enter exports; do not
use Personal Voice or OS Live Captions as product media. An unavailable provider or asset MUST
produce a clear, no-spend recovery path, never a silent substitute. The user installs no media
runtime by hand. Optional app-managed downloads require affirmative consent, verified pinned
artifacts, and atomic activation; no downloaded scripts run as part of installation or rendering.

### IV. Portable Projects, Approved Canon, Scoped Regeneration

A `.camstudio` package MUST own its accepted project data, portable media, series canon, and
revision history, not depend on a provider chat or machine-local paths. Keep credentials, raw
provider traces and rebuildable caches out of it. The user alone approves canon changes. Older
episodes remain intact, and later episodes use the approved facts, assets and revisions. Prompt
edits MUST preserve unaffected accepted artifacts, show the proposed scope, and commit only
validated current results as a new revision. Cancelled, failed or late results never replace the
last good revision. Protect existing documents against corrupt or unsupported packages, interrupted
saves, and stale work across windows.

Any CLI-requested package mutation MUST require explicit, short-lived, single-use user approval in the
open matching document, bound to the exact operation, inputs, scope and current saved state. Publish
atomically through the shared package validation and history checks; rejected, stale or cancelled work
MUST NOT overwrite accepted data. An open document MUST reconcile valid external publications when
clean and idle; it MUST preserve unsaved edits and let active render/export work finish, showing a
conflict rather than overwriting or discarding local state. An unconfirmed publication MUST NOT trigger
a silent retry.

### V. Testable Claims and Evidence

Every feature MUST define verifiable success and failure cases. Prove document round-trips,
scoped edits, cancellation, provider guards, media rights boundaries, and export properties with
local fixtures before any live qualification. Synthetic evidence does not prove vendor entitlement,
voice quality, signed release behavior, or native UX. Before release, record real Mac export and
resource measurements, EN/VI quality checks, and native UI results for both appearances and
languages, keyboard, accessibility and supported window states. Mark anything unverified as such.

For agent-facing commands, qualify the machine contract, refusal paths, single-use approval,
concurrent writes, interrupted publication and reload with local fixtures before any live trial.
Report native UX and signed helper verification separately. Offline fixtures do not qualify an agent,
establish vendor entitlement, or prove external-agent quality or usage limits.

## Platform and Release

CamStudio MUST use the exact CamKit release that supports document apps, with a committed lockfile,
and pass its source and app checks in build and release. Use current SDK behavior on supported
Apple Silicon Macs. Follow the CamKit release contract: check GitHub at most daily by default,
keep user opt-out, and require consent before download or install. Verify digest, signature,
original signer leaf, app identity and newer tag-matching version. Block replacement while a
save, render or recovery is active; preserve a manual rollback. Do not claim notarization for a
project certificate build.

## Quality Gates

Keep design small and separate provider, media, document and revision ownership. Record decisions,
contract changes, test results and known limits in the feature artifacts. Review source isolation,
rights and billing gates independently of successful output. Release qualification MUST use the
actual pinned build and approved routes; drafts and tests grant no live account, spend, or
publication permission.

## Governance

This constitution governs specifications, plans, tasks, changes and release reviews. Resolve
conflicts in the artifacts, or seek an explicit owner-approved amendment; do not waive a rule
in a feature. Each amendment documents its rationale, affected artifacts, and any transition or
compatibility work. Use semantic versions: major for incompatible removals or changes, minor for
new or expanded rules, patch for non-semantic corrections. Review compliance before implementation
and before release. [Owner decisions](../../docs/research/DECISIONS.md) control product scope where
research recommendations differ; they do not substitute for runtime safety evidence, and vendor
written permission is not a gate.

**Amendment 2.0.0 (owner decision 2026-12-17)**: Replaced the vendor permission gate with the
three-part gate: (a) read the terms notice and enable the route in Settings > Providers, (b) start
the action with explicit per-operation consent, and (c) pass runtime safety qualification for that
installed CLI version. Prior detection or permission records cannot enable a route. Built-in
qualification records apply only to verified CLI versions; a different installed version or binary
needs a user-approved local self-qualification before creative work. Existing subscription-only,
no-token-extraction, no-proxy, no-silent-spending and isolation rules remain in force.

**Amendment 2.1.0 (owner decision 2026-12-18)**: Clarified principle II(b). One operation may be a shown,
capped batch of provider calls approved by one user action: the app shows "up N calls (cap per operation)"
before generating, and one click approves exactly that bounded batch. Cancel stays available at any time.
Calls beyond the shown cap, calls on another route or vendor, and calls carrying new data each need a new
approval. Single-call operations (for example 001's one text call) are a batch of one and need no change.
Scene generation uses a cap of 3 calls per shot request (feature 002, OD-2).

**Amendment 2.2.0 (owner decision 2026-12-19)**: Added rules to Principles II, IV and V for a local CLI
and opt-in skill alongside one-click generation, as scoped by owner decisions 7–10. This minor
amendment clarifies who owns provider effects and requires exact in-app authorization, safe package
publication and reconciliation, and separate offline, native and signed-helper evidence. It governs
[feature 003's contracts, notice and qualification](../../specs/003-agent-cli-scenes/plan.md); existing
provider and style-release gates remain in force. No package migration or provider re-qualification
is implied. Later live trials, export support and style-policy changes require separate approval.

**Version**: 2.2.0 | **Ratified**: 2026-12-17 | **Last Amended**: 2026-12-19
