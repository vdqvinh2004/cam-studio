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
