# Pi scene isolation

Task `task_ce5c2d73fbb6` implements owner decisions 1 and 11. Local evidence
uses Pi 1.10.0 and Node 24.18.0 with a fixture credential and denied networking.
Live provider calls used: 0.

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

The installed CLI reference documents stdin and each resource disable flag.
Its model reference documents fuzzy matching, so the route needs to bind the
offline catalog and reject changes to the reviewed runtime. An offline
`--list-models deepseek-v4.1-flash` with the fixture key listed exactly
`opencode-go/deepseek-v4.1-flash`. The network-denied print run emitted the stdin
text as its only user message, selected that exact provider and model, and ended
with an assistant connection error. Its process exit status was zero, so the
adapter must check the terminal assistant message as well as the exit status.
JSON mode writes JSONL events. The assistant text inside the successful terminal
event must pass the same single-object SceneV1 checks as the other scene routes.

OpenCode Go's `Use balance` setting can spend through the workspace’s balance at
the limit. Its own documentation lists this setting and distinguishes the Go
endpoint from ordinary inference. Require a billing attestation for the active
Go subscription and disabled `Use balance` before qualification or use.

- [Pi CLI reference](https://docs.pi.dev/latest/cli)
- [Pi isolation guide](https://docs.pi.dev/latest/containerization)
- [Pi terms](https://pi.dev/terms)
- [OpenCode hosted services terms](https://opencode.ai/legal/terms-of-service)
- [OpenCode Go usage beyond limits](https://opencode.ai/docs/console/go/#usage-beyond-limits)
