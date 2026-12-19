# R-04 / T003 — Score composition consent and schema request

**Verdict:** Confirmed. The proposed one-call `scoreCompose` consent wording in
[`contracts/score-and-sfx.md`](../contracts/score-and-sfx.md#consent-wording) matches the
[001 provider contract](../../001-camstudio-foundation/contracts/provider.md) and the
[002 scene approval wording](../../002-scene-dsl/contracts/authoring-and-critic.md#consent)
after replacing scene-specific scope with the one-call score scope. The existing qualified
text routes and the 120 s text capability accept a bounded score schema request without a
new route, capability or live call. No amendment is needed to the 001 or 002 contracts;
the score contract now records the confirmed English and Vietnamese copy and links here.

## Consent comparison

- **001 provider contract:** The app alone builds one exact request and records affirmative
  operation consent. A call is subscription-only, has no paid credits or fallback, requires
  an enabled/qualified route with terms read and billing attestation, and requires terminal
  success plus schema/domain validation before accepting output. Consent is one-use,
  short-lived and bound to the exact operation; a lost/uncertain outcome is not retried.
- **002 scene approval:** The confirmed pattern names `**{vendor} — {text route}**`, states
  the shown cap and exact data categories, says no images/attachments are sent, states that
  included subscription quota may be used with no paid credits/extra usage, allows cancel,
  and says nothing is applied until a valid result is accepted. It uses one approval for the
  shown capped batch and requires fresh approval for another route/vendor or new data.
- **Proposed `scoreCompose` wording:** It names the vendor/route, states **1 call** for this
  request, lists exactly the data sent (product name, product-review brief, approved English
  and Vietnamese script text, shot durations), discloses no images/audio/attachments,
  includes the subscription-quota/no-paid statement, allows cancel, and says nothing is
  applied until a valid score is accepted. Those are exactly FR-006/OD-5's disclosures.
  Unlike 002 there are no follow-up calls and no previous-scene/finding data; "1 call" and
  the absence of follow-up wording are therefore correct, not an omission. The existing
  `ProviderConsent(approving:)` binds operation ID, base revision, route, purpose, prompt
  bytes and attachments, expires in 60 s (300 s ceiling), is non-serialized and is one-use;
  T021 must add `ProviderPurpose.scoreCompose` with `.text` capability and ensure each
  approved request mints one exact operation and consumes one consent, with no retry or
  repair call. No change to the wording is needed.

## Confirmed wording

**English (shown on the score approval sheet):**

> Compose music for this cut using **{vendor} — {text route}**? Allow **1 call** for this
> request. CamStudio sends the product name, the product-review brief, the approved English
> and Vietnamese script text, and shot durations. No images, audio or attachments are sent.
> This call may use your included subscription quota; no paid credits or extra usage are
> authorized. You can cancel at any time. Nothing is applied until you accept a valid score.

**Vietnamese (exact mirror):**

> Soạn nhạc cho bản dựng này bằng **{nhà cung cấp} — {tuyến văn bản}**? Cho phép **1 lượt
> gọi** cho yêu cầu này. CamStudio sẽ gửi tên sản phẩm, mô tả đánh giá sản phẩm, lời thoại
> tiếng Anh và tiếng Việt đã duyệt và thời lượng các cảnh quay. Không gửi hình ảnh, âm thanh
> hay tệp đính kèm. Lượt gọi này có thể dùng hạn mức có sẵn của gói đăng ký; không cho phép
> dùng tín dụng trả phí hoặc phát sinh phụ phí. Bạn có thể hủy bất cứ lúc nào. Bản nhạc chỉ
> được áp dụng khi bạn chấp nhận một bản nhạc hợp lệ.

The sheet must show the actual route label (`{vendor} — {text route}`, as in
`SceneApprovalSheet.routeLabel`), cap 1, all data categories, the no-attachments and
quota/no-paid statements, and Decline/Approve actions; the text is checked in both
languages by tests. Declining or cancelling before approval sends nothing; after approval,
cancel ends the request and stops any further call; any new attempt needs fresh consent.

## Text routes, schema request and 120 s deadline (offline audit)

- **Selected routes/capability:** `ProviderRoute` admits `.claude,.text`, `.codex,.text`
  and `.opencode,.text` (`Sources/StudioProviders/ProviderRoute.swift:35–42`). `.pi` has
  only `.scene`; `.still` is Codex only. `ProviderCapability.text.timeout` is exactly
  `.seconds(120)` (`ProviderRoute.swift:19–28`). `ProviderProcess.execute` sets the
  absolute deadline to `min(timeout ?? route.capability.timeout, route.capability.timeout)`
  (`ProviderProcess.swift:66–67`), so a `scoreCompose` text operation gets the existing
  120 s deadline with no new timeout or capability; stdin is bounded to 64 KiB
  (`ProviderProcess.swift:63–64`), matching the contract's request bound.
- **Schema request path:** `TextCLICommand.run` accepts either a `ProviderShape` or an
  arbitrary `[String: Any]` schema, serializes it with sorted keys
  (`TextCLICommand.swift:31–43`), and passes the timeout through to `ProviderProcess`.
  For `.claude` it appends `--json-schema <schema JSON>` (`TextCLICommand.swift:67–75`)
  and `ProviderTerminal.claude` extracts the structured output; for `.codex` it writes
  `schema.json` into the private scratch (`TextCLICommand.swift:49–59`) and passes
  `--output-schema schema.json` (`TextCLICommand.swift:76–77`). For `.opencode`,
  `TextCLICommand.arguments` returns the fixed `OpenCodeProfile.arguments`
  (`TextCLICommand.swift:78`), so no CLI schema flag is available; T021 must put the
  closed ScoreV1 schema/spec instructions in the stdin prompt (as the SceneV1 spec does)
  and validate the terminal JSON locally against the closed shape/Core validator. The
  OpenCode profile still uses a fixed one-step no-tool command and private config
  (`Sources/StudioProviders/OpenCodeProfile.swift`), and existing text qualification and
  parser paths already cover it. No route/capability change is required.
- **Offline evidence run (no live calls):** `swift test --filter
  'CharacterProposeTests|ProviderArtifactTests|ProviderQualificationTests|ProcessContractTests'`
  ran `CharacterProposeTests`: 34 tests in 1 suite passed, including Codex `schema.json`
  capture and Claude `--json-schema` capture from fake children. Separately,
  `fixtureTextCandidatesRequireTheVendorsOwnTerminal` passed 3 vendor cases,
  `openCodeFakeChildUsesPrivateConfigFixedArgumentsAndOnlyStdin` passed, and
  `scenePurposesRequireAnExactOneUseConsentAndKeepSeparateDeadline` passed 3 cases.
  These are stored/fake-child checks only; no provider CLI was invoked live and no app
  was launched.

## Contract edit

Only the consent section of [`contracts/score-and-sfx.md`](../contracts/score-and-sfx.md)
is updated: it now records the confirmed English and Vietnamese wording and the link to
this evidence, replacing the pre-confirmation note. The operation, gate, schema, SFX, mix
and provenance sections are unchanged. No 001/002 contract was edited.
