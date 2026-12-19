# Contract: `camstudio` CLI v1

## Invocation and output

Prefix every form below with `camstudio --json`. JSON is the only machine mode and the flag is required. The process never prompts on stdin; `scene accept` can wait for a native app decision. On a completed invocation (including usage failure), stdout is one UTF-8 JSON object followed by a newline. Diagnostics are on stderr and must not include user/project text, arbitrary OS error detail, candidate bytes or confirmation secrets. Successful `context` output intentionally includes the selected episode text detailed below. Process kill or a broken stdout pipe can prevent delivery; neither means a package write was rolled back.

```json
{"schema":"camstudio.v1","ok":false,"error":{"code":"invalidScene","exit":3,"issues":[{"path":"$.nodes[2].x","rule":"outOfRange","limit":null}],"issuesTruncated":false}}
```

```json
{"schema":"camstudio.v1","ok":true,"result":{"validation":{"issues":[]},"sceneDigest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}
```

Exactly one of `result` or `error` is present. `code` and `rule` are machine keys; `exit` equals the process exit code. See [data model](../data-model.md) for field definitions. Sanitize validator paths that contain unrecognized user keys to the nearest known parent; never emit raw unknown keys or refs in errors. Don't send progress, PNG bytes, or confirmation messages to stdout. For `v1`, clients ignore additional response fields but must reject a different envelope version.

| Exit | Error codes | Meaning and next step |
|---|---|---|
| 0 | — | Success, including advisory lint findings and `scene accept` with `outcome:"noChange"`. |
| 1 | `ioFailure`, `internalFailure`, `publicationUnconfirmed` | Ordinary IO/internal failure has no published mutation. `publicationUnconfirmed` is different: the whole new package may already be visible. Inspect the current project via `context` and the open document; never automatically retry. |
| 2 | `usage`, `invalidInput`, `unsafePath` | Unknown or missing flags/commands, malformed option values, candidate source type or unsafe path. An unreadable otherwise permitted file can return `ioFailure`. |
| 3 | `invalidScene` | Present scene bytes failed strict decode, SceneV1 bounds, references or cost validation. Use the bounded issue list. |
| 4 | `staleBase`, `writeConflict` | Base/head or save token changed, or another coordinated writer won. Re-read, revalidate and review any new attempt; never rebase automatically. |
| 5 | `unsupportedPackage`, `invalidPackage`, `missingEpisode`, `missingShot`, `noAcceptedScene`, `unavailableEdition`, `styleUnavailable`, `destinationExists`, `unsupportedSaveVolume`, `appUnavailable`, `documentNotOpen`, `documentBlocked`, `confirmationDenied`, `confirmationExpired`, `confirmationInvalid` | This request is blocked. For approval, open the right saved document or resolve the stated condition; do not switch to a direct write. |
| 6 | `cancelled`, `deadlineExceeded` | Confirmed pre-publication cancellation or deadline; do not use after crossing the publication boundary. |

If the output path already exists, use `destinationExists`; if the destination is itself a link or crosses an unsafe path, use `unsafePath` instead. Scene byte overflow is `invalidScene`; a valid new candidate with a held-back style is `styleUnavailable`. A corrupt or out-of-bounds package is `invalidPackage`, not `invalidScene`. Broker failures and uncertain response handling are specified in the [confirmation contract](confirmation.md).

## Commands

`PKG` is an existing local saved `.camstudio` package. Context and all shot commands read the saved head, not any app draft. Shot commands require `--episode ID --shot ID`; IDs are UUIDs. `SCENE` is `-` for a single UTF-8 JSON object on stdin, or a path to a regular file holding it. No CLI mutation command other than `scene accept` exists in v1. No command initiates a vendor call.

| Arguments after `camstudio --json` | `result` and behavior |
|---|---|
| `context PKG [--episode ID]` | `SceneContext`. If omitted, choose the last episode reference in the saved head; if none exists or the supplied ID is not present, return `missingEpisode`. Return identifiers, current head/save token, available editions, product name, usable paired line texts and approved/brief fact slots, pinned character/pose/expression choices, admitted photo digests with rights state, eligible shots and released candidate styles. No free-form brief, raw prompts, full canon, asset bytes or other episode contents. |
| `scene schema [--spec]` | `{ "sceneSchema": OBJECT }` from `SceneSchema`; `--spec` additionally returns `specText`. Shape only; local validator owns limits and references. No project or app required. |
| `scene validate PKG --episode ID --shot ID --scene SCENE` | `{ "validation": {"issues":[]}, "sceneDigest": DIGEST }`. Reuse strict decode and the episode-pinned draft validator, including style/cost admission. Candidate digest is SHA-256 of Core canonical bytes, not source formatting. Passing draft validation does not clear media for export. |
| `scene lint PKG --episode ID --shot ID --scene SCENE` | Same validation and digest, plus `findings` from `SceneLint` against the same bound context and admitted photo data. Findings are advisory; no `--strict` flag in v1. |
| `render preview PKG --episode ID --shot ID [--scene SCENE] --out PNG [--time T] --language en\|vi` | `PreviewResult`. No `--scene` uses the accepted SceneV1 on that shot or returns `noAcceptedScene`. Candidate and accepted scenes are checked before draw; new-style policy is not retroactive. Render one guarded 1080×1920 frame with the selected edition and target shot grade; no silent language fallback. `T` is normalized shot time in `[0,1]`, default `0.5`; sample the nearest actual frame (ties toward later frame), always in the shot, with `0` for a single-frame shot. Return the frame index relative to the shot. No package writes or app confirmation. |
| `scene accept PKG --episode ID --shot ID --base REV --expect-token SAVE_TOKEN --scene SCENE` | `AcceptanceResult`. Stage exactly one `replaceScene` on an existing eligible shot. CLI asks the open app to review and redeem a one-use grant on the same live connection. `--expect-token` is the saved compare-and-swap witness, **not** a confirmation secret. No flag bypasses the app. A no-op reports `noChange`, existing head/token/digest, and creates no asset or revision. |

A release may have zero released candidate styles; commands resolving a new candidate then refuse it, but context, schema, accepted-scene preview and existing package reads remain usable. Only release evidence governs the catalog; a test fixture may inject a synthetic release, never a production environment variable or flag. The external agent gets no implicit qualification and cannot enable an in-app route.

## Limits and local IO rules

- Strict closed SceneV1 input: one object only, reject malformed UTF-8, duplicate keys, unknown keys/kinds, special numbers, code/prose or excess depth. Read at most **128 KiB** raw SceneV1 data (same as the shipped scene authoring rules); canonical cap **64 KiB** and all Core bounds for both CLI and app review. Stop reading on overflow; do not consume an unbounded pipe. Use the shared validating package reader and its existing limits rather than independent package parsers.
- Bound any stdout envelope to **8 MiB**; fail with `invalidPackage` if a context cannot be fully represented within it, otherwise `internalFailure` for an oversized non-context success. Never return a partial success object. Cap failure issue arrays at the first 64 sanitized entries in validation order with `issuesTruncated` set when more exist.
- Each command handles at most one episode/shot target. Schema/context/validate/lint have a **30 s** end-to-end deadline including input; preview draws one frame with the same outer deadline and the existing tighter frame/node limits. For accept, bound CLI input/local preflight to **30 s**, then apply the [broker deadlines](confirmation.md#messages-and-lifecycle) to app review and rendering one target shot. Bound time while waiting for input or coordination, not just while rendering. Recheck cancellation and deadlines before final publication; after it, report committed success or uncertainty, never a false pre-publication failure.
- Relative paths resolve against the actual working directory. Require a stable local package/file/parent, do not follow symlinks in supplied paths (including components) or accept special input files; check using opened handles and recheck identity where needed rather than relying on a string prefix or an earlier stat. Package entries still pass the shared reader's validation. An output destination is one new `.png` file in an existing local directory outside **any** `.camstudio` package, not just the selected one. Write mode `0600` in a private sibling stage and publish atomically with no replacement; never open an existing file for write. Cleanup includes failed/cancelled staging, with crash leftovers private and ignored. No prompts, agent logs, or confirmation material inside a package.
