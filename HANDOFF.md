# Handoff — T062

Task ID: T062. App character propose, review and approve in series view; no live calls (count: 0).

## Spec line
T062: implement character propose, review and approve in the series view with EN and VI strings in `Sources/CamStudio/CharacterCanonView.swift` and `Sources/CamStudio/SeriesView.swift` (FR-015, FR-021).

## Done
- Added `Sources/CamStudio/CharacterCanonView.swift`: `CharacterCanonModel` (prepare/decline/confirm/reject/approve with single-call consent, stale/unauthorized/busy checks, bounded-choice validation and separate canon approval), `CharacterProposeClient` adapter, `CharacterDisplay` bounded-choice formatting, `CharacterCanonView` series section, `CharacterApprovalSheet` showing route, one-call cap, bounded choices, subscription notice and decline-without-send, and `CharacterReviewSheet` with bounded values/conflict confirmation and approve/reject.
- Updated `SeriesView.swift` to take `StudioSettings`, add the character section, show approved character bounded values, and wired `ReviewView.swift` to pass settings.
- Added T062 EN/VI keys only to `Localizable.xcstrings`.
- Enabled/added T061+T062 flow tests in `Tests/CamStudioTests/CharacterCanonFlowTests.swift` covering prepare, decline sends nothing, one call, bounded validation, reject changes nothing, approve stores CharacterDefinition in canon, and bilingual strings.
- Ticked T062 in `specs/002-scene-dsl/tasks.md`.

## Next step
- Run `swift build` and full foreground `swift test`; remove `HANDOFF.md`; amend commit; `git fetch && git rebase origin/main` (rebase often; stay out of SceneShotView/SceneApprovalSheet); `git push origin HEAD:main`; send `worker_done`.

## Decisions
- Approval sheet and review sheet are separate; only the approval button creates the one-use consent and calls the client.
- Values shown in approval/review come only from `CharacterBase.host` bounded choices; invalid provider definitions are refused before review and never touch canon.
- Used `CharacterProposeClient` in CharacterCanonView.swift instead of editing ReviewSession/StudioProviderSettings; only one-line wiring change in ReviewView to pass settings into SeriesView.
