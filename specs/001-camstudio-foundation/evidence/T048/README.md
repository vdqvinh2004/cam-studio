# T048 native QA (Cua-driver CLI, staged debug build, macOS 27, Apple Silicon)

Date 2026-12-18. Build: `scripts/build-app.sh` (v0.1.0, ad-hoc signed), bundle id `com.camstudio.CamStudio`.
Driver: `cua-driver` CLI only. No live provider calls. Fixture: `US1Fixture.camstudio` (offline fake plan).
Screenshots in this folder. Screenshots from the earlier worker (`qa-*`, `t048-01..15`) were reviewed by file name and
by viewing key frames. `t048-20/21` are from this rerun. Duplicate files (same bytes: `qa-17/18`, `qa-28-*`,
`t048-11/12`) show no change between steps.

Note: the driver sends no key events to a background app; it invokes menu items through accessibility instead.
Real Tab-key focus movement could therefore not be observed.

## Matrix

| Item | Result | Evidence |
|---|---|---|
| First-run provider terms notice (text + links) | passed, see defect 1 | `t048-01-terms-notice-dark-en.png`, `qa-01-provider-terms.png` |
| New document | passed | `t048-02-new-document-dark-en.png`, `t048-21-new-document-dark-en-rerun.png` |
| Prompt-to-cut with offline fixture (open cut, 3 shots, en/vi editions) | passed | `t048-03`, `t048-04`, `qa-09`, `qa-10`, `qa-19` |
| Export (en) | passed | `qa-16-export-folder-panel-light-en.png`, `qa-17-export-en-finished-light-en.png`, `t048-11-export-finished-dark-en.png` |
| Scoped edit (grade scene) | passed | `t048-06`, `t048-07`, `t048-08`, `qa-13` |
| Undo / Redo | passed, see defect 5 | `t048-09-after-undo-dark-en.png`, `t048-10-after-redo-dark-en.png` |
| Settings > Providers: terms links, route states (Ready / Not qualified), request toggles off | passed | `t048-14-settings-providers-dark-en.png`, `qa-04`, `qa-21` |
| Settings > Updates: daily check on by default, privacy text | passed | `qa-05-settings-updates-dark-en.png`, `qa-22` (`t048-15` shows Providers, see defect 4) |
| Dark and Light | passed | `qa-*` and `t048-*` (dark), `qa-09..27` (light) |
| en and vi (document + Settings) | passed | `qa-06..08` (dark vi), `qa-23..26` (light vi) |
| Small and large window | passed | `qa-11` (large), `qa-27-document-small-light-vi.png` (small), `t048-05` |
| Keyboard focus order | not checked: driver cannot deliver Tab to a background app; `qa-28-*` and `t048-12` are identical frames | `qa-28-settings-focus-*.png` |
| VoiceOver labels (AX tree only; VoiceOver not run) | failed, see defects 2, 3 | AX dump from this run (below) |
| Multiple windows, Reduce Motion, Reduce Transparency, Increase Contrast | not checked | none |
| Empty / error states | partly: empty document and "No qualified route available" seen | `t048-02`, `t048-21` |
| Change-narrator option | pending: button disabled, "Voice pack is not qualified for this build." | `t048-09-after-undo-dark-en.png` |

## AX tree findings (new document window, this run)

- Both brief fields (`Product name`, `What should review cover?`) are `AXTextField` with no title or label; the text is a
  separate `AXStaticText`.
- Seven `AXButton` elements (window chrome and toolbar) have no name or description.
- Two "Pack terms and license" `AXLink`s share id `camstudio.packs.voice`; the music link and the Install Music Pack
  button share id `camstudio.packs.music`.

## Defects (not fixed)

1. First-run provider terms notice text is cut off: "You are responsible for your own provider account and plan
   terms...." (ends in four dots). Repro: first launch with clean defaults, see `t048-01`.
2. Brief text fields expose no accessible label. Repro: File > New, dump the AX tree, read elements 1 and 2.
3. Window/toolbar buttons have no accessible name; the pack links/buttons reuse accessibility ids (above).
4. Evidence gap: `t048-15-settings-updates-dark-en.png` shows the Providers pane, not Updates. `qa-05` covers Updates.
5. After Undo the status line still reads "Change applied. Choose Undo to revert it." Repro: open fixture,
   Scene edit > Preview Change > apply, Edit > Undo; see `t048-09`.
6. Copy: "There no accepted cut preview or export yet." (missing "is") and "Accept or open cut shots and both language
   editions, try again." on a new document (`t048-21`).
7. The Open panel opened at launch could not be driven in the background (keys and clicks ignored). The fixture was
   opened in the earlier run. This is a driver/environment limit, not an app defect.

## Result

Not all rows passed or were checked (keyboard focus, VoiceOver labels, multiple windows, accessibility display
settings), so T048 stays unticked. Quit: only the instance launched for this run (pid 94532) was closed with
`cmd+q`, after quitting the earlier worker's leftover instance from the same build path (pid 1649).
