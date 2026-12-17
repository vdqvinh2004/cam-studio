# Document, UI and release contract

## Package v1

Declare `com.camstudio.project` only as the exported `.camstudio` package type in code and Info.plist.
Use `com.apple.package` and `public.content` conformance, `Editor` role, and `Owner` rank. Freeze
first-release type and `CamAppIdentity` together; planned app identity is `com.camstudio.CamStudio`,
repository `vdqvinh2004/cam-studio`, prefix/folder `CamStudio`, bundle `CamStudio.app`.

```text
<name>.camstudio/
  manifest.json                              # format version, project ID, head, episode index
  canon/<revision-id>.json                   # versioned facts, source and asset references
  episodes/<episode-id>/<revision-id>.json   # accepted brief, script, shots, editions, canon reference
  revisions/<revision-id>.json               # parent and refs for accepted snapshot
  assets/manifest.json                       # digest, type, provenance, export eligibility
  assets/sha256/<prefix>/<digest>.<ext>        # prefix = first 2 lowercase hex digits
```

Use immutable value snapshots. Bound wrapper traversal before decoding media: max 1,024 regular files,
4 MiB per JSON file, 256 MiB per media file and 1 GiB total admitted bytes for this slice. Treat all
package leaves as untrusted: reject symlinks/nonregular entries, path aliases, unrecognized layout,
wrong digests, invalid IDs and broken graph (including bad canon/media links), bad version, unsupported
or oversized decodes. Do not dereference stored URLs. Start new series with an accepted empty canon
snapshot. Package changes use coordinated save and a disk base check; give each published package
state a fresh save token in the manifest, even when undo/redo revisits the same head. Check the token
under the write coordination before replacement. Competing changes produce a user-visible conflict,
never last-writer-wins. Save a coherent snapshot or keep the old file. Job writes target staging,
never a mounted document path. Cancelling or closing a document revokes its generation epoch before
cleanup; reopening never automatically reissues a live job. A saved snapshot reopens offline with no
account, original source or installed pack.

`StudioCore` defines typed values, package manifest validation, accepted revisions and edit scope.
`CamStudio` owns `DocumentGroup`, native coordination, file wrapper/path boundary and per-document
commit. Start with FileWrapper adapters; if the wrapper API loads untrusted content before limits or
cannot support compare-before-replace, use coordinated bounded `DocumentReader`/`DocumentWriter`.
Do not lower the guard to fit the adapter. Register each accepted edit/canon change via document undo.

## UI and state

- New/Open/Save/Close/Undo/Redo use standard document commands and the focused window. Use
  `CamMenus.DocumentCommands` on `DocumentGroup`; wire About to `CamAbout.show`, Check for Updates
  to Updates, and Cmd-comma to CamKit Settings. Do not install `CamMenus.mainMenu` or duplicate
  Settings. Export uses the active document's last accepted cut. A busy document exposes progress
  and Cancel; another window's controls never mutate that document.
- The prompt view has original brief, optional photo import with rights declaration, provider choice
  and operation consent. Show preview, language edition, caption playback, and explicit export. Clear
  empty/loading/error states use accessible text, not color alone. Native stills fallback needs a
  deliberate selection and no additional cloud request.
- Edit review lists changed and retained scope, remote implications and confirmation. Canon review
  shows approved canon and competing proposal with separate approval/rejection; draft save is not approval.
- Settings: native Cmd-comma, General / Providers / Updates in that order, CamKit document-app variant,
  last pane restored, apply immediately. General ends with `CamAppSection` (Language, Launch at
  login; no show-in-menu-bar option or Quit). Native macOS menu labels use system language; app and
  kit-owned strings follow CamLanguage. Terms notice appears first run and under Providers with
  links to [Anthropic](https://www.anthropic.com/legal/consumer-terms), [OpenAI](https://openai.com/policies/terms-of-use/)
  and [OpenCode](https://opencode.ai/legal/terms-of-service). Use local status only on detection and a
  reason plus next step when unavailable. Verify English and Vietnamese accessibility labels and statuses.

## Update boundary

Set Info.plist `CamAppKind` to `document` and omit `LSUIElement` or set it to Boolean `false`. Use
`sh <pinned-camkit>/scripts/check-source.sh Sources` and `sh <pinned-camkit>/scripts/check-app.sh <App.app>`.
Never add an exempt or utility-app workaround. The update check queries metadata only (`per_page=5`, first eligible version tag) at most daily
by default. Persist user's opt-out. Require confirmation for download/restart and recheck safety just
before replacement. Shared update install cannot replace the current app while any document is
rendering, saving, recovering, or has unsafe pending work; defer without losing current progress.
`CamStudio-<version>-macos-arm64.zip` at root `CamStudio.app`, plus matching `.sha256` on GitHub HTTPS.
Require matching digest, strict signature, same signer leaf and bundle ID, and a newer exact tag-matching
bundle version. Leave the prior copy in `~/Library/Application Support/CamStudio/Update/previous/` for
manual rollback. No Developer ID claim; keep test fixture archives and isolated bundle targets separate.
