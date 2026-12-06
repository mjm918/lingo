#!/bin/bash
# Builds Lingo.app. Usage: scripts/build.sh [install]
#   install  copies the app to ~/Applications and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64

APP="dist/Lingo.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Terjemah "$APP/Contents/MacOS/Lingo"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Release builds pass VERSION (like 0.3.0) and BUILD_NUMBER.
[[ -n "${VERSION:-}" ]] && /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
[[ -n "${BUILD_NUMBER:-}" ]] && /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Resource bundles from Swift packages must sit in Contents/Resources.
for bundle in .build/release/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

# Sign with a stable identity so macOS keeps the Accessibility and Screen Recording
# permissions between rebuilds. SIGN_IDENTITY picks one (CI uses a self-signed certificate).
# Falls back to ad-hoc signing (permissions reset each build).
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
# SANDBOX=1 signs it with the App Sandbox, as TestFlight builds are (scripts/testflight.sh).
ENTITLEMENTS=()
[[ "${SANDBOX:-}" == "1" ]] && ENTITLEMENTS=(--entitlements Resources/Lingo.entitlements)
codesign --force --deep --timestamp=none ${ENTITLEMENTS[@]+"${ENTITLEMENTS[@]}"} --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with: ${IDENTITY:-ad-hoc})"

if [[ "${1:-}" == "install" ]]; then
    pkill -x Lingo 2>/dev/null || true
    pkill -x Terjemah 2>/dev/null || true   # the app's old name
    sleep 1
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/Terjemah.app" "$HOME/Applications/Lingo.app"
    cp -R "$APP" "$HOME/Applications/"
    open "$HOME/Applications/Lingo.app"
    echo "Installed to ~/Applications/Lingo.app and opened it."
fi
