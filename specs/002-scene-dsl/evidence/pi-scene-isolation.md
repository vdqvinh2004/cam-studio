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
  --model opencode-go/deepseek-v4.1-flash --thinking low --offline --no-approve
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

## Adapter diagnosis (2026-12-20)

First live trial evidence: `flat-pi.json` (20 prompts, 22 calls, 1 first-try valid, 2 within-cap valid)
recorded 12 timeouts, 5 `invalidOutput:stdout:too many JSONL records`, 1
`invalidOutput:stdout:transcript exceeds 2 MiB`, and 18 `outOfRange` issues on prompt 15 (repaired on
the second call); `motion-pi.json` (12 prompts, 13 calls, 1 first-try valid) recorded 10 timeouts and 1
`too many JSONL records`.

Root causes fixed in the adapter (SceneV1 validator and schema unchanged):

- Timeouts: Pi 1.10.0 defaults thinking to `medium`, and its installed catalog entry for
  `opencode-go/deepseek-v4.1-flash` maps only `low`, `high`, and `max` (`off` and `medium` are `null`),
  so Pi clamps the omitted level to `high`; with `thinkingFormat: deepseek` it sends
  `thinking.type=enabled` plus `reasoning_effort=high`. `PiProfile.arguments` now pins `--thinking low`,
  the lowest level this catalog accepts (Pi cannot disable thinking for this model through its CLI).
  Timeouts were slow high-effort generation, not a missing settled event: successful calls and the
  network-denied probe both ended with `agent_end` (`willRetry:false`) and `agent_settled`
  (`aborted:false`). The 240 s scene deadline is unchanged.
- JSONL record and transcript caps: `--mode json` streams one delta-only `message_update` record per
  chunk, each repeating cumulative usage. A normal scene reply is thousands of records, and reasoning
  replies exceed 2 MiB even when the authoritative `message_end` is small. `ProviderProcess` now
  compacts Pi JSONL on the fly when `TextCLICommand` sets `piEventStream`: every line is still parsed
  by `ProviderJSON.object`, per-line length stays capped at 256 KiB, allowed `message_update` kinds are
  checked (tool-call or unknown kinds still fail `.refused`), and valid delta records are discarded
  without buffering. Retained non-delta records keep the 2 MiB and 4096-record caps, and
  `PiProfile.reply` still validates the terminal envelope. Memory remains bounded by one 256 KiB line
  plus 2 MiB retained transcript.
- Fake-child tests replay the Pi 1.10.0 JSONL shape (session header, user/assistant message events,
  thinking/text delta updates, terminal message/turn/agent/settled events) with more than 2 MiB and
  4096 delta records; companion tests prove tool updates and retained-cap overflow still refuse. The
  exact model pin and sandbox profile are unchanged.

Model-quality and route limits (not adapter defects; validator unchanged):

- The 18 `outOfRange` issues on flat prompt 15 came from a parsed scene rejected by the strict
  validator; the repair prompt fixed them in one 20 s repair call. Saved trial evidence records only
  the reason string, not issue paths or limits, so the exact rejected fields cannot be named from it.
  Auditing `SceneSchema.specText` against every `SceneValidator` `outOfRange` branch shows every range
  is stated: coordinates -2..3, size 0 < value <= 4, depth 0..1, text size 0.01..0.2, particle size
  <=0.08, camera scale 0.5..3 and offset -1..1, opacity 0..1, effect amount 0..1 and levels 2..16, plus
  node/count/total caps. Claude's partial trial also recorded 57 `outOfRange`, so this is model numeric
  compliance, not a Pi contract gap; Pi receives the same `SceneSchema.specText` scene prompt. If exact
  future paths are needed, the trial attempt evidence schema should record issue path and limit.
- `opencode-go/deepseek-v4.1-flash` remains a reasoning model even at `--thinking low` because its Pi
  catalog marks `off` unsupported. Any latency or token-length failures left after this fix are
  model/route behavior; do not loosen the SceneV1 validator or transcript caps to hide them.

Changing `PiProfile.arguments` changes `ProviderQualificationService.piSceneDigest`, so the previous
`pi-scene-1.10.0.json` record is now stale; the next live trial needs one fresh qualification call
before scene calls. This task used zero live provider calls.
