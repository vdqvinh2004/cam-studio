# Contract: app confirmation for `scene accept`

## Trust boundary

Only the already-open matching CamStudio document can authorize and apply a request. Starting the CLI, approving in chat or shell, possessing a save token, or submitting a PNG is not approval. The CLI never opens/focuses the app or writes a package. The broker uses the same in-app scene acceptance, undo and normal document save as the provider path. Do not publish a separate disk snapshot or reload the open document. The result confirms app application, not a durable save.

Use a local same-login Unix-domain connection in an app-owned private runtime directory; verify endpoint ownership and macOS peer credentials, not caller-supplied identity. No TCP, privileged helper, launch-on-demand, token file or automatic reconnect. A local process may ask for review, not authorize it. This is not a sandbox for arbitrary same-user app/desktop control or package editors. Ambiguous brokers or open document matches fail closed.

## Messages and lifecycle

`camstudio.accept.v1`: length-prefixed UTF-8 JSON objects (unsigned 32-bit big-endian length, max **192 KiB**), closed keys, no duplicates. Common fields: `protocol`, `type`, `requestID` (UUID). Exactly one request per connection; no pipelining. Terminal `result` carries the [CLI envelope](cli.md) under `envelope`; internal messages are never printed.

1. **`request` — CLI to app.** Fields: `operation:"sceneAccept"`, physical absolute `packagePath`, `projectID`, `episodeID`, `shotID`, `baseRevisionID`, `saveToken`, `sceneDigest`, `sceneBase64` (standard base64 of Core canonical SceneV1). Broker independently resolves the document and saved target, verifies the base against the open model and disk witness, and recomputes canonical bytes, digest and validation. Reject closed, ambiguous, dirty, unsaved, stale, unsupported or busy documents. Keep one request per open package; don't switch episode/window or queue competing sheets.
2. **Native review (no wire message).** Show exact target, one-shot scope, findings and an app-rendered preview from the immutable candidate and pinned inputs (time `0.5`, named available edition). Do not trust a CLI PNG. **Approve Once** or **Decline**; Escape/dismiss declines. Identical scene uses no-op wording and keeps the current picture. Bound review, including preview preparation, to **120 s**.
3. **`grant` — app to CLI.** Only native approval issues a random 256-bit opaque `token` (unpadded base64url). Bind it to that connection/request, exact operation and canonical bytes/digest, physical package/project identity, episode/shot, saved head and token, and the open document session/edit generation. Volatile memory only: no argv, environment, stdout/stderr, clipboard, logs, or disk.
4. **`redeem` — CLI to app.** Echo the exact token with the matching common fields on the same connection within **15 s** (monotonic). Atomically check and consume before starting existing app scene acceptance. Refuse replay, altered or mismatched redemption. Cancellation, failure, no-op and lost replies never refund it.
5. **`result` — app to CLI.** Reuse the normal scoped scene render and `StudioDocument.accept` path. Immediately before applying, recheck saved witness, identity, request liveness, open document generation and dirty/busy admission; ignore only this operation's own rendering state. An identical scene checks the same base before returning `noChange`. Bound redemption-to-application to **120 s**, including render. Return `applied` only after the new head is visible in the open document. No separate package save, reload or save receipt; the app's normal native save/autosave and Undo/Redo own persistence and user feedback.

Lifecycle: `pending → granted → consumed → terminal`. Before apply, observe disconnect, close, cancellation, expiry and invalidation; order the final live check and actual synchronous document application together with revocation, local edits and busy-work admission on the document's interaction path. No disk write, expensive work or suspension inside that application boundary. A close/change observed first prevents apply. After apply, do not revoke the accepted revision or claim it rolled back. If the terminal reply cannot be confirmed after redemption transmission, the CLI reports `acceptanceUnconfirmed`. Inspect the open document; a saved context alone cannot tell whether an unsaved application occurred. Do not retry automatically.

| Condition | CLI result |
|---|---|
| No compatible reachable broker | `appUnavailable` (5) |
| Matching document not open | `documentNotOpen` (5) |
| Dirty, unsaved, busy, ambiguous or another live request | `documentBlocked` (5) |
| User declines/dismisses | `confirmationDenied` (5) |
| Review/token expires before redemption | `confirmationExpired` (5) |
| Bad, missing, mismatched, revoked or replayed redemption | `confirmationInvalid` (5) |
| Known changed saved base | `staleBase` (4) |
| Confirmed cancellation/deadline before apply | `cancelled` or `deadlineExceeded` (6) |
| Terminal result after redemption not confirmed | `acceptanceUnconfirmed` (1) |

A later normal save error is surfaced by the app's existing save UI; no CLI error or second writer can repair it. Export is a future operation, not authorized by this grant.
