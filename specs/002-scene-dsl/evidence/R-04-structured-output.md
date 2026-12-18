# R-04 / T004: structured output and deadline (read-only, no live call)

Scope: installed CLI help text and local source only. No provider call was made. Versions: `claude` 2.1.351 (Claude Code), `codex` codex-cli 0.178.0.

## Installed options

- `claude -p --json-schema <schema>`: "JSON Schema for structured output validation (only works with --print)". `--output-format stream-json` is already passed by `TextCLICommand.arguments(for: .claude)`. The schema reaches the CLI as an argv string.
- `codex exec --output-schema <FILE>`: "Path to a JSON Schema file describing the model's final response shape". `TextCLICommand` writes `schema.json` into the scratch directory and passes `--output-schema schema.json` with `-` (stdin). Spawn cwd is scratch, so the relative path resolves there.

## Argument building (`Sources/StudioProviders/TextCLICommand.swift`)

- Claude: `--json-schema` gets the sorted-keys JSON of `shape.schema`. `ProviderTerminal.claude` (`ProviderWire.swift:199`) requires the init record to list exactly `tools == ["StructuredOutput"]`, no MCP servers, `apiKeySource == "none"`, `permissionMode == "dontAsk"`. The payload is read from `structured_output` on the successful `result` record. A reply that is not in that field is not a payload.
- Codex: schema written to `schema.json` in scratch, then `--output-schema`. `ProviderTerminal.codex` takes the final agent text, and `ProviderJSON.object` must parse it as one JSON object. Fences or prose around the object fail parsing.
- Both paths end in `shape.accepts(object)`. Core's strict decoder must run after that (T030).

## Can a bare-JSON scene reply be enforced?

- Claude: yes at the CLI boundary. The schema is enforced through the `StructuredOutput` tool, and the parser accepts only that field. Not verified live. A fence or prose cannot reach `structured_output`.
- Codex: partly. `--output-schema` asks the model for a schema-shaped final message. Enforcement is model-side, so the local parser (bare JSON only) is the real gate. Not verified live.
- Schema form: for codex, a strict-mode-compatible schema (all properties `required`, `additionalProperties: false`) is likely needed. Not checked against the installed CLI. Confirm in T030 with a fixture, not a live call.
- Neither path needs fence stripping. The 002 contract's "adapter removes fences deterministically" clause is not needed for either CLI. Do not add stripping.

## 240 s deadline check

- `ProviderCapability.text.timeout` is 120 s (`ProviderRoute.swift:21`). `ProviderProcess.execute` sets `deadline = now + min(timeout ?? capability.timeout, capability.timeout)`. A caller `timeout` above 120 s is clamped down.
- Result: a 240 s scene deadline cannot be set through the `timeout:` parameter. It fails the clamp. Passing 240 s would be a no-op at 120 s.
- Also check: the 001 contract allows 120 s planning and 300 s still generation. No 240 s text class exists.
- Options (owner question, not decided here):
  1. Keep 120 s for scene calls (smallest change; no 001 edit). Repair and revise get the same 120 s each.
  2. Raise `ProviderCapability.text` to 240 s. This changes 001 plan/edit deadlines (001 owner amendment).
  3. Add a scene-only capability with 240 s. Touches the admission and capability model; larger change.
- **Decision (coordinator, 2026-12-18): option 3.** Add `ProviderCapability.scene` with a 240 s deadline. Measured scene calls took 40-132 s, so 120 s is too tight. `ProviderCapability.text` stays at 120 s, so 001 plan/edit deadlines do not change. Implementation is T030, not this task.

## Verdict

- Bare-JSON enforcement: confirmed in local parsing for both CLIs; CLI-side enforcement not verified live.
- 240 s deadline: resolved by decision. Add `ProviderCapability.scene` (240 s) for scene operations; text stays at 120 s. T030 implements it.
