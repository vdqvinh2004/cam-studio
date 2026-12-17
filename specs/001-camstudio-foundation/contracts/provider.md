# Provider boundary contract

## Interface and lifecycle

`StudioCore` owns shared typed values and semantic validation. `StudioProviders` exposes detection,
route qualification/status and bounded asynchronous attempts. The app alone builds a request from
current project facts and records affirmative operation consent. Media and providers do not import
each other. Test doubles enter at the app composition boundary in tests only.

| Operation | Contract |
|---|---|
| Detect | List named `claude`, `codex`, `opencode` installations from verified installer-owned locations or explicit user choice. Resolve absolute path, owner/provenance, file identity, architecture and compatible version. No account, model, inventory or token queries during detection. If local version probing cannot run safely and offline, show detected only. |
| Qualify | Record separate terms evidence, tool-denial, supported stdin flow, exact binary/runtime, account mode, and subscription-only no-extra-spend evidence for each capability. Re-evaluate identity and usable authorization at launch; unknown is blocked. Vendor login is done outside CamStudio and is not an auth transfer. |
| Plan | Takes attempt and base revision IDs, bounded typed request for one plan or edit intent, schema and deadline. Prompt via stdin only; no attachments in this slice's text route. Receive progress and precisely one terminal outcome. Output is an untrusted typed candidate; StudioCore validates IDs, facts, bounds, scope and expected base. |
| Still | Codex built-in `$imagegen` only. Separate capability/consent even if Codex text is ready. Authorize only the selected references, copied to scratch; allow only the image tool and intended vetted result ingress. Validate native terminal success and a single regular decoded PNG from the approved output location. Reject missing/extra/unexpected objects, symlinks, invalid dimensions or unknown output rights. Never traverse CLI home for incidental results. |
| Cancel | Revoke commit authority first. Cancel and drain/reap only the exact owned job/children, not vendor shared services. If termination/completion cannot be verified, mark unknown. Keep the app's live admission closed while an owned job may remain active, including across relaunch; do not automatically reissue it. |

## Launch, parse and fail closed

No shell, login-shell lookup, arbitrary argv, inherited API credentials, model-selected tools or paths,
or reused scratch. Use app-owned private temp directories, minimal environment and fixed adapter
args. Vendor auth context does not give model tools home, Settings or project access. Turn off
config/hooks/plugins/MCP/tools that are not explicitly permitted; all enabled modes need evidence
that unmanaged configuration cannot widen that allowance. No broad read-only permission as a
replacement for a verified allowlist. If safe output handoff, process ownership or permissions cannot
be proven for an installed variant, retain only detection and a reason.

Bounds: one live cloud attempt app-wide; the shared data model bounds brief size. Limit stdin to
64 KiB, stdout to 2 MiB (max 128 KiB per UTF-8 record), retained redacted stderr summary to 16 KiB.
Drain streams separately through shutdown without dumping them. Initial absolute deadline: 120 s
planning / 300 s still generation from admission; expire and cancel on deadline. Model-authored code
or rich executable markup is never run. A process exit of zero, progress, or prose is not success:
require the expected terminal provider event, schema, and domain validation. Strictly reject
truncated, malformed, over-limit or conflicting records. Validate candidate media without execution.

Terminal reasons include unsupported, sign-in needed, not cleared, denied, quota blocked, refusal,
provider unavailable, malformed/schema invalid, timeout, cancelled and unknown completion. Deadline
or lost response may be uncertain; keep saved work, emit a bounded outcome, and only allow a new
explicit operation after safe ownership reconciliation and renewed consent. Before spawn, durably
close live admission in app-local storage. Restore the closed state on relaunch; use bounded owned-job
identity and terminal/cleanup evidence, never a process name or a user's unrelated CLI activity, to
reconcile it. Missing, corrupt or ambiguous evidence after admission leaves live use unavailable;
show that reason without triggering a new billable call. A pre-spawn failure may reopen admission
only when no child could have started. Use no session replay, account rotation, automatic retries,
billing fallback or background provider work. Do not store prompts, raw transcripts, secrets or vendor
credential state in logs or the admission record. Production remains disabled for any route whose
terms, tool isolation, ability to avoid paid extras, or capability is unverified.
