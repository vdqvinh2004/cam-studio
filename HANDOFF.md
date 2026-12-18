# HANDOFF — task_134ec9156f83 (D2 scene capability rows)

## Task / spec
Fix T084 defect D2 from the coordinator dispatch (task_134ec9156f83, ctx_1dccd82431f1):
- ProviderDetection must emit Claude/Codex `.scene` rows without changing text/still.
- StudioProviderSettings.canQualify must allow scene routes.
- Scene rows expose enable toggle, terms, billing attestation, Qualify button.
- Qualify runs the real scene qualification (d297794 / 8a26cb3 fixed probe), stores the
  record, shows Ready / Not qualified / localized failure reason in EN and VI.
- Settings tests with the fake child; no live provider calls; stay out of SceneShotView
  and SceneApprovalSheet (other worker owns D1).

## Done (uncommitted at checkpoint time; committed with this WIP)
- `Sources/StudioProviders/ProviderDetection.swift`: discover adds `.scene` alongside
  `.text`/`.still` (route initializer restricts scene to Claude/Codex).
- `Sources/CamStudio/StudioProviderSettings.swift`: canQualify allows `.text` and `.scene`;
  `showsBillingAttestation(for:)` makes scene rows always expose billing/terms control;
  `Qualification.statusLabel` maps failed phase to localized `ProviderFailure.displayLabel`.
- `Sources/CamStudio/ProviderRoutesPane.swift`: uses billing helper and phase statusLabel,
  so failure shows localized reason.
- `Tests/StudioProvidersTests/ProviderDetectionTests.swift`: new discovery test for scene
  rows and unchanged text/still rows.
- `Tests/CamStudioTests/SettingsTests.swift`: fake-child Settings tests for both Claude and
  Codex scene qualification (fixed probe, zero calls before approve, one call, record with
  schemaSHA256 sceneDigest, 0600, Ready), plus failure reason localization EN/VI.
- Focused run `swift test --filter 'ProviderDetectionTests|SettingsTests'` passed
  (ProviderDetection 9 tests; Settings 11 tests incl. 2 vendor cases).

## Next
1. Foreground `swift build` then full `swift test` (tee /tmp logs).
2. Remove HANDOFF.md, commit with Conventional Commit + attribution, fetch/rebase origin/main,
   push `git push origin HEAD:main`.
3. Send worker_done using task_134ec9156f83 / ctx_1dccd82431f1, two lines per task.

## Decisions / notes
- Billing attestation stays vendor-level per existing documented model; scene rows show
  their own control (and share vendor state). Text/still route discovery/order unchanged.
- Existing Qualify UI labels ("Check this version…" / "Run One Check") reused.
- No localization keys added; reused existing EN/VI status/failure keys.
- Live provider calls used: 0. All tests use temp fake child/metadata only.
