# Provider runtime qualification evidence

Recorded 2026-12-18 on macOS 27.0.1 (arm64) using the owner's existing, unmodified,
signed-in vendor CLIs. No prompts, model output, credentials, tokens or account data are
stored here; each JSON file contains only redacted probe metadata (argv, event types,
duration, stdout byte count, exit status). Vendor written permission is not a gate; the
gate is the terms notice + enabled route, per-operation consent, and runtime safety
qualification for that exact CLI version and binary.

## Results

| Route | Installed version | Outcome | Live calls | Evidence |
| --- | --- | --- | --- | --- |
| Claude text (`claude/text`) | Claude Code 2.1.351 | **Qualified** with the production containment profile and structured-output probe; exact binary SHA-256 recorded as a built-in qualification record for policy revision 1 | 1 production probe (plus one diagnostic run before the final containment fix; total well under 15) | `claude-text-2.1.351-probe.json` |
| Codex text (`codex/text`) | codex-cli 0.178.0 | **Not qualified**. The CLI reached `thread.started`/`turn.started`, then reported a ChatGPT/Codex usage limit (`error`, `turn.failed`, exit 1). No built-in record was added and the route remains off until a successful user-consented probe on available quota | 1 production probe (plus the same diagnostic quota failure during containment setup; <15 total) | `codex-text-0.178.0-probe.json` |
| Codex still (`codex/still`) | codex-cli 0.178.0 | **Kept off**. Not probed because the account already reported an exhausted Codex usage limit, and built-in `image_generation`/`$imagegen` isolation plus approved `output/result.png` handoff are not qualified. `CodexStills` production has no executable/rights and requires separate authorization | 0 | `codex-still-0.178.0-offline.json` |
| OpenCode text (`opencode/text`) | OpenCode 2.5.1 | **Kept off**. `opencode auth list` reports no authenticated integrations and `opencode models` lists only `opencode/*` free models, not the requested `opencode-go` default model. `opencode run` does read a piped prompt on this Mac (coordinator check with a free model, exit 0), so stdin is not the blocker; the blocker is no OpenCode Go sign-in. Argv prompts stay disallowed | 0 | `opencode-text-2.5.1-offline.json` |

## Built-in qualification record

Only Claude Code 2.1.351 was verified live end-to-end. Its built-in record in
`RuntimeQualificationStore.builtIn` matches:

- vendor `claude`, capability `text`, version `2.1.351`
- binary SHA-256 `d316f1795018b33bfe2eac19fc06fce658b99e8ac23a5615faae97c934c6d6a4`
- policy revision `1`

The record only makes that exact version and binary `.ready`. Any other version, or the
same version label with a different binary digest, requires a user-consented local
self-qualification probe recorded under the app's `Application Support/CamStudio`
storage. Detection reads only fixed installer paths, file identity, architecture and
version labels; it never executes the CLI or queries account state.

## Containment notes

- Claude: `/usr/bin/sandbox-exec` with denied process exec (except the CLI itself and
  `/usr/bin/security`), denied inbound network and bind, denied file reads outside
  system/runtime paths, the scratch directory and the CLI's own bundle; all writes are
  denied except scratch and `/dev/null`. `CLAUDE_CODE_TMPDIR` keeps temporary runtime
  files in scratch; `~/.claude.json`, user settings and project history are unreadable.
  Arguments disable tools (`--tools ""`), MCP, hooks, slash commands, Chrome and nonessential
  traffic and force subscription login; `--json-schema` enforces the structured output.
- Codex: sandboxed with a fresh `HOME`/`CODEX_HOME` under scratch; only `auth.json` is
  symlinked from the owner's `~/.codex` and the release directory is read-only. All
  tools except the separately-qualified still capability are disabled; `web_search` is
  disabled and `exec` requires read-only sandboxing with no approval escalation.
- OpenCode: no production containment profile is active. The route stays
  `.notCleared` / `.vendorSignInRequired` until the user signs in to OpenCode Go and a
  containment profile is added; the stdin text path (`TextCLICommand`) is kept so the route can
  self-qualify then.
