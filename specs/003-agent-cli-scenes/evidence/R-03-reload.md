# T002 — Native dirty state, autosave, and external replacement

**Historical:** This spike and [T003](R-03-publication.md) informed [owner decision 12](../../../docs/research/DECISIONS.md). External replacement/reload is no longer part of 003; the app applies the scene and uses normal save. The old T004 dependency below describes the pre-decision plan, not an active blocker.

**Result (2026-12-19): BLOCK production reload and CLI package writes.** The spike is complete. Native Undo/Redo and standalone notification were observed, but no supported, non-writing baseline replacement was proved. T004 requires T002 **and** T003 to pass; checking off the spike does not open that gate. No production changes or live provider calls.

## What ran

Apple Silicon, macOS 27.0.1 (26A434), SDK 27.2, Swift 6.4.2, local APFS. [`ExternalBaselineSpikeTests.swift`](../../../Tests/CamStudioTests/ExternalBaselineSpikeTests.swift) has two normal Swift Testing cases and a separately compiled `T002_NATIVE` app. The app uses a real SwiftUI `DocumentGroup`, the real `StudioDocument` reader, apply and snapshot, the window's actual undo manager, and real `.camstudio` package contents under a unique test extension. It does not instantiate CamStudio's app delegate, provider UI, or updater. Cua launched disposable staged bundles; `ps`/`lsof` checked the returned PID against the staged executable. Only those probe instances were quit or terminated; the hung probes could not process Quit. The final fixture has an independent 40-second watchdog for that case.

| Case | Observed result |
|---|---|
| Two consecutive coordinated swaps, standalone `NSFilePresenter` | **Pass.** The existing `.forReplacing` writer produced a change callback after each swap on the same presented URL, and the full package reader recovered each new head and save token. Notifications are hints, not authorization to apply. |
| Same-head, new-token publication | **Pass.** A direct `StudioDocument` fixture retained its opened model and refused `captureDiskBase()` with `saveConflict`. Matching heads alone do not prove a current save baseline. |
| Native open, edit, Undo, Redo | **Pass with timing caveat.** Open was clean. After `StudioDocument.accept` registered the inverse and advanced `editEpoch`, `canUndo` was true while both native dirty flags still reported false in the same main-actor turn. After yielding, both became true. Undo restored the original head without writing and exposed Redo; Redo restored the edited head and both dirty flags. Do not use native flags alone as the synchronous guard. |
| Native autosave with the real writer | **Block.** The explicit `NSDocument.autosave(withImplicitCancellability: false)` invoked the real writer with `previous=nil` and the correct opened token, but returned `saveConflict` (`unsafeFile` also observed in the writer). The writer destination was a populated sibling `Baseline.t002fixture.sb-…`, its manifest had two hard links, and the original path did not yield a valid manifest during the write. This is not the empty replacement-directory case covered by the direct writer test. |
| Native autosave with the isolated fixture writer | **Pass for native state only.** The fixture materialized a private copy of AppKit's temporary input, checked the previous/opened token against that copy, and let AppKit finish its own save. Disk got the edited head and a fresh token, both dirty flags cleared, and Undo remained available. This is not a production save workaround or proof of default scheduling: periodic `autosavingDelay` was `0`, and the probe explicitly requested the native autosave. |
| Clean open package, coordinated atomic swap | **Block.** Disk published the new child; the existing native window did not reach a second `apply` or a new baseline. The sampled main thread was in AppKit's presenter reacquisition/revert, in `SwiftUI.URLPlatformDocument.read(from:ofType:)` waiting on a semaphore. Both `.forReplacing` and ordinary write coordination (`[]`) reproduced the stall, as did obtaining the write coordinator from `URLDocumentConfiguration`. |
| Dirty open package, swap from a pinned saved token | **Block.** The receipt recorded `edited=true`, `unautosaved=true` and the local head distinct from disk before writing. Disk published the external child, not the local head. AppKit entered `_revertToVersion:preservingFirst:error:`; the sampled main thread stalled in `SwiftUI.URLPlatformDocument.write(to:ofType:for:originalContentsURL:)`. No responsive window preserving local work and its undo stack was established. |
| Explicit AppKit revert, no concurrent writer | **Block.** Direct `NSDocument.revert(toContentsOf:ofType:)` hung on the same SwiftUI read/semaphore path even with no replacement in flight. The probe did not set `fileModificationDate`, clear change counts, or manually call `Document.apply` to simulate a saved baseline. |

The clean run after ratification recorded the saved head/token `84CD38FF… / 951D72D3…`, then the on-disk external head/token `67061F3E… / EDDA3689…`. `apply` had run only on open when the main thread stalled. In the dirty pinned run, the unsaved head `E0296F9A…` was absent from the three-revision package after external head `D70076F8…` landed. This proves the disk result, not in-memory recovery or loss after a successful reload.

Foreground `swift build` and full `swift test` passed with live-test opt-ins unset; both T002 Swift Testing cases passed. The native BLOCK is a separate result, not a Swift Testing skip or a pass.

## Shipping save follow-up

The `CONFIGURATION=release scripts/build-app.sh` bundle at `52d53e5` reproduced the defect with an ordinary `.camstudio` package. Cua drove a real **Accept Brief** edit, not a direct model assignment. After the native Save command, the writer returned `unsafeFile`; the live and AppKit `.sb-…` manifests had the same device/inode and exactly two links. The window could stop reporting Edited while the disk head and token stayed unchanged. **Save As…** opened its panel, but selecting a new file after the failed Save also refused: SwiftUI supplied that failed write's token as `previous`, which did not match the live package. Cmd-Option-Shift-S opened the duplicate path on this host; the explicit **File > Save As…** item was used to test Save As.

`StudioDocument.Writer` now admits a populated framework destination only when its expected token matches and both no-follow trees prove every member is paired at the same relative path, with the same device/inode and exactly two links. It rechecks the package/witness and accepted history before atomic replacement of the **framework destination**, not the live package. Independent reads and standalone saves still reject hard links. Regression fixtures prove a valid sibling and a separate temporary directory, and refuse a third link, different inode, symlink, extra member, stale witness, and rewritten history. Both folders are preserved on refusal. Standard Save As to a new path does not depend on the paired branch. The T002 probe did not differ from shipping in the failing path: both passed AppKit's populated hard-linked sibling to the real writer with `previous=nil`, which the no-link scan refused; the passing T002 fixture only swapped in a private single-link copy.

| Shipping workflow after the fix | Evidence |
|---|---|
| Cmd-S | **Pass.** The uninstrumented release stage changed the head and token (`5C58BC62… / C6431909…` to `624F1A06… / B911F8AF…`), saved the brief and cleared Edited. |
| Idle native autosave | **Pass for persistence.** With no Save command after the edit, the traced release build invoked the paired writer. The uninstrumented stage also published the episode within 43 s of the foreground checkpoint (`238589D6… / B5476908…` to `6F22DDB8… / 9A4600B6…`). The title could still report Edited after autosave; the disk witness, not the title, proves persistence. |
| File > Save As… | **Pass.** The uninstrumented release stage created `Final Copy.camstudio` with the same project/head, identical episode bytes and a fresh token `D213D677…`. The original kept `B911F8AF…`. |
| File > Duplicate | **Writer fixed, command still blocked.** The traced release build wrote the complete temporary package successfully. The uninstrumented release stage still hung in AppKit's duplicate/open path: its main-thread sample ends at `URLPlatformDocument.read(from:ofType:)` → semaphore wait. The traced attempt did not reach a second app reader invocation. This is distinct from the package writer error; no safe fix at the writer seam was demonstrated. |

Both release stages were ad-hoc signed using the shipping script and verified by CamKit. Cua targeted only the stage's verified process paths and synthetic files. Automatic update checks were disabled by per-process argument for these runs; no provider actions ran. The traced build was disposable, and its instrumentation was not committed.

Rechecked on the final rebased release stage from this branch: Cmd-S changed `AA3367A6… / C84E9C33…` to `6427F8FF… / 9A4750BD…` and persisted the edited brief; **File > Save As…** wrote `ScratchCopy.camstudio` with the same head and fresh token `EA03D0BE…`, identical episode bytes, while the original kept `6427F8FF…`; idle periodic autosave with no Save command changed `AA3367A6… / C84E9C33…` to `0F14B1CA… / 539D2958…` 16 s after the edit and persisted the episode. **File > Duplicate** still stalled in AppKit's `URLPlatformDocument.duplicate` → `URLPlatformDocument.read(from:ofType:)` semaphore wait before any second app read; the verified PID was terminated. Foreground `swift build` and full `swift test` (177 tests in 28 suites) passed.

## Decision for the next lane

Keep CLI writes and external reload disabled. The autosave handoff fix does not prove Duplicate/revert or external baseline adoption. Qualify a supported native read/baseline path against same-turn edits, dirty/busy work, old undo, stale or corrupt snapshots, and the **next** genuine save using the external token. Do not infer baseline adoption from a model assignment, clearing Undo/change count, changing a modification date, or a passive callback. Public `Document` and `URLDocumentConfiguration` expose no documented setter for the framework's previous writer snapshot. If the native bridge still stalls, bring a supported document-integration design back to the owner. Full UI, signed distribution, and cross-process broker qualification remain out of scope.

## Reproduce

`swift test --filter ExternalBaselineSpikeTests` runs the two fixture tests, without launching an app. For the native probe, use a fresh scratch directory and a unique bundle ID per run. The current SwiftPM native backend exposes a separately named CamStudio entry point; it is used only to link the probe, not for production or the foreground build/test checks.

```sh
swift build --build-system native
BIN=$(swift build --build-system native --show-bin-path)
QA=$(mktemp -d /private/tmp/camstudio-T002.XXXXXXXX)
APP="$QA/CamStudio-T002.app"
mkdir -p "$APP/Contents/MacOS"
xcrun swiftc -swift-version 6 -target arm64-apple-macosx27.0 -parse-as-library \
  -D T002_NATIVE -I "$BIN/Modules" \
  -Xcc "-fmodule-map-file=$BIN/StudioLoudness.build/module.modulemap" \
  -Xcc "-I$PWD/Sources/StudioLoudness/include" \
  Tests/CamStudioTests/ExternalBaselineSpikeTests.swift \
  -Xlinker -filelist -Xlinker "$BIN/CamStudio.product/Objects.LinkFileList" \
  -o "$APP/Contents/MacOS/ExternalBaselineProbe"
ID="com.camstudio.t002.$(uuidgen | tr A-Z a-z)"
python3 -c 'import plistlib, sys
kind = "com.camstudio.t002.fixture"
plistlib.dump(dict(CFBundleIdentifier=sys.argv[2], CFBundleName="CamStudio T002 Probe",
    CFBundleExecutable="ExternalBaselineProbe", CFBundlePackageType="APPL", CFBundleVersion="1",
    NSPrincipalClass="NSApplication",
    CFBundleDocumentTypes=[dict(CFBundleTypeName="T002 Fixture", CFBundleTypeRole="Editor", LSItemContentTypes=[kind])],
    UTExportedTypeDeclarations=[dict(UTTypeIdentifier=kind, UTTypeConformsTo=["com.apple.package"],
        UTTypeTagSpecification={"public.filename-extension": ["t002fixture"]})]), open(sys.argv[1], "wb"))' \
  "$APP/Contents/Info.plist" "$ID"
codesign --sign - "$APP"
"$APP/Contents/MacOS/ExternalBaselineProbe" --seed "$QA/Baseline.t002fixture"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist"
cua-driver call launch_app "$(jq -cn --arg app "$APP" --arg url "file://$QA/Baseline.t002fixture" \
  '{name:$app, urls:[$url], creates_new_application_instance:true, session:"qa-t002",
    additional_arguments:["--fixture-writer"]}')" | tee "$QA/launch.json"
PID=$(jq -er '.pid' "$QA/launch.json")
test "$(ps -ww -p "$PID" -o comm= | xargs)" = "$APP/Contents/MacOS/ExternalBaselineProbe"
```

Use the staged absolute path if bundle-ID resolution returns `APP_NOT_INSTALLED` despite registration. Omit `--fixture-writer` for the production-writer result. Add `--dirty`, `--content-update`, `--document-coordinator`, or `--revert-only` in separate fresh runs. Read `receipt.txt` and the runnable package's manifest, and capture `sample "$PID" 1 -mayDie -file "$QA/sample.txt"` on the verified fixture PID if it stalls. `watchdog.txt` records the bounded timeout. Otherwise use Cua Cmd+Q on the verified PID and verify exit separately. Do not point the probe at a user document.
