# Codex 0.178.0 still isolation follow-up

## Why the first probe reported `exec`

The [original receipt](codex-still-0.178.0-probe.json) shows `item.started` and
`item.completed` for `tool_call:exec`, not an image-generation item. In the pinned
[JSONL encoder](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/exec/src/event_processor_with_jsonl_output.rs),
that pair is emitted for Code Mode's raw custom `exec` call. It is not proof of shell
execution. [Model metadata takes precedence over the feature toggles](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/core/src/tools/mod.rs#L82-L101),
so `--disable code_mode` alone did not enforce direct tool calls. The installed
`codex debug models --bundled` showed direct-by-default `gpt-5.5` with text and image
inputs, while the newer bundled GPT-6 models request `code_mode_only`. The first
receipt does not identify the selected model or the contents of the `exec` call.

`codex exec --help` confirms the read-only sandbox, approval and feature switches,
JSONL, and stdin prompt. `codex features list` in a clean environment showed
`image_generation` stable and enabled. The canonical setting is
`[features] image_generation = true` (`-c features.image_generation=true` or
`--enable image_generation`); [`imagegenext` is a legacy alias](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/features/src/legacy.rs).
These switches do not override [registration gates](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/core/src/tools/spec_plan.rs#L1060-L1092):
the CLI requires the image input modality, a compatible provider and Codex-backend
or actor auth, and explicitly filters a cached `Free` plan. Open issue
[#53870](https://github.com/openai/codex/issues/53870) describes a different account
whose CLI reported `Free`, missing registration, and an earlier HTTP 403; a later
Windows report also found no tool with the feature enabled. Neither proves this
Mac's account or plan eligibility.

## Direct-tool differential (offline)

A loopback-only mock used the installed signed binary, a fresh scratch directory,
synthetic auth, and no outbound access to the vendor. The only mock overrides were
the local endpoints/provider transport and disabling request compression. The probes
pin local tool metadata in direct mode with shell and `apply_patch` absent, approval
escalation disabled, and web, MCP, apps, plugins, other agent tools and fallback off.
The same mock produced the outcomes below with the GPT-5.5 and GPT-6.2 Sol profiles.
It tested the tool offer itself, not just the absence of unexpected tool events:

| Synthetic auth | Tool inventory | Image events | Scratch artifact |
| --- | --- | --- | --- |
| Plus | `image_gen` only, on both model requests | `item.started:tool_call:image_generation`, `item.completed:tool_call:image_generation` | One 4 × 3 PNG identical to the fixture bytes |
| Free | Empty | None | None |

The binary wrote the built-in artifact with `--sandbox read-only`; no shell or copy
was needed. [App-server pins the save root to `CODEX_HOME`](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/app-server/src/extensions.rs#L131-L133),
and the [writer](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/ext/image-generation/src/tool.rs#L433-L475)
uses the application-owned path, not the command sandbox. The [bundled skill](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/skills/src/assets/samples/imagegen/SKILL.md)
does not offer a custom output filename; its separate copy step cannot be part of a
no-shell, read-only route. Acceptance instead requires one new regular PNG under
scratch `CODEX_HOME/generated_images/<exact JSONL thread>/`, no extra entries,
symlinks or hardlinks, exactly one built-in tool call, and a complete ImageIO decode.
Only redacted event types, status, timings and dimensions are retained.

## Live decision

- [GPT-5.5](codex-still-0.178.0-direct-probe.json): the vendor returned an unavailable-class
  turn error before any tool event. The receipt does not establish account or plan ineligibility.
- [GPT-6.2 Sol](codex-still-0.178.0-current-direct-probe.json): exactly one built-in
  image-generation call, no other tool events, exit 0, unique 1254 × 1254 PNG decoded
  from the matching scratch thread. The same account and sandbox succeeded, so a
  plan-wide or read-only-sandbox blocker is ruled out for this run. The fixed
  OpenAI provider uses ChatGPT login and fresh state without API-key variables or
  fallback. The native image extension pins `gpt-image-2` in this CLI release.

Two live calls in the follow-up, no retries after success. The built-in record pins
Codex 0.178.0, the exact binary SHA-256, and GPT-6.2 Sol for the still route only;
the diagnostic itself did not write a qualification record or preserve an image.
Production repeats the terminal, file, and decode checks on each request, with a
qualified-identity check at launch and a separate consent for each operation.
The [OpenAI Terms of Use, Ownership of content](https://openai.com/policies/terms-of-use/)
assign OpenAI's rights in Output to the user as between the user and OpenAI and to
the extent permitted by applicable law; they do not convey third-party rights.
The app shares one explicit billing attestation per vendor, not per capability.
The attestation confirms no paid overflow; neither the readiness record nor consent
can verify account settings or quota.
