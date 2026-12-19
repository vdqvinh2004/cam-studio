# Quickstart: qualify the SceneV1 agent CLI

These steps are for the implemented feature; this spec does not ship the binary or skill yet. Start with a disposable synthetic project, never a personal package or vendor account. Runtime checks and signed-build checks are separate from this document review.

## Spec Kit artifact check (works now)

From the repository root:

```sh
SPECIFY_FEATURE_DIRECTORY=specs/003-agent-cli-scenes \
  .specify/scripts/bash/check-prerequisites.sh --json --require-spec --require-tasks --include-tasks
```

Expect this directory and `research.md`, `data-model.md`, `contracts/`, `quickstart.md` and `tasks.md` in `AVAILABLE_DOCS`; the script also requires `spec.md` and `plan.md`. See the [separate owner decision](evidence/owner-gate.md) for Constitution 2.2.0.

## 1. Offline authoring loop (US1)

After implementation, run `swift build` and `swift test`. The `SceneCLIFlowTests` suite creates a saved bilingual fixture and supplies test-only released-style evidence with no account, network or agent required. For manual use, choose a saved disposable bilingual package, a matching SceneV1 candidate of a released style and a new output path. With the production catalog empty, expect `styleUnavailable` for new candidates; use the fixture suite for the passing path, not a release bypass.

From a physical working directory outside `.camstudio` (no symbolic links in the supplied paths), set `CLI` to the signed helper and `PKG` to the saved package path. Use harmless fixture context only; `jq` below is an example consumer, not a CamStudio dependency. Leave the app closed for this part.

```sh
ctx=$("$CLI" --json context "$PKG")
EPISODE=$(printf '%s\n' "$ctx" | jq -er '.result.target.episodeID')
SHOT=$(printf '%s\n' "$ctx" | jq -er '.result.shots[0].shotID')
"$CLI" --json scene schema --spec
"$CLI" --json scene validate "$PKG" --episode "$EPISODE" --shot "$SHOT" --scene ./candidate.json
"$CLI" --json scene lint "$PKG" --episode "$EPISODE" --shot "$SHOT" --scene - < ./candidate.json
"$CLI" --json render preview "$PKG" --episode "$EPISODE" --shot "$SHOT" --scene ./candidate.json \
  --out ./preview-en.png --time 0.5 --language en
"$CLI" --json render preview "$PKG" --episode "$EPISODE" --shot "$SHOT" --scene ./candidate.json \
  --out ./preview-vi.png --time 0.5 --language vi
```

Expect one `camstudio.v1` envelope per call, an advisory lint array, two 1080×1920 PNGs and unchanged package bytes. Repeat with an invalid candidate and with an existing output path: expect exit 3 and exit 5 respectively; neither attempt creates or replaces a PNG. Compare equivalent guarded native frames and run the existing SceneV1 bad-input corpus. A candidate can use accepted references, not invent script lines, claims, canon or assets.

## 2. Review exact acceptance (US2)

Open the disposable package in the matching app. Use a changed candidate and fresh saved context. The CLI waits while the user reviews its request in the app; there is no approval flag to edit, token to paste or provider to call.

```sh
ctx=$("$CLI" --json context "$PKG" --episode "$EPISODE")
BASE=$(printf '%s\n' "$ctx" | jq -er '.result.target.baseRevisionID')
SAVE_TOKEN=$(printf '%s\n' "$ctx" | jq -er '.result.target.saveToken')
"$CLI" --json scene accept "$PKG" --episode "$EPISODE" --shot "$SHOT" \
  --base "$BASE" --expect-token "$SAVE_TOKEN" --scene ./candidate.json
```

Choose **Decline** first: exit 5, no revision. Start a fresh request and choose **Approve Once** on the app's preview: expect `committed`, a new head and save token, and exactly one shot change. Repeat with the old witness: expect exit 4 and no reassignment. Repeat with a fresh witness and identical accepted scene: approve the no-op and expect `noChange` with the same head/token. Automated fixtures cover mismatched scope, expired/reused grants, concurrent writer, cancellation, pre-rename crash and a lost response/post-rename sync fault. For `publicationUnconfirmed` inspect `context` and the open document; don't retry blindly.

## 3. Observe reload and resolve conflicts (US3)

Verify the clean, idle document reflects acceptance without reopening or saving again. Use the reload fixture to publish an independently coordinated update while a second document has unsaved edits or is actively rendering/exporting; a dirty/busy document cannot itself grant a new request. Expect it to keep its work and show a conflict/pending notice. When busy work finishes, a clean document picks up the latest valid update. A dirty conflict remains latched until explicit resolution; test **Keep Editing**, **Save a Copy…** and **Reload from Disk…** with a fresh dirty fixture. A corrupt/newer-format replacement must not install. Test a local edit while an asynchronous reload is returning, and verify stale Save cannot overwrite disk.

## 4. Verify distribution, skill and unchanged one-click route (US4)

Inspect the staged and extracted release app: verify the nested `Contents/Helpers/camstudio` signature, architecture and identity against the enclosing app; verify the bundled skill bytes and run offline CLI smoke commands. Review and decline the native install screen before testing opt-in installation to a disposable home fixture. The user can also manually load the bundled skill in a local agent; for Codex explicit invocation is `$camstudio`. No shell/profile or provider configuration changes are required.

Walk the skill with stored replies and no agent vendor: user starts one shot, reviews the disclosure before context, validates, lints, previews and asks the user to approve inside the app. If the agent cannot view a PNG, it should show the path and pause for a human review, not claim visual inspection. When the proposal needs more than three authoring attempts, require user permission before any extra round. Refuse direct package edits or background runs. Run the existing in-app provider tests to prove the three-part gate, scene call cap, separate style release and cancellation remain unchanged.

Record native EN/VI, Light/Dark, keyboard/focus, VoiceOver and small/large/multi-window review and conflict results. Record actual preview/reload timing and memory, fixture results and signed-helper proof separately. Record any missing coverage. No live calls or agent/vendor compatibility claim are part of this quickstart.
