# Live Claude text route, 2026-12-18 (redacted)

Test: `liveClaudeReviewExportsAndReopens` (`CAMSTUDIO_LIVE=1`), claude 2.1.351, 2 calls, no codex. Both runs stopped at the plan gate with `ProviderFailure.invalidOutput`.

Root cause (found by the live test, invisible to offline tests): the production prompt said "frames 0 through 899". Claude returned inclusive ranges (`0-299`, `300-599`, `600-899`), but `Episode.validate` requires half-open contiguous ranges ending at 900. The prompt now states the half-open rule.

Second finding: Claude returned one script line per edition (product name only) although the brief asked for three lines. Not yet fixed; a third live call is needed to verify.

Shape-valid structured output of call 2 (IDs are random, no user data): shots `{0,299}`, `{300,599}`, `{600,899}`, all `productCard`/`productName` layer; editions en and vi each `[{"factID":null,"text":"Đèn Mini"}]`, `captions: []`. Cost 0.036 USD (list basis), stop_reason tool_use, is_error false.

Not reached live: native render, EN/VI export, reopen.
