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

## Decision for the next lane

Keep publish/reload disabled. First qualify a native package save seam with the actual AppKit handoff and existing no-link, history and stale-token checks intact. Then qualify a supported native baseline change against same-turn edits, dirty/busy work, old undo, stale or corrupt snapshots, and the **next** genuine save using the external token. Do not infer baseline adoption from an app model assignment, clearing Undo/change count, changing a modification date, or a passive presenter callback. The SDK's public `Document` and `URLDocumentConfiguration` APIs expose reader, apply, writer, snapshot, file URL, modification date, and coordinator factory, but no documented setter for the framework's previous writer snapshot. These results do not exclude a different supported document integration; bring that design back to the owner if needed. Full UI, signed app, and cross-process broker qualification remain out of scope.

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
