#!/bin/sh
# Stage an app, ad-hoc signed unless CAMSTUDIO_SIGN_IDENTITY is set. Never install or launch it.
set -eu
cd "$(dirname "$0")/.."
app="$PWD/.build/app/CamStudio.app"
config=${CONFIGURATION:-debug}
case "$config" in debug|release) ;; *) echo 'CONFIGURATION must be debug or release' >&2; exit 2;; esac

kit=.build/checkouts/cam-kit
sdk=$(xcrun --sdk macosx --show-sdk-version)
swift build --disable-automatic-resolution --arch arm64 -c "$config" \
    -Xlinker -platform_version -Xlinker macos -Xlinker 27.0 -Xlinker "$sdk"
bin=$(swift build --disable-automatic-resolution --arch arm64 -c "$config" --show-bin-path)

# CamKit 0.9.0 infers the document kind from CamAppKind in Info.plist.
sh "$kit/scripts/check-source.sh" Sources
mkdir -p .build/app
stage=$(mktemp -d "$PWD/.build/app/.stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM
bundle="$stage/CamStudio.app"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$bin/CamStudio" "$contents/MacOS/CamStudio"
cp Sources/CamStudio/Info.plist "$contents/Info.plist"
cp Sources/StudioLoudness/COPYING.libebur128 "$contents/Resources/"
/usr/bin/ditto "$bin/CamKit_CamKit.bundle" "$contents/Resources/CamKit_CamKit.bundle"
/usr/bin/ditto "$bin/CamStudio_CamStudio.bundle" "$contents/Resources/CamStudio_CamStudio.bundle"
xcrun actool Sources/CamStudio/Resources/AppIcon.icon --compile "$contents/Resources" \
    --platform macosx --minimum-deployment-target 27.0 --app-icon AppIcon \
    --output-partial-info-plist "$stage/icon.plist"
plutil -lint "$contents/Info.plist"
# Replace the linker signature on the staging copy and seal the bundle resources.
codesign --force --sign "${CAMSTUDIO_SIGN_IDENTITY:--}" --options runtime --timestamp=none "$bundle"
codesign --verify --deep --strict "$bundle"
sh "$kit/scripts/check-app.sh" "$bundle"

if [ -e "$app" ]; then
    if /usr/sbin/lsof -t "$app/Contents/MacOS/CamStudio" >/dev/null 2>&1; then
        echo 'Close the staged CamStudio before rebuilding.' >&2
        exit 1
    fi
    mv "$app" "$stage/previous.app"
fi
if ! mv "$bundle" "$app"; then
    if [ -e "$stage/previous.app" ] && ! mv "$stage/previous.app" "$app"; then
        trap - EXIT
        printf 'Previous build preserved at %s\n' "$stage/previous.app" >&2
    fi
    exit 1
fi
printf 'Built %s\n' "$app"
