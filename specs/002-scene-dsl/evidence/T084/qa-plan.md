# T084 native QA plan (Scene DSL)

**Status:** prepared only; **not run**. T084 stays open until the run records results and gaps in
`specs/002-scene-dsl/evidence/ui-qa.md` and updates `specs/002-scene-dsl/tasks.md`.

Prepared against main at `a709551` (T052 merged) and updated for the shipping scene entry point. The document
window now hosts the real `SceneShotView` in `ReviewView`: the `Add Scene Shot` toolbar button and `Add Scene Shot`
menu command (shortcut ⌘⇧A, enabled only when an open cut has shots) prepare one `SceneApprovalRequest`, the
approval sheet's `SceneApprovalBatch` is the single owner for draft, follow-ups and cancellation, and Accept
commits through the live head. The shipping `StyleReleases.json` is `[]` (no style is offered), and installed
provider routes require live qualification, so this plan still uses only the tests' fake-provider fixture route
with a QA-only fixture host that injects the real `ReviewProviderClient.sceneApproval` closure and `StyleRelease`
override; never substitute a live provider. Record the host glue used and any gap in `ui-qa.md`.

## Prerequisites and T052 landing gate

1. T052 and the shipping scene entry point are merged on `main`; `specs/002-scene-dsl/tasks.md` has T052
   ticked. The landed `ReviewView.swift`, `SceneShotEntry.swift`, `SceneShotView.swift`,
   `ReviewSession.swift`, `SceneApprovalSheet.swift`, `Localizable.xcstrings`, `CharacterCanonView.swift` and
   `PromptEditView.swift` are the source of truth; read them before running. The shipping `Add Scene Shot`
   toolbar button and menu command are the entry controls, the document window embeds the real `SceneShotView`,
   and the optional follow-up controls (`Revise Scene` / `Repair Scene`) plus the `No scene findings.` state
   are part of that pane. Do not add or use a host-owned `Add Scene Shot` trigger.
2. The runner provides a **QA-only fixture host** built from the real sources/views (never a shipping
   provider switch):
   - Mount the real `ReviewView(document:settings:)` document window with the injected `StudioSettings`; do
     not mount a separate `SceneShotView` or a host-owned add-scene button. The shipping `Add Scene Shot`
     toolbar/menu control prepares the fixture `SceneApprovalRequest` through `SceneShotEntry.addSceneShot`;
     clicking `Approve Up to 3 Calls` in the real `SceneApprovalSheet` creates the single
     `SceneApprovalBatch` and the document window embeds `SceneShotView(model:language:acceptedHead:onAccept:onFollowUp:)` for it.
     The fake `ReviewProviderClient.sceneApproval` closure consumes the claim consent, reports the spawned
     fixture call and returns the stored raw `ProviderSceneReply` for `.sceneDraft`/`.sceneRevise` (including
     the refusal payload); follow-up uses the shipping `SceneShotEntry.followUpScene` binding and stays in
     the same batch; Cancel uses the pane's `Cancel scene request` control; Accept uses the pane's
     `Accept Scene` control and commits through `ReviewSession.acceptSceneShot`. Expose the accepted
     head/render digest and fixture call purposes in the host receipt.
   - For `PromptEditView`, `CharacterCanonView` and `StudioSettings`, use the existing test seams:
     `StudioSettings.init(defaults:applyLanguage:discover:providerStorage:providerClient:)` with a clean QA
     `UserDefaults` domain and a fake `ReviewProviderClient` (never `.installed`), and
     `CharacterCanonView.init(document:settings:client:)` with a fake `CharacterProposeClient`. If
     `SeriesView` still calls the default `.installed()`, inject the client only in the QA-only host/copy.
   - The fake `ReviewProviderClient.plan` and `.still` closures return `.failure(.denied)`; the scene calls
     go only through `.sceneApproval` (never `.installed`). The fake `CharacterProposeClient.run` returns the
     stored character definition.
   - Offer only the fixture style `.review` through the same test override the tests use
     (`StyleRelease.$override.withValue([.review: true])`) or a QA-only bundle copy; **do not edit the
     shipping `Sources/CamStudio/Resources/StyleReleases.json`**.
   - Pre-seed `termsRead == true`, route enabled, billing attested and `providerAuthorization(for:)` ready
     for the fixture routes; never click provider qualification or terms approval in the shipping app.
   - Record in `ui-qa.md` the QA-only client injection and StyleRelease override used by the host (the
     shipping document window itself embeds `SceneShotView` and uses the real `Add Scene Shot` control).
3. Build/stage the QA app with `sh scripts/build-app.sh` (or its QA copy), read
   `CFBundleIdentifier` with `/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist"`,
   and `lsregister -f "$APP"` once only if that build product has never been registered. Do not use `open`.
4. **Abort / report a blocker** if the landed `SceneShotView` follow-up controls (`Revise scene from lint
   findings` / `Repair scene with the approved batch`) or the shipping `Add Scene Shot` toolbar/menu control
   and document-window `SceneShotView` call site are absent, if any route would spawn a vendor CLI, or if the
   shipping `StyleReleases.json` or provider seam would need to be changed. Do not substitute a live call.

## Fake-provider fixture route (zero live calls)

The fake route mirrors the tests:

- **Scene route:** `ProviderRoute(provider: .claude, capability: .scene)`, CLI identity executable
  `/bin/zsh` (used only as an identity value, never spawned) and version `"1.2.3"`; authorization
  `termsRead: true, enabled: true, paidFallbackDisabled: true`. This is
  `SceneFlowFixture.route`/`CriticFlowFixture.route` and the identity used by `SceneShotFlowTests` and
  `SceneFailureStateTests`.
- **Character route:** `ProviderRoute(provider: .codex, capability: .text)`, same `/bin/zsh` identity and
  authorization; this is the route used by `CharacterCanonFlowTests`. The fake character client returns
  `CanonFlowFixture.character()`: name `mika`, base `host-v1`, proportions
  `["headScale": 1, "legLength": 1, "shoulderWidth": 1]`, palette
  `["accent": "#F5A623", "hair": "#3B2A20", "skin": "#E0B48C", "top": "#1E3A5F", "trousers": "#222222"]`,
  outfit `["top": "jacket", "bottom": "trousers"]`, poses `["idle", "think", "walk"]`, expressions
  `["focused", "happy", "neutral"]`. One call only; declining must not call the closure.
- **Scene reply sequence (in-memory closures, no `Process`, no network):**
  - Draft reply: the T052 fixture scene from `SceneShotFlowTests.fixtureProviderFlowCommitsOnlyAfterAccept`,
    with the two camera keyframes added so the preview exercises motion: palette
    `["#101010", "#F0F0F0"]`, background `top:"#101010", bottom:"#101010"`, nodes: `bg` rect
    `x:0, y:0, w:1, h:1, fill:"p0"` (1 rectangle) and `title` text
    `x:0.5, y:0.2, slot:.productName, size:0.08, color:"p0", align:.center, weight:.bold`
    (1 text element); camera `t:0, scale:1, x:0, y:0` and `t:1, scale:1.05, x:0.02, y:-0.01`.
    `title` uses `p0` on `p0`, so `SceneLint.findings` reports a deterministic `.lint`/`.contrast`
    finding on node `title` without any model call. The fake `ReviewProviderClient.sceneApproval`
    closure consumes the claim consent, reports the spawned fixture call and returns a matching raw
    `ProviderSceneReply` payload (`scene.canonicalBytes`) for `.sceneDraft`; the shipping
    `SceneShotEntry` path computes the lint findings and passes the reply to `SceneShotModel`.
    Its deterministic AX description is:
    - EN: `Product review scene with 2 elements: 1 rectangle, 1 text element. Text shows: product name. Motion: camera with 2 keyframes.`
    - VI: `Cảnh đánh giá sản phẩm với 2 phần tử: 1 hình chữ nhật, 1 văn bản. Văn bản hiển thị: tên sản phẩm. Chuyển động: camera với 2 điểm khóa.`
  - Revise reply: the same T052 revised scene (title color changed to `#FFFFFF` so the contrast finding is
    fixed; same rect, text, product-name slot and camera keys), with no lint findings. The model's
    `suggestedFollowUp` becomes `.revise` on the draft candidate, then `nil` after the revised reply;
    the `Revise Scene` action disappears and `No scene findings.` is shown. Its description text is
    unchanged (same element counts/slots/camera), while the preview title color visibly changes in the
    screenshot, confirming the revised picture is drawn.
  - Failure reply: the test refusal payload `{"version":2}` (`unsupportedVersion`), as used for repair in
    `SceneShotFlowTests` and failure cards in `SceneFailureStateTests`. Expected refused-card text:
    - EN: `This scene uses a version CamStudio does not support.` / recovery
      `Generate a new scene with the current supported version.`
    - VI: `Cảnh này dùng phiên bản mà CamStudio không hỗ trợ.` / recovery
      `Hãy tạo cảnh mới với phiên bản được hỗ trợ hiện tại.`
    A refused failure offers the T052 `Repair Scene` control (`Repair scene with the approved batch`) inside
    the same three-call batch; the QA host records the raw reply and failure state and must not publish a
    candidate.
- **Fixture package:** open one clean offline copy of the existing `ReviewFixture`/`exportFixturePackage`
  fixture (`T084Fixture.camstudio`) with three product-card shots covering 0–900 frames and EN/VI editions
  (`Đèn Mini`, facts `Warm light.`/`Ánh đèn ấm.` and `Three brightness levels.`/`Ba mức độ sáng.`). Seed
  the brief and canon offline through the existing fixture helpers; no planner CLI is called. Approve canon
  once in the fixture if the `Characters` section is not reachable until canon exists (the existing
  `Review Canon from This Episode…` → `Approve Canon` path).
- **No-live-call receipt:** the QA host records fake-closure counts. Full flow expected counts:
  scene draft 1, character propose 1, declined scene/character requests 0, failure request 1; scalar
  `Process`/network calls 0 and 0 vendor binaries spawned. If T052's pane regenerate companion is run, add
  one scene follow-up count and record it. The fake closures must not invoke `ProviderProcess`,
  `ReviewProviderClient.installed` or `CharacterProposeClient.installed`.

## Verified selectors (shipping `Add Scene Shot` entry plus QA fixture host)

The JSON below targets by effective AX role/name (`run_steps` name matching uses the accessibility label;
`accessibilityIdentifier` values are listed for postcondition inspection). Verified labels come from the
landed `SceneShotView.swift`, `SceneApprovalSheet.swift`, `CharacterCanonView.swift`, `PromptEditView.swift`,
`ReviewView.swift`, `SceneShotEntry.swift`, `SeriesView.swift` and `Localizable.xcstrings`. The shipping
`Add Scene Shot` toolbar button and menu command (⌘⇧A, enabled only when an open cut has shots) open the real
`SceneApprovalSheet`; all other targets below are landed SwiftUI labels/identifiers. If the run base changes
the trigger or follow-up names, update the selector row and record it in `ui-qa.md`; do not guess or click
an unrelated control.

| Control / purpose | AX role | Effective name (EN) | Effective name (VI) | Identifier / notes |
|---|---|---|---|---|
| Add scene shot | button | `Add Scene Shot` | `Thêm cảnh quay` | `camstudio.sceneShot.add`; shipping toolbar button and menu command (⌘⇧A), enabled only when an open cut has shots; opens the real `SceneApprovalSheet` for the fixture request. |
| Follow-up revise (candidate with lint findings) | button | `Revise scene from lint findings` | `Chỉnh sửa cảnh theo các phát hiện kiểm tra` | `camstudio.sceneShot.followUp`; visible title `Revise Scene`/`Chỉnh sửa cảnh` |
| Follow-up repair (refused draft/failure) | button | `Repair scene with the approved batch` | `Sửa cảnh bằng lô đã được duyệt` | `camstudio.sceneShot.followUp`; visible title `Repair Scene`/`Sửa cảnh` |
| Scene pane container | group | `Scene shot pane` | `Bảng cảnh quay` | `camstudio.sceneShot`; inner label `Scene shot`/`Cảnh quay` |
| Scene preview canvas | image | full `SceneDescription.describe(scene)[language]` value | same value in VI | `camstudio.sceneShot.preview`; hint `Animated preview of the scene shot` |
| Scene description text | static text | `Scene description` | `Mô tả cảnh` | `camstudio.sceneShot.description`; value is the description |
| Empty findings state | static text | `No scene findings` | `Không có phát hiện nào trong cảnh` | `camstudio.sceneShot.findingsEmpty`; visible text `No scene findings.`/`Không có phát hiện nào trong cảnh.` |
| Follow-up loading state | static text | `Generating a follow-up scene` | `Đang tạo cảnh tiếp theo` | combined `ProgressView` + visible text `Generating a follow-up…`/`Đang tạo cảnh tiếp theo…`; no identifier |
| Accept scene | button | `Accept scene candidate` | `Chấp nhận bản đề xuất cảnh` | `camstudio.sceneShot.accept`; visible title `Accept Scene`/`Chấp nhận cảnh` |
| Discard scene | button | `Discard scene candidate` | `Bỏ bản đề xuất cảnh` | `camstudio.sceneShot.discard`; visible title `Discard`/`Bỏ` |
| Cancel scene request | button | `Cancel scene request` | `Hủy yêu cầu tạo cảnh` | `camstudio.sceneShot.cancel` |
| Calls counter | static text | dynamic `Provider calls used: N of 3` | `Lượt gọi nhà cung cấp đã dùng: N trên 3` | `camstudio.sceneShot.calls`; visible label `Provider calls` |
| Scene approval sheet | group | `Scene generation approval` | `Chấp thuận tạo cảnh` | sheet heading `Generate a scene for this shot?`/`Tạo cảnh cho đoạn quay này?` |
| Scene approval route row | static text/group | `Provider route` with value `Claude Code — Scene` | `Tuyến nhà cung cấp` with value `Claude Code — Cảnh` | `camstudio.sceneApproval.route` |
| Scene approval cap row | static text/group | `Calls allowed` with value `Up to 3 calls per shot` | `Số lượt gọi được phép` with value `Tối đa 3 lượt gọi cho mỗi đoạn quay` | `camstudio.sceneApproval.cap` |
| Scene approval Decline | button | `Decline` | `Từ chối` | `camstudio.sceneApproval.decline`; cancel shortcut Escape |
| Scene approval Approve | button | `Approve Up to 3 Calls` | `Duyệt tối đa 3 lượt gọi` | `camstudio.sceneApproval.approve`; default shortcut Return |
| Prompt edit Scene picker | popup button | `Scene` | `Cảnh` | options `Scene 1`/`Cảnh 1` etc. |
| Prompt edit Grade picker | popup button | `Grade` | `Màu sắc` | values `Neutral`/`Trung tính`, `Darker`/`Tối hơn`, `Brighter`/`Sáng hơn` |
| Preview scoped change | button | `Preview Change…` | `Xem trước thay đổi…` | opens confirmation dialog `Apply this change?`/`Áp dụng thay đổi này?` |
| Apply scoped change | button | `Apply Change` | `Áp dụng thay đổi` | dialog button |
| Scope preview message | static text | `Only Scene 1 is regenerated. Other shots and accepted files stay unchanged, and you can undo this.` | `Chỉ Cảnh 1 được dựng lại. Các cảnh khác và tệp đã duyệt được giữ nguyên, và bạn có thể hoàn tác.` | from `PromptEditView.scopePreview` |
| Edit status after apply | static text | `Change applied. Choose Undo to revert it.` | `Đã áp dụng thay đổi. Chọn Hoàn tác để khôi phục.` | from `PromptEditView.editStatusMessage` |
| Edition/narration picker | popup button | `Narration and captions` | `Lời thuyết minh và phụ đề` | values `English`/`Tiếng Anh`, `Tiếng Việt` |
| Character provider picker | popup button | `Character provider` | `Nhà cung cấp cho nhân vật` | value `Codex` (vendor display name is not localized) |
| Propose character | button | `Propose Character…` | `Đề xuất nhân vật…` | `camstudio.character.propose` |
| Character approval sheet | group | `Character proposal approval` | `Duyệt đề xuất nhân vật` | heading `Propose a character?`/`Đề xuất một nhân vật?`; route row `Codex — Text planning`/`Codex — Lập kế hoạch bằng văn bản`; cap value `One call`/`Một lượt gọi` |
| Character approval Decline | button | `Decline` | `Từ chối` | `camstudio.characterApproval.decline`; Escape |
| Character approval Approve | button | `Approve One Character Call` | `Duyệt một lượt gọi nhân vật` | `camstudio.characterApproval.approve`; Return |
| Character review sheet | group | `Character review approval` | `Duyệt xem xét nhân vật` | heading `Review Proposed Character`/`Xem xét nhân vật được đề xuất`; form `camstudio.characterReview.values`; labels `Name`/`Tên`, `Base character`/`Nhân vật gốc`, etc. |
| Approve character | button | `Approve Character` | `Duyệt nhân vật` | `camstudio.characterReview.approve` |
| Reject character proposal | button | `Reject Proposal` | `Từ chối đề xuất` | `camstudio.characterReview.reject` |
| Scene failure card | group | combined reason + recovery text | same localized pair | `camstudio.sceneShot.failure`; details group `camstudio.sceneShot.failureGroup`, issues `camstudio.sceneShot.failure.issue.N`, `camstudio.sceneShot.failureDetails` |

## Launch and preflight

Run one QA instance at a time in a clean profile; the `run_steps` JSON below uses `"app": "CamStudio"` and
therefore needs no hard-coded PID or window id. Keep the PID/window id returned by `launch_app` for screenshots
and `set_window_frame` only.

```sh
sh scripts/build-app.sh
APP="$PWD/.build/app/CamStudio.app"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist"
# only if this build product has never been registered:
# lsregister -f "$APP"
cua-driver call launch_app '{"bundle_id":"com.camstudio.CamStudio","creates_new_application_instance":true,"urls":["file:///tmp/camstudio-t084/T084Fixture.camstudio"],"session":"t084"}'
```

Use the actual staged QA bundle id and fixture path in the launch call. Preflight gate:

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {"wait_for": {"text": "Review cut"}},
    {"wait_for": {"role": "group", "name": "Scene shot pane"}}
  ],
  "observe": {"query": "Scene shot", "include_screenshot": false}
}
```

Expected: the document window is open with the fixture cut, its title/accessibility labels expose the
`Scene shot pane`, and no `Provider terms` modal or provider qualification prompt is pending. If the terms
notice does appear on a first clean launch, record it as a defect or dismiss only that notice with
`Continue` before continuing; never click provider qualification.

## T084 flow steps

All JSON below is for the EN/UI-English, Light/Dark-capable large-window run. For VI runs substitute the
exact VI names from the selector table (and see the matrix below). Screenshots are separate checkpoints via
`get_window_state` or `observe` `screenshot_out_file`; embedded `expect` checks are the AX postconditions.
`expect` has at most four checks per step; `timeout_ms` on asynchronous checks is 10000 ms.

### Step 1 — Add a scene shot

**Precondition:** fixture cut is open; the review style is offered by the QA override; the shipping
`ReviewView` document window embeds the real `SceneShotView` for the target shot. The shipping `Add Scene Shot`
toolbar button/menu command (⌘⇧A, enabled because a cut is open) prepares the fixture request and opens the
real `SceneApprovalSheet`.

**1a. Open the scene approval sheet:**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Add Scene Shot"},
      "wait_for": {"role": "button", "name": "Add Scene Shot"},
      "expect": [
        {"text": "Generate a scene for this shot?"},
        {"text": "Up to 3 calls per shot"},
        {"role": "button", "name": "Decline"},
        {"role": "button", "name": "Approve Up to 3 Calls"}
      ],
      "timeout_ms": 5000
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** sheet `Scene generation approval` exists; route row
`camstudio.sceneApproval.route` reads `Provider route` = `Claude Code — Scene`; cap row
`camstudio.sceneApproval.cap` reads `Calls allowed` = `Up to 3 calls per shot`; data rows show `Shot brief`,
`Selected approved facts`, `Approved character names`, `Permitted pose and expression IDs`; `Decline` and
`Approve Up to 3 Calls` are enabled; no provider call has run yet (`Provider calls used: 0 of 3` if the
pane remains visible).

**1b. Approve the batch and produce the candidate preview:**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Approve Up to 3 Calls"},
      "wait_for": {"role": "button", "name": "Approve Up to 3 Calls"},
      "expect": [
        {"role": "button", "name": "Approve Up to 3 Calls", "gone": true},
        {"role": "button", "name": "Accept scene candidate", "timeout_ms": 10000},
        {"role": "button", "name": "Discard scene candidate", "timeout_ms": 10000},
        {"text": "Provider calls used: 1 of 3", "timeout_ms": 10000}
      ],
      "timeout_ms": 5000
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** approval sheet closes; while the fake draft settles, if visible the loading
indicator is `camstudio.sceneShot.loading` labeled `Generating scene`; then `camstudio.sceneShot.preview`
exists as an image with the exact draft description from the fixture section; `camstudio.sceneShot.description`
is `Scene description` with the same draft description; the findings list `camstudio.sceneShot.findings`
contains `camstudio.sceneShot.finding.0` whose accessible label starts `Lint finding on title:` (VI starts
`Phát hiện kiểm tra tự động on title:` or the landed `%@` format) and the `No scene findings.` state is
absent; `Accept scene candidate`, `Discard scene candidate` and the T052 follow-up action labeled
`Revise scene from lint findings` (visible title `Revise Scene`) are present; counter is
`Provider calls used: 1 of 3`; fake scene call log is exactly one draft call and no live call occurred;
document head/shot media is still unchanged (candidate is preview-only).

### Step 2 — Preview (motion, description, editions)

**Precondition:** Step 1 candidate is in the pane (it carries the deterministic contrast lint finding and
offers the T052 `Revise Scene` action). Verify the preview label in both document editions by switching
`Narration and captions`; capture two screenshots at least 1 s apart while the candidate is visible; the
camera track makes the canvas visibly move when Reduce Motion is off.

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "set_value": {"role": "popupbutton", "name": "Narration and captions", "value": "Tiếng Việt"},
      "wait_for": {"role": "popupbutton", "name": "Narration and captions"},
      "expect": [
        {"role": "popupbutton", "name": "Narration and captions", "value_contains": "Tiếng Việt"},
        {"role": "statictext", "name": "Mô tả cảnh", "value_contains": "Cảnh đánh giá sản phẩm"},
        {"role": "image", "name": "Cảnh đánh giá sản phẩm với 2 phần tử: 1 hình chữ nhật, 1 văn bản. Văn bản hiển thị: tên sản phẩm. Chuyển động: camera với 2 điểm khóa."}
      ],
      "timeout_ms": 5000
    },
    {
      "set_value": {"role": "popupbutton", "name": "Narration and captions", "value": "English"},
      "expect": [
        {"role": "popupbutton", "name": "Narration and captions", "value_contains": "English"},
        {"role": "statictext", "name": "Scene description", "value_contains": "Product review scene with 2 elements"},
        {"role": "image", "name": "Product review scene with 2 elements: 1 rectangle, 1 text element. Text shows: product name. Motion: camera with 2 keyframes."}
      ]
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** `camstudio.sceneShot.preview` is an image whose accessible label is the full
localized description and changes when the edition picker changes; `camstudio.sceneShot.description` updates
in lockstep; both EN and VI strings contain product-name text and motion wording; two screenshots while the
preview is playing (Reduce Motion off) show the canvas changing within the 5 s loop, while Reduce Motion on
holds the first frame. `Scene shot` pane remains inside the document window.

### Step 3 — Accept

**Precondition:** Step 2 candidate is still present and `Accept scene candidate` is enabled.

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Accept scene candidate"},
      "wait_for": {"role": "button", "name": "Accept scene candidate"},
      "expect": [
        {"role": "button", "name": "Accept scene candidate", "gone": true, "timeout_ms": 10000},
        {"role": "button", "name": "Discard scene candidate", "gone": true, "timeout_ms": 10000},
        {"role": "statictext", "name": "Scene description", "value_contains": "Product review scene with 2 elements", "timeout_ms": 10000},
        {"text": "Provider calls used: 1 of 3", "timeout_ms": 10000}
      ],
      "timeout_ms": 5000
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** native scoped rendering commits one revision and returns to ready;
`Accept scene candidate`/`Discard scene candidate` disappear and the T052 follow-up button disappears because
accepting closes the batch; accepted preview and English description remain visible; no failure card or error
identifier (`camstudio.character.issue`, `camstudio.sceneShot.failure`) is visible; counter remains `1 of 3`;
the accepted cut now has a scene shot (confirmed by Step 4's `Only Scene 1 is regenerated…` scope message).
Record the accepted head/screenshots; other shots are not rewritten by this UI flow (scoped-edit byte proof
remains in Core/Media tests).

### Step 4 — Regenerate one shot (scoped edit) and T052 pane revise follow-up

**4a. Show the scoped change before confirming (existing `PromptEditView` path, exact main source labels):**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "set_value": {"role": "popupbutton", "name": "Scene", "value": "Scene 1"},
      "wait_for": {"role": "popupbutton", "name": "Scene"},
      "expect": [{"role": "popupbutton", "name": "Scene", "value_contains": "Scene 1"}],
      "timeout_ms": 5000
    },
    {
      "set_value": {"role": "popupbutton", "name": "Grade", "value": "Darker"},
      "expect": [{"role": "popupbutton", "name": "Grade", "value_contains": "Darker"}]
    },
    {
      "click": {"role": "button", "name": "Preview Change…"},
      "wait_for": {"role": "button", "name": "Preview Change…"},
      "expect": [
        {"text": "Only Scene 1 is regenerated. Other shots and accepted files stay unchanged, and you can undo this."},
        {"role": "button", "name": "Apply Change"},
        {"role": "button", "name": "Cancel"}
      ]
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**4b. Apply the one-shot regeneration:**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Apply Change"},
      "wait_for": {"role": "button", "name": "Apply Change"},
      "expect": [
        {"role": "button", "name": "Apply Change", "gone": true, "timeout_ms": 10000},
        {"text": "Change applied. Choose Undo to revert it.", "timeout_ms": 10000}
      ]
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** pickers expose `Scene`/`Grade` localized names; confirmation dialog title is
`Apply this change?` (VI `Áp dụng thay đổi này?`) and its message names only Scene 1 as regenerated; while
rendering, `Re-rendering the scene…`/`Đang dựng lại cảnh…` may appear; after completion the confirmation
buttons disappear and `Change applied. Choose Undo to revert it.` is visible. No provider call is made by this
scoped edit (fake call log unchanged); only the target scene shot's accepted media changes and other shot
media stays byte-identical (record the media hash comparison if available; UI scope message is required).
If T084's wording requires the scene-pane regenerate action as well, **4c** below is the companion check.

**4c. T052 pane follow-up (`Revise Scene`) companion check.** This uses the real landed T052 action and
must be run on a **candidate with findings before it is accepted**, because accepting closes the batch and
removes the action; either run it at the Step 2 checkpoint before Step 3, or start a fresh `Add Scene Shot`
request, approve the batch, and stop at the draft candidate. Do not click it after Step 3. The fixture
draft carries the contrast lint finding, so the landed button is labelled by its accessibility label
`Revise scene from lint findings` (visible title `Revise Scene`; identifier
`camstudio.sceneShot.followUp`; VI label `Chỉnh sửa cảnh theo các phát hiện kiểm tra`). The shipping
`SceneShotEntry.followUpScene` binding invokes `SceneShotModel.runFollowUp` with the revised fake reply; no new
approval sheet is shown because the call stays inside the same approved batch. While running, the pane shows the combined
loading label `Generating a follow-up scene` (visible `Generating a follow-up…`). Expected after the revised
reply: findings list disappears, `No scene findings.`/`camstudio.sceneShot.findingsEmpty` appears, the
follow-up button disappears, counter becomes `Provider calls used: 2 of 3`, and `Accept scene candidate` /
`Discard scene candidate` remain; the preview screenshot changes (title from `#10100`-matching `p0` to
`#FFFFFF`) and the description text is unchanged because the revised scene has the same counts, slots and
camera keys.

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Revise scene from lint findings"},
      "wait_for": {"role": "button", "name": "Revise scene from lint findings"},
      "expect": [
        {"role": "button", "name": "Revise scene from lint findings", "gone": true, "timeout_ms": 10000},
        {"role": "statictext", "name": "No scene findings", "timeout_ms": 10000},
        {"text": "Provider calls used: 2 of 3", "timeout_ms": 10000},
        {"role": "button", "name": "Accept scene candidate", "timeout_ms": 10000}
      ],
      "timeout_ms": 5000
    }
  ],
  "observe": {"include_screenshot": false}
}
```

### Step 5 — Approve a character

**Precondition:** scroll the document window to the `Characters` section if needed; `Character provider`
shows `Codex` from the QA fixture route; `CharacterCanonView` uses the fake `CharacterProposeClient`.

**5a. Select the fixture route and open the character approval sheet:**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "set_value": {"role": "popupbutton", "name": "Character provider", "value": "Codex"},
      "wait_for": {"role": "popupbutton", "name": "Character provider"},
      "expect": [{"role": "popupbutton", "name": "Character provider", "value_contains": "Codex"}],
      "timeout_ms": 5000
    },
    {
      "click": {"role": "button", "name": "Propose Character…"},
      "wait_for": {"role": "button", "name": "Propose Character…"},
      "expect": [
        {"text": "Propose a character?"},
        {"text": "One call"},
        {"role": "button", "name": "Decline"},
        {"role": "button", "name": "Approve One Character Call"}
      ]
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** sheet `Character proposal approval` (`Propose a character?`) exposes its route/cap/data rows; route row reads `Codex — Text planning`; cap reads `One call`; data rows list the shipped base
character choices; `Decline`/`Approve One Character Call` enabled; fake character call count is still 0
(prepare does not call). If the app UI is VI, assert the VI names from the selector table and sheet heading
`Đề xuất một nhân vật?`.

**5b. Approve one call and wait for the separate review sheet:**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Approve One Character Call"},
      "wait_for": {"role": "button", "name": "Approve One Character Call"},
      "expect": [
        {"role": "button", "name": "Approve One Character Call", "gone": true, "timeout_ms": 10000},
        {"text": "Review Proposed Character", "timeout_ms": 10000},
        {"role": "button", "name": "Approve Character"},
        {"role": "button", "name": "Reject Proposal"}
      ],
      "timeout_ms": 5000
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** fake character closure runs exactly once; review sheet `Character review
approval` appears with heading `Review Proposed Character`; form `camstudio.characterReview.values` shows
`Name` = `mika`, `Base character` = `host-v1`, the shipped proportions/palette/outfit/poses/expressions;
no `camstudio.character.issue`/review issue; canon is still unchanged until the next click.

**5c. Approve the proposed character into canon:**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Approve Character"},
      "wait_for": {"role": "button", "name": "Approve Character"},
      "expect": [
        {"role": "button", "name": "Approve Character", "gone": true, "timeout_ms": 10000},
        {"role": "button", "name": "Reject Proposal", "gone": true, "timeout_ms": 10000},
        {"text": "mika", "timeout_ms": 10000},
        {"text": "host-v1", "timeout_ms": 10000}
      ],
      "timeout_ms": 5000
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** review sheet closes; `Series canon`/`Dữ kiện của loạt video` now contains a
character fact whose visible text includes `Name: mika`, `Base character: host-v1`, proportions
`headScale: 1.00, legLength: 1.00, shoulderWidth: 1.00`, palette/outfit/poses/expressions from `mika`; no
issue text; fake character call count remains 1; earlier accepted scene/episode files remain unchanged.

### Step 6 — Decline approval (call-count approval sends nothing)

**6a. Decline a fresh scene call-count approval:**

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Add Scene Shot"},
      "wait_for": {"role": "button", "name": "Add Scene Shot"},
      "expect": [
        {"text": "Generate a scene for this shot?"},
        {"text": "Up to 3 calls per shot"},
        {"role": "button", "name": "Decline"},
        {"role": "button", "name": "Approve Up to 3 Calls"}
      ],
      "timeout_ms": 5000
    },
    {
      "click": {"role": "button", "name": "Decline"},
      "expect": [
        {"role": "button", "name": "Decline", "gone": true},
        {"role": "button", "name": "Approve Up to 3 Calls", "gone": true},
        {"text": "Generate a scene for this shot?", "gone": true}
      ]
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** approval sheet closes; no new candidate/loading/failure appears; the prior
accepted scene preview/description remains unchanged; fake scene call count is unchanged (0 calls for this
declined request); no new document revision. Also verify the Escape/cancel path once with the keyboard JSON
below. **6b** verifies the character approval decline: open `Propose Character…`, then

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "wait_for": {"role": "button", "name": "Propose Character…"},
      "set_value": {"role": "popupbutton", "name": "Character provider", "value": "Codex"}
    },
    {
      "click": {"role": "button", "name": "Propose Character…"},
      "expect": [
        {"text": "Propose a character?"},
        {"role": "button", "name": "Decline"},
        {"role": "button", "name": "Approve One Character Call"}
      ]
    },
    {
      "click": {"role": "button", "name": "Decline"},
      "expect": [
        {"role": "button", "name": "Decline", "gone": true},
        {"text": "Review Proposed Character", "gone": true}
      ]
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected character decline postconditions:** character approval sheet closes; no review sheet opens; canon
still shows only the previously approved character (`mika`), no new call is logged, no issue appears.

### Step 7 — Force a failure and keep the accepted picture

**Precondition:** QA fake scene route is armed with the `{"version":2}` refusal payload (or the T052
session-mapped invalid-output failure as documented above); a previously accepted scene preview/description
is present so the fallback/preservation rule can be checked. The scene pane must have a generate/regenerate
target.

```json
{
  "session": "t084",
  "app": "CamStudio",
  "steps": [
    {
      "click": {"role": "button", "name": "Add Scene Shot"},
      "wait_for": {"role": "button", "name": "Add Scene Shot"},
      "expect": [
        {"text": "Generate a scene for this shot?"},
        {"text": "Up to 3 calls per shot"},
        {"role": "button", "name": "Approve Up to 3 Calls"}
      ],
      "timeout_ms": 5000
    },
    {
      "click": {"role": "button", "name": "Approve Up to 3 Calls"},
      "wait_for": {"role": "button", "name": "Approve Up to 3 Calls"},
      "expect": [
        {"role": "button", "name": "Approve Up to 3 Calls", "gone": true},
        {"text": "This scene uses a version CamStudio does not support.", "timeout_ms": 10000},
        {"text": "Generate a new scene with the current supported version.", "timeout_ms": 10000},
        {"role": "button", "name": "Accept scene candidate", "gone": true, "timeout_ms": 10000}
      ],
      "timeout_ms": 5000
    }
  ],
  "observe": {"include_screenshot": false}
}
```

**Expected AX postconditions:** failure card `camstudio.sceneShot.failure` is present with a distinct
reason and recovery (primary path exact EN/VI unsupported-version reason and recovery as listed in the
fixture section; if T052 maps to the generic failed card, require its exact EN/VI generic text and record
the mapping); `camstudio.sceneShot.failureGroup` and any `camstudio.sceneShot.failure.issue.N` detail rows are
visible; `Accept scene candidate` and `Discard scene candidate` are absent; the previously accepted scene
preview and its description are still present; fake scene call log shows one new failure attempt and the
visible counter is `Provider calls used: 1 of 3`; document head/accepted media are unchanged. If the app
shows no failure card or drops the accepted preview, record a T084 defect and fail the check rather than
continuing.

## Matrix: EN/VI, Light/Dark, small/large, keyboard and VoiceOver

### EN/VI, Light/Dark, small/large

Run the full Step 1–7 flow once for each of the eight cells below; use one fresh QA fixture package/clean
profile per cell and a session label `t084-<lang>-<appearance>-<size>` so evidence paths are unambiguous.
The JSON selector literals in the main flow are EN labels; for VI cells replace every `name`/expected text
with the exact VI values in the selector table (and T052's VI strings after landing), and assert VI strings
from the fixture section.

| Matrix cell | App UI language | Document edition checks | Appearance | Window command | Required evidence |
|---|---|---|---|---|---|
| EN-Light-large | `studio.language=en` | English + toggle VI description | Light | `set_window_frame` width 1200 height 900 | every step AX checkpoint + screenshots |
| EN-Dark-large | `studio.language=en` | English + toggle VI description | Dark | width 1200 height 900 | every step AX checkpoint + screenshots |
| VI-Light-large | `studio.language=vi` | VI + toggle English description | Light | width 1200 height 900 | VI labels/postconditions + screenshots |
| VI-Dark-large | `studio.language=vi` | VI + toggle English description | Dark | width 1200 height 900 | VI labels/postconditions + screenshots |
| EN-Light-small | `studio.language=en` | English + VI toggle | Light | width 500 height 480 | scroll-to-target checks + screenshots |
| EN-Dark-small | `studio.language=en` | English + VI toggle | Dark | width 500 height 480 | scroll-to-target checks + screenshots |
| VI-Light-small | `studio.language=vi` | VI + EN toggle | Light | width 500 height 480 | VI checks + screenshots |
| VI-Dark-small | `studio.language=vi` | VI + EN toggle | Dark | width 500 height 480 | VI checks + screenshots |

Set the QA profile's UI language and system appearance before launch (clean dedicated QA profile only):
`defaults write com.camstudio.CamStudio studio.language -string en|vi` and, for Dark,
`defaults write -g AppleInterfaceStyle -string Dark` (delete that key for Light); verify the actual
screenshots show the intended appearance/language and record the command used. For each cell run the
window resize and readback:

```sh
cua-driver call set_window_frame '{"pid":P,"window_id":W,"x":80,"y":80,"width":1200,"height":900,"session":"t084"}'
cua-driver call list_windows '{"pid":P,"session":"t084"}'
```

Use `width: 500, height: 480` for the small cells. Expected: readback bounds match the requested frame within
1 px (sheet min widths may temporarily enlarge the sheet to its own minimum; record it), no control is
clipped or unreachable, and each target in the flow is found after scrolling the Form to its section. For
small windows use `scroll` page steps or `get_window_state` screenshots to position the target before named
actions; record any target that cannot be reached as a defect rather than clicking pixels blindly.
`Narration and captions` is the edition picker (`English`/`Tiếng Anh`, `Tiếng Việt`); `Scene`, `Grade`,
`Preview Change…`, `Apply Change` and the scope message must all render in the matching UI language, with no
missing/truncated Vietnamese diacritics in the scene description, failure card or character canon text.

### Keyboard path

Run one EN/Dark/large keyboard-first pass after the pointer flow. `cua-driver` background key delivery may
refuse native Tab focus; if so, use `delivery_mode: "foreground"` for these keyboard steps only (the QA
runner is authorized for this window) and record the route used. Verify each control receives focus in a
logical order, focus is visible, no focus is lost in the sheet/form, and Return/Escape activate the intended
default/cancel action. Exact keyboard checks:

```json
{
  "session": "t084-kbd",
  "app": "CamStudio",
  "delivery_mode": "foreground",
  "steps": [
    {"wait_for": {"role": "button", "name": "Approve Up to 3 Calls"}},
    {"press_key": {"key": "return"}, "expect": [{"role": "button", "name": "Approve Up to 3 Calls", "gone": true}]}
  ],
  "observe": {"include_screenshot": false}
}
```

```json
{
  "session": "t084-kbd",
  "app": "CamStudio",
  "delivery_mode": "foreground",
  "steps": [
    {"wait_for": {"role": "button", "name": "Decline"}},
    {"press_key": {"key": "escape"}, "expect": [{"role": "button", "name": "Decline", "gone": true}]}
  ],
  "observe": {"include_screenshot": false}
}
```

```json
{
  "session": "t084-kbd",
  "app": "CamStudio",
  "delivery_mode": "foreground",
  "steps": [
    {"wait_for": {"role": "button", "name": "Accept scene candidate"}},
    {"press_key": {"key": "return"}, "expect": [{"role": "button", "name": "Accept scene candidate", "gone": true}]}
  ],
  "observe": {"include_screenshot": false}
}
```

```json
{
  "session": "t084-kbd",
  "app": "CamStudio",
  "delivery_mode": "foreground",
  "steps": [
    {"wait_for": {"role": "button", "name": "Discard scene candidate"}},
    {"press_key": {"key": "escape"}, "expect": [{"role": "button", "name": "Discard scene candidate", "gone": true}]}
  ],
  "observe": {"include_screenshot": false}
}
```

Expected: Return activates `Accept scene candidate` / `Approve Up to 3 Calls` / `Approve One Character Call` /
`Approve Character`; Escape activates `Discard scene candidate` / `Decline` / `Reject Proposal` / `Cancel`;
the matching sheet or candidate state changes as specified in Steps 1–7, and no provider call happens on a
declined/cancelled path. For Tab order, send one Tab per `run_steps` with `observe` and record the observed
focused row/identifier in sequence until the sheet/pane controls have all been visited; if background Tab
cannot be delivered and foreground is unavailable, record that exact gap in `ui-qa.md` (do not claim keyboard
coverage). Also verify Undo/Redo after Step 4 if using the scoped edit: after Undo the status shows
`Change undone. Choose Redo to reapply it.` (VI: `Đã hoàn tác thay đổi. Chọn Làm lại để áp dụng lại.`) and the accepted media is restored; record the actual AX text.

### VoiceOver / accessibility audit

`cua-driver` reads the AX tree, not spoken VoiceOver audio. For each step run a narrow AX snapshot and
verify the identifier/label/role rows in the selector table; if a human can enable VoiceOver, read the
sheet, preview label, description, findings/failure card, call counter, character form and canon row in
order and record that separately. At minimum require these AX facts: every interactive control has a
non-empty localized label, role, enabled state and the listed identifier; `camstudio.sceneShot.preview` is
an image whose label is the full `SceneDescription` (not model prose); `camstudio.sceneShot.description`
exposes the same localized description; failure card exposes both reason and recovery as one combined
accessible label; the approval sheets expose route, call cap, data rows and distinct Decline/Approve labels;
the character review form exposes all proposed values and separate Reject/Approve actions; dynamic call
counts are updated in the label. Example audit read (repeat per step and per language):

```bash
cua-driver call get_window_state '{"pid":P,"window_id":W,"query":"camstudio.sceneShot","include_screenshot":false,"max_elements":400,"session":"t084"}'
```

Expected rows include the identifiers `camstudio.sceneShot`, `camstudio.sceneShot.preview`,
`camstudio.sceneShot.description`, `camstudio.sceneShot.calls`, `camstudio.sceneShot.accept`,
`camstudio.sceneShot.discard`, `camstudio.sceneShot.failure` (on failure), and for sheets
`camstudio.sceneApproval.approve`/`.decline`/`.route`/`.cap` or `camstudio.characterApproval.*` /
`camstudio.characterReview.*`. Record any missing/duplicate/ambiguous label as a defect; do not claim spoken
VoiceOver traversal if it was not performed.

## Result handoff

The T084 runner records, in `specs/002-scene-dsl/evidence/ui-qa.md`: base commit, T052 commit and scene
entry-point commit, staged build path/bundle id, QA fixture host client-injection path and fake-route call
counts (proving zero live calls), evidence paths/screenshots for the shipping `Add Scene Shot` toolbar/menu
control and follow-up labels used, per-step AX observations and pass/fail/gap status including that
`camstudio.sceneShot.findingsEmpty` is discoverable in the document window (Review-4 finding 12), that the
document window embeds `SceneShotView` through the shipping control, any unavailable keyboard/VoiceOver
checks, and small-window/sheet-minimum behavior. Tick T084 in `tasks.md` only after all
required cells and gaps are recorded; this file is the plan, not the result.
