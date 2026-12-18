# Claude scene qualification attempt (owner-approved, T084 follow-up)

**Status: blocked by missing Settings UI; zero live calls made; no qualification record stored.**
No defect was fixed in this run.

## Staged shipping build

- Current main at start of step 2 had advanced from `5256ab8` to `d197573`
  (`perf(media): prepare scene shots once and reuse static export frames`); the clean shipping app was rebuilt
  and staged at `.build/app/CamStudio.app` with bundle id `com.camstudio.CamStudio` using
  `sh scripts/build-app.sh`. All temporary T084 QA host source changes were reverted before this build; the
  only build-script workaround was a temporary absolute `actool` icon path (restored immediately after build).
- Original owner app defaults were restored from backup before launch. Session `live-claude-qual` launched the
  staged app hidden with a fresh copy of the fixture at `/tmp/camstudio-t084/live/T084Fixture.camstudio`
  (pid 13909, document window 14830, Settings window 14839) to reach the menu bar and `Settings`.
- Opened Settings via `cua-driver` hotkey `cmd+,` (CamStudio > Settings…) and clicked the `Providers` toolbar
  button. Window title readback: `Providers`.

## What was observed and done

1. **Providers list (actual AX rows):**
   - `Claude Code — Text planning` — Ready, installed version label `2.1.351`
   - `Codex — Text planning` — Ready, installed version label `0.178.0`
   - `Codex — Illustrative stills` — Ready, installed version label `0.178.0`
   - `OpenCode — Text planning` — Not qualified, sign-in needed
   - **No `Claude Code — Scene` row exists.** There is therefore no scene-route “Allow requests on this route”
     toggle, no scene billing row, and no `Check this version…` / `Run One Check` / Qualify control for the
     scene capability. The only qualification button visible for any row was absent because the scene route
     is never listed; source confirms `ProviderDetection.discover` emits only `.text` and `.still` routes and
     `StudioProviderSettings.canQualify` accepts only `.text`.
2. **Read Claude terms:** clicked `Claude Code terms` in `Settings > Providers` (`https://www.anthropic.com/legal/consumer-terms`);
   Brave opened the Anthropic `Consumer Terms of Service` page. Also reviewed the terms content: account and
   login responsibility, permissible use/AUP, responsibility for Inputs/Actions, output accuracy limits,
   subscription billing/renewal/cancellation, third-party service terms, and warranty/liability limits. No
   project data was sent while reading terms.
3. **Billing attestation:** clicked the Claude-row checkbox `My plan cannot spend paid credits or incur extra
   usage charges.` in `Settings > Providers`; AX readback changed to value `1` (checked); `defaults read
   com.camstudio.CamStudio` after the run shows `studio.providerBillingAttested.claude = 1`. This is the
   vendor-level attestation exposed on the Claude text-planning row; there is no separate Claude scene row.
4. **Did not enable a substitute route:** the Claude text-planning route “Allow requests on this route”
   checkbox was not toggled (`studio.enabledProviderRoutes` remains absent) because the task asked for the
   Claude **scene** route and enabling text planning would be a different capability. Codex was not enabled or qualified; no Codex call was made.
5. **Qualify for scene capability:** not run — the staged shipping UI has no Claude scene row and no scene
   qualification action. No `claude-scene-*.json` record was created. The intended exactly-one live call was
   **not spent** (0 live calls), and `~/Library/Application Support/CamStudio` does not exist after the run
   (checked with `ls` and `find`), so no qualification record is stored there.

## Defect (not fixed)

### D2 (blocker) — Shipping `Settings > Providers` does not expose the Claude scene route, so the owner-approved scene qualification cannot be started

- **Where:** `Sources/CamStudio/StudioProviderSettings.swift` (`canQualify` restricts to `.text`);
  `Sources/StudioProviders/ProviderDetection.swift` (`discover` creates only `.text` and `.still` routes);
  `Sources/CamStudio/ProviderRoutesPane.swift` (renders discovered rows and qualification action).
- **Repro:**
  1. Build and launch the clean shipping app from main `d197573` (or `5256ab8`) as described above.
  2. Open `Settings` (`cmd+,`) and click `Providers`.
  3. Inspect the rows: only Claude Code — Text planning, Codex — Text planning, Codex — Illustrative stills
     and OpenCode — Text planning are listed; `Claude Code — Scene` is absent.
  4. Look for a scene route toggle or scene qualification control: none exists, so “enable the Claude scene
     route” and “Qualify for the scene capability once” cannot be completed through the staged app.
- **Expected per task/owner approval:** a Claude scene row with route enable toggle, billing attestation, and
  a single-call qualification control for the scene capability.
- **Observed:** no scene route row or control; zero live calls made; no record in
  `~/Library/Application Support/CamStudio`.

## Evidence

- `screenshots/live-claude-settings-providers.png` — Settings > Providers rows before billing attestation click.
- `screenshots/live-claude-settings-providers-attested.png` — same Providers rows with the Claude billing
  attestation checkbox checked; still no Claude scene row.
- Defaults after attempt: `studio.providerBillingAttested.claude = 1`, `studio.language = english`,
  `studio.providerTermsRead = 1`, `studio.settingsPane = providers`; no `studio.enabledProviderRoutes` key.
- Storage check: `~/Library/Application Support/CamStudio` absent; no `ProviderQualification` directory or
  scene qualification record.
