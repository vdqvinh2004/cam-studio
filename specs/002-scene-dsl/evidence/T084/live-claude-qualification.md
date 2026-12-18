# Claude scene qualification result (owner-approved, T084 follow-up)

**Status: PASSED — Ready. One live Claude scene qualification call made; no retry; Codex untouched.**
Record stored at `~/Library/Application Support/CamStudio/ProviderQualification/claude-scene-2.1.351.json`.

## Build and launch

- Clean main `c23aa50` (`fix(app,providers): add scene capability rows and qualification`, includes
  `d297794`/`8a26cb3` fixed scene qualification and D2 rows), built and staged with
  `sh scripts/build-app.sh` at `.build/app/CamStudio.app` (bundle id `com.camstudio.CamStudio`, version
  `0.1.0`, SDK `27.2`).
- Registered the staged bundle once with `lsregister -f`; launched through `cua-driver call launch_app`
  with `creates_new_application_instance: true`, session `live-claude-qual2`, pid `94913`, fixture
  `file:///tmp/camstudio-t084/live/T084Fixture.camstudio` (document window `15015`).
- Opened Settings via `cua-driver` hotkey `cmd+,` (CamStudio > Settings…), window `15024` title
  `Providers`. Quit only pid `94913` with `cua-driver` `cmd+q` after capturing evidence; verified the
  process exited. No `open`, `osascript`, `cliclick` or `screencapture` was used.

## Pre-call confirmation in Settings > Providers > Claude Code — Scene

- **Terms read:** `studio.providerTermsRead = 1`; no first-run terms notice blocked the controls and all
  route controls were enabled (Claude terms link present on the Claude Code — Scene row).
- **Claude Code — Scene row present:** `Claude Code — Scene`, `Installed version label: 2.1.351`,
  initial status `Detected — not ready` with `This route has no passing local safety qualification.`
- **Route enabled:** enabled only the Claude Code — Scene `Allow requests on this route` checkbox (AX
  value changed `0` → `1`); `defaults read com.camstudio.CamStudio studio.enabledProviderRoutes` became
  `("claude.scene")`. Claude text planning remained `0` and all Codex/OpenCode route toggles remained
  `0`; no Codex row or control was touched.
- **Billing attestation set:** Claude Code — Scene row billing checkbox
  `My plan cannot spend paid credits or incur extra usage charges.` read `1`; defaults
  `studio.providerBillingAttested.claude = 1`. The confirmation sheet's local billing checkbox was
  checked (`0` → `1`) to enable its Run One Check button; no other checkbox was changed.

## Qualification action and result

- Pressed `Check this version…` once on the Claude Code — Scene row to open the confirmation sheet.
  The sheet identified `Claude Code 2.1.351`, executable
  `/Users/vinhvu/.local/share/claude/versions/bundles/2.1.351@f4f43b9b4fde.e247a7ea/claude.app/Contents/MacOS/claude`;
  SHA-256 `d316f1795018b33bfe2eac19fc06fce658b99e8ac23a5615faae97c934c6d6a4`; and displayed the fixed
  scene probe prompt beginning `Return exactly this JSON object and nothing else: {"version":1,"style":"flat",...}`
  (the scene qualification schema, not the text probe). Prepared without a live call.
- Pressed `Run One Check` **exactly once** (ax press at click return timestamp 2026-12-19 01:34:56;
  live call completed by 01:35:14). No retry, no cancellation, no second Qualify, and no Codex call.
- Settings closed the sheet and refreshed the Claude Code — Scene row to **Ready**, with
  `This version passed the local check.` and `Requests still require separate confirmation.`
- **Record exists:** `~/Library/Application Support/CamStudio/ProviderQualification/claude-scene-2.1.351.json`
  (`-rw-------`, 243 bytes), contents:
  `{"version":"2.1.351","policyRevision":1,"vendor":"claude","capability":"scene","binarySHA256":"d316f1795018b33bfe2eac19fc06fce658b99e8ac23a5615faae97c934c6d6a4","schemaSHA256":"7e92a174007bbe415a3aa2c27f9e40da16cdc77063a7dc578378a7bee4083462"}`.
  Storage directories `ProviderAdmission` and `ProviderQualification` were created under
  `~/Library/Application Support/CamStudio` (0700).

## Screenshot

- `screenshots/live-claude-qualified.png` — Settings > Providers after the single live Claude scene
  qualification: Claude Code — Scene visibly `Ready`, `Installed version label: 2.1.351`, and
  `This version passed the local check.`, with the Claude scene route enabled and billing attestation
  checked; Codex scene remains `Detected — not ready` (untouched).

## Superseded prior attempt

The earlier blocked attempt on clean main `d197573` (no scene rows yet; D2, since fixed in `c23aa50`)
is retained in git history and old screenshots `screenshots/live-claude-settings-providers.png` and
`screenshots/live-claude-settings-providers-attested.png`; it made zero live calls and stored no record.

## Requalification after the scene contract change (2026-12-19)

`cf4c93e` changed the scene authoring schema, so the stored record's schema digest no longer matched and the
Claude Code — Scene row read `Detected — not ready`. The owner approved one new qualification call.

- **Build:** clean main `e4e6bf3`, staged with `sh scripts/build-app.sh`. Before launch, stale registrations of
  the same bundle id from other worktrees were removed with `lsregister -u`, so `launch_app` started this
  build (process path checked).
- **First attempt, blocked before any call:** the sheet showed Claude Code 2.1.351, the same executable and
  SHA-256 `d316f179…c6d6a4`, and the fixed scene probe. Run One Check returned
  `Provider completion could not be verified. Requests remain blocked until ownership is resolved.`
  `ProviderAdmission/state` held `C`, left behind when the stopped pixel trial was killed at 01:51, together
  with an empty `Attempt-B50CB161-…` scratch folder. No Claude process launched by CamStudio was running.
  Zero provider calls were made.
- **Owner-approved manual reset:** set the state byte back to `R` and removed the empty scratch folder. A
  recovery path that proves the old child is gone is being added to the app (task "provider admission
  recovery").
- **Second attempt, passed:** pressed Run One Check exactly once at 05:20:30. The call completed by 05:20:42.
  The row reads **Ready**, with `This version passed the local check.` The state byte is back to `R`.
- **Record:** `claude-scene-2.1.351.json`, same binary SHA-256, new `schemaSHA256`
  `2a072b3f4f0e9987b1648544761e1b9181fa0eb0c5999c500cac6ee6fa230738`.
- **Screenshot:** `screenshots/live-claude-requalified-cf4c93e.png`.
- Total live calls: 1. Codex was not touched. Only the app instance launched for this check was quit.
