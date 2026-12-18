# Live Claude text route, 2026-12-18 (redacted)

Test: `liveClaudeReviewExportsAndReopens` (`CAMSTUDIO_LIVE=1`), claude 2.1.351, 2 calls, no codex. Both runs stopped at the plan gate with `ProviderFailure.invalidOutput`.

Root cause (found by the live test, invisible to offline tests): the production prompt said "frames 0 through 899". Claude returned inclusive ranges (`0-299`, `300-599`, `600-899`), but `Episode.validate` requires half-open contiguous ranges ending at 900. The prompt now states the half-open rule.

Second finding: Claude returned one script line per edition (product name only) although the brief asked for three lines. Not yet fixed; a third live call is needed to verify.

Shape-valid structured output of call 2 (IDs are random, no user data): shots `{0,299}`, `{300,599}`, `{600,899}`, all `productCard`/`productName` layer; editions en and vi each `[{"factID":null,"text":"Đèn Mini"}]`, `captions: []`. Cost 0.036 USD (list basis), stop_reason tool_use, is_error false.

Not reached live: native render, EN/VI export, reopen.

## Follow-up (task_859cbd0059d8)

Fixed at source: the plan schema sent to claude `--json-schema` and codex `--output-schema` now describes half-open `[start, end)` shot ranges (first start 0, last end 900, example 0-300, 300-600) and the exact script line count. The prompt states both. Local validation returns `invalidShotRanges` and `wrongScriptLineCount` (localized en/vi) instead of a generic `invalidOutput`. Offline tests cover the inclusive-range and one-line replies seen live.

Live calls this task: 3 (cap reached). Calls 1 to 3 (schema with `minItems`/`maxItems` on shots and script) all stopped at the plan step with `invalidOutput`, before any render, export or reopen. The raw reply was not captured, so the cause is unconfirmed. Suspected: Claude structured output does not support `minItems`/`maxItems` other than 0 or 1, so the CLI may reject the schema. Mitigation: `minItems`/`maxItems` are removed from the plan schema; descriptions and local exact validation remain. This is not verified live. Next step: one live call with `CAMSTUDIO_DEBUG_DUMP`-style capture of the stdout transcript.

Not reached live: native render, EN/VI export, reopen.

## UUID diagnosis (task_4862f09b126e)

Claude Code 2.1.351, executable SHA-256 `d316f1795018b33bfe2eac19fc06fce658b99e8ac23a5615faae97c934c6d6a4`. Ran the same consented synthetic review through the pinned Claude text route and captured raw stdout to a new file in a private temporary directory for each attempt. This report contains only structural findings; no prompts or replies were committed.

1. Baseline on `f5536f0`'s plan schema with diagnostics: terminal `success`, `is_error: false`, `stop_reason: tool_use`, `structured_output` object. Three half-open shots and three script lines per language were present. All three shot IDs and all six script-line IDs were short labels rather than UUIDs. The JSON shape accepted strings, but Swift rejected the first shot at `$.shots[0].id: invalid decoded value`. This attempt did not reproduce an envelope or schema rejection. The earlier runs with array constraints are still unconfirmed; [Claude's supported schema subset](https://platform.claude.com/docs/en/build-with-claude/structured-outputs#json-schema-limitations) lists UUID format and limits `minItems` to 0 or 1.

2. With the UUID schema and prompt fix: same successful terminal and payload shape, three half-open shots, three lines per language, and 9/9 valid fresh IDs. The test accepted the plan, rendered it locally, decoded both EN and VI exports (30.0 s, 900 video frames and 1,440,000 audio sample frames each), checked three bounded caption cues per export, and reopened the package with its accepted plan revision retained. Narration was the synthetic local fixture, not a live voice provider.

The wire schema now declares `format: uuid` for plan identities, and local validation rejects malformed UUIDs at the offending field before typed decoding. The prompt distinguishes copied IDs from fresh shot and script-line UUIDs. Offline fixtures cover both observed reply shapes, including clean EN/VI scripts and short labels in shot and script-line IDs. Envelope, shape and plan domain failures report schema-owned paths and fixed rules; they do not echo values or unknown property names.

Live calls: 2 of 3 allowed, no retry or fallback. Foreground `swift build` and full `swift test` passed with all live gates off.

To capture stdout on a separately authorized repeat, use a fresh private temp directory (`mktemp -d`) with `umask 077`, and set `CAMSTUDIO_LIVE_CLAUDE_CAPTURE` to a new file inside it before running `CAMSTUDIO_LIVE=1 swift test --filter liveClaudeReviewExportsAndReopens`. Inspect locally; record only the redacted diagnostics and structural findings here.
