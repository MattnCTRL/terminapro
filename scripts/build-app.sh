#!/bin/bash
# Builds build/TerminaPro.app from source.
#
#   SIGN_IDENTITY   Code signing identity. Defaults to the first Developer ID or Apple Development
#                   certificate in your keychain, or an ad-hoc signature if you have neither.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Building (release)"
swift build -c release
bin_dir=$(swift build -c release --show-bin-path)

app=build/TerminaPro.app
echo "==> Assembling $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$bin_dir/TerminaPro" "$app/Contents/MacOS/"
cp scripts/update.sh "$app/Contents/Resources/update.sh"

# Stamp the build with the commit it came from, so the updater can tell what is installed.
# A build from uncommitted work is marked "-dirty".
commit=unknown
build_number=1
if git rev-parse --git-dir >/dev/null 2>&1; then
    commit=$(git rev-parse HEAD)
    build_number=$(git rev-list --count HEAD)
    [ -n "$(git status --porcelain)" ] && commit="$commit-dirty"
fi
/usr/libexec/PlistBuddy -c "Add :TerminaProCommit string $commit" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$app/Contents/Info.plist"
echo "==> Version $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist") build $build_number ($commit)"

identity="${SIGN_IDENTITY:-}"
if [ -z "$identity" ]; then
    for kind in "Developer ID Application" "Apple Development"; do
        identity=$(security find-identity -v -p codesigning 2>/dev/null | sed -n "s/.*\"\($kind: .*\)\"/\1/p" | head -n 1)
        [ -n "$identity" ] && break
    done
fi

if [ -n "$identity" ]; then
    echo "==> Signing as: $identity"
else
    identity="-"
    echo "==> Signing ad hoc (no signing certificate found)"
    echo "    Note: macOS ties the permission to control Terminal to the signature, so with an"
    echo "    ad-hoc signature you will be asked again each time you rebuild."
fi
codesign --force --timestamp=none --sign "$identity" "$app"

echo "==> Built $app"
