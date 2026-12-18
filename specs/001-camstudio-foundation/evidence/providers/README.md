# Provider runtime qualification evidence

Recorded 2026-12-18 on macOS 27.0.1 (arm64), using the owner's existing, unmodified
vendor CLIs. No prompts, model output, credentials, tokens or account data are stored
here. The owner confirmed paid-credit overflow was off for these test accounts; other
users must check their own settings. Vendor written permission is not a gate; the gate
is the terms notice and enabled route, per-operation consent, and a passing runtime
safety qualification for that exact CLI version and binary.

## Results

| Route | Installed version | Outcome | Live calls | Evidence |
| --- | --- | --- | --- | --- |
| Claude text (`claude/text`) | Claude Code 2.1.351 | **Qualified** with the production containment profile and structured-output probe; exact binary SHA-256 recorded as a built-in qualification record for policy revision 1 | 1 production probe (plus one diagnostic run before the final containment fix; total well under 15) | `claude-text-2.1.351-probe.json` |
| Codex text (`codex/text`) | codex-cli 0.178.0 | **Qualified** after the quota reset. The production stdin probe completed without tool/web events, decoded the closed schema, and exited 0. The earlier quota failure is retained separately. | 1 new production probe | `codex-text-0.178.0-reset-probe.json`, `codex-text-0.178.0-probe.json` (earlier) |
| Codex still (`codex/still`) | codex-cli 0.178.0 | **Kept off**. One small still was requested. The JSONL reported an unapproved `exec` tool event despite the disable flags, no image-generation event, and no valid PNG at the approved handoff or examined native save directory. Exit 0 was not proof. | 1 new live attempt; no retry | `codex-still-0.178.0-probe.json`, `codex-still-0.178.0-offline.json` (earlier) |
| OpenCode text (`opencode/text`) | OpenCode 2.5.1 | **Kept off** with `vendorSignInRequired`. Offline containment config and fake-child tests only; no Go sign-in and no admissible production server or credential handoff. | 0 new live calls | `opencode-text-2.5.1-containment.json`, `opencode-text-2.5.1-offline.json` (earlier) |

## Built-in qualification record

Both text routes passed live probes. `RuntimeQualificationStore.builtIn` pins policy
revision `1` and these exact version/binary pairs:

- `claude/text` `2.1.351`: `d316f1795018b33bfe2eac19fc06fce658b99e8ac23a5615faae97c934c6d6a4`
- `codex/text` `0.178.0`: `0c74a23811249746933bfb63fa345d14486cd88f199701b600ea503466e27532`

These records only make their exact routes, versions and binaries `.ready`. A different
version or digest on those text routes needs a user-consented local probe recorded under
`Application Support/CamStudio`. Detection reads fixed installer paths, file identity,
architecture, version labels and qualification records; it never executes the CLI or
queries account state.

## Containment notes

- Claude: `/usr/bin/sandbox-exec` with denied process exec (except the CLI itself and
  `/usr/bin/security`), denied inbound network and bind, denied file reads outside
  system/runtime paths, the scratch directory and the CLI's own bundle; all writes are
  denied except scratch and `/dev/null`. `CLAUDE_CODE_TMPDIR` keeps temporary runtime
  files in scratch; `~/.claude.json`, user settings and project history are unreadable.
  Arguments disable tools (`--tools ""`), MCP, hooks, slash commands, Chrome and nonessential
  traffic and force subscription login; `--json-schema` enforces the structured output.
- Codex text: sandboxed with a fresh `HOME`/`CODEX_HOME` under scratch. Only `auth.json`
  is linked from the vendor state, and the release directory is read-only. The argv
  disables image generation, web search and other tool features. The text terminal
  rejects any tool event and locally validates the closed schema.
- Codex still: the isolated diagnostic forced ChatGPT login and the OpenAI provider,
  without inheriting API-key variables or user configuration; it did not enable an
  API/script fallback. The `exec` event is an unexpected tool event, not proof that a
  shell command ran. Neither the exact `output/result.png` ingress nor a decode in
  the vendor-native directory produced dimensions. The [pinned imagegen skill](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/skills/src/assets/samples/imagegen/SKILL.md)
  documents a vendor-chosen `$CODEX_HOME/generated_images` path and a separate copy
  step, not a direct caller-chosen handoff. `CodexStills` production still has no
  executable or output rights. The diagnostic did not promote or retain any image.
- OpenCode: `--standalone --agent camstudio` with a fixed Go model; no prompt in argv.
  The private scratch cwd is also `OPENCODE_CONFIG_DIR`. The V2 config uses a one-step
  primary agent, wildcard-deny permissions, explicit hard denies for tools, MCP, plugins,
  skills and web search, and no other provider. No inherited API keys, host database,
  or shared daemon. The OS sandbox denies fork and bind, so the offline profile cannot
  start the real standalone server. In v2.5.1 that server calls `setsid()` to leave the
  CLI's process group and uses a separate stdin lease; the current runner cannot verify
  its termination. V2 also stores sign-in in the shared session database, which CamStudio
  must not expose. Signing in is required but not sufficient: before offering **Check this
  version**, a future build must prove isolated credential access and owned server cleanup.
  See the pinned source links in `opencode-text-2.5.1-containment.json`.
