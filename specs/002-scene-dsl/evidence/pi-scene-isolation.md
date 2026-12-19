# Pi scene isolation

Task `task_ce5c2d73fbb6` implements owner decisions 1 and 11. Local evidence
uses Pi 1.10.0 and Node 24.18.0 with a fixture credential and denied networking.
The task used zero live provider calls.

The installed `~/.local/bin/pi` resolves to a managed shell launcher. It
unconditionally imports `~/.pi/agent/runtime/codex-http-transport.mjs` through
`NODE_OPTIONS` even when Pi extensions are disabled. Use the unmodified installed
Pi release entry point directly with an absolute Node executable:

```text
/absolute/node /absolute/pi-coding-agent/dist/bundle/cli.js
  --print --mode json --no-session --provider opencode-go
  --model opencode-go/deepseek-v4.1-flash --offline --no-approve
  --no-tools --no-extensions --no-mcp --no-skills --no-context-files
  --no-prompt-templates --no-themes --agent-dir state
  --system-prompt "Return exactly one JSON object and no other text."
```

Pass the prompt on stdin with EOF and no positional prompt. In the fresh private
working directory, set `HOME` and `TMPDIR` to scratch and set only the fixed system
`PATH` and `LANG`. Create `state` with a link to Pi's existing `auth.json` and a
fixed `settings.json` with `retry.enabled=false`, `retry.provider.maxRetries=0`
and `compaction.enabled=false`. Pi resolves the auth link and locks the original
path. The OS profile permits reads of that file and allows its lock directory
while denying writes to the credential itself. It also denies child execution
and forks and limits read access to the runtime, scratch and OS dependencies.
CamStudio verifies the Node binary's Node.js Foundation signature and binds its
SHA-256 to qualification. The Pi entry point has its own SHA-256. Its package
manifest and 93 bundle files match npm's published 1.10.0 archive, whose SHA-512
matched the registry integrity field. The bundle digest
`370f822e27314d5e2c8a1a11ce44424c08016b3afd1d539dcd72ca1e1046993b`
hashes each sorted package-relative path, a zero byte, and the raw SHA-256 of
that file. Changes to this bundle are rejected pending review.

The installed CLI reference documents stdin and each resource disable flag.
Its model reference documents fuzzy matching, so the route needs to bind the
offline catalog and reject changes to the reviewed runtime. An offline
`--list-models deepseek-v4.1-flash` with the fixture key listed exactly
`opencode-go/deepseek-v4.1-flash`. The network-denied print run emitted the stdin
text as its only user message, selected that exact provider and model, and ended
with an assistant connection error. Its process exit status was zero, so the
adapter must check the terminal assistant message as well as the exit status.
The terminal events included `agent_end` with `willRetry: false` and
`agent_settled` with `aborted: false`.
JSON mode writes JSONL events. The assistant text inside the successful terminal
event must pass the same single-object SceneV1 checks as the other scene routes.

OpenCode Go's `Use balance` setting can spend through the workspace’s balance at
the limit. Its own documentation lists this setting and distinguishes the Go
endpoint from ordinary inference. Require a billing attestation for the active
Go subscription and disabled `Use balance` before qualification or use.

- [Pi CLI reference](https://docs.pi.dev/latest/cli)
- [Published Pi 1.10.0 package](https://www.npmjs.com/package/@earendil-works/pi-coding-agent/v/1.10.0)
- [Pi isolation guide](https://docs.pi.dev/latest/containerization)
- [Pi terms](https://pi.dev/terms)
- [OpenCode hosted services terms](https://opencode.ai/legal/terms-of-service)
- [OpenCode Go usage beyond limits](https://opencode.ai/docs/console/go/#usage-beyond-limits)

## CamStudio verification

- The fake Pi checks the full argument vector, prompt stdin, clean environment,
  fixed settings, qualification record, wrong-model and wrong-vendor refusal.
  The macOS profile fixture verifies that a child can read fixture auth while
  the sandbox denies reads of external context and writes to the credential.
- `scripts/scene-trial.sh flat pi --batch 1` with a fake child completed all five
  prompts on their first attempt and recorded five calls to the fixture.
- The staged app exposed `Pi — Scene` and `Pi — Cảnh` with installed version
  1.10.0, both terms links and the localized billing checkbox in the native
  accessibility tree. Qualification remains pending an owner-approved live run.
- `swift build` and the full `swift test --no-parallel` passed after rebasing.
  An earlier parallel run timed out in the existing media watchdog smoke test.

## Live qualification (owner-approved, 2026-12-19)

- The owner confirmed that OpenCode Go `Use balance` is off and approved one qualification call.
- Build: clean main `19e6d57`, staged with `sh scripts/build-app.sh`. Stale registrations from other worktrees were
  removed with `lsregister -u`, and the process path was checked before the run.
- In Settings > Providers I pressed Review Provider Terms… and then Continue. I enabled `Pi — Scene` and ticked the
  OpenCode Go billing attestation on the row and in the sheet.
- The sheet showed Pi 1.10.0, the release entry point
  `~/.pi/agent/install/releases/1.10.0/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js` and SHA-256
  `e79626f2…6926774`.
- I pressed Run One Check exactly once at 20:29:22. The result was ready by 20:29:28, and the row reads **Ready**.
- Record `pi-scene-1.10.0.json`: model `opencode-go/deepseek-v4.1-flash`, runtime SHA-256 `103b5456…098af`,
  schema SHA-256 `cad8494f…bd926`. The admission state is back to `R`.
- Screenshot: `T084/screenshots/live-pi-qualified.png`. Total live calls: 1, all on OpenCode Go.
