#!/bin/bash
# Builds a sandboxed Lingo and uploads it to TestFlight with the Apple account signed in to Xcode.
# Usage: scripts/testflight.sh            build, archive and upload
#        scripts/testflight.sh archive    stop after making dist/Lingo.xcarchive
# Needs: an App Store Connect app record for app.terjemah.mac. TEAM_ID defaults to the team of
# your Apple Development certificate.
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM_ID="${TEAM_ID:-$(security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject -nameopt multiline | awk -F' = ' '/organizationalUnitName/ {print $2; exit}')}"
[[ -n "$TEAM_ID" ]] || { echo "Set TEAM_ID to your Apple Developer team ID."; exit 1; }

SANDBOX=1 scripts/build.sh
APP="dist/Lingo.app"
PLIST="$APP/Contents/Info.plist"

# A new build number for every upload: date.time, e.g. 261206.1530.
BUILD="$(date +%y%m%d).$((10#$(date +%H%M)))"
pb() { /usr/libexec/PlistBuddy -c "$1" "$PLIST" >/dev/null 2>&1 || true; }
pb "Set :CFBundleVersion $BUILD"
pb "Delete :ITSAppUsesNonExemptEncryption"; pb "Add :ITSAppUsesNonExemptEncryption bool false" # HTTPS only
# The build details Xcode would add, which App Store Connect checks.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
SDK_BUILD="$(xcrun --sdk macosx --show-sdk-build-version)"
XCODE_VERSION="$(xcodebuild -version | awk 'NR==1 {print $2}')"
XCODE_BUILD="$(xcodebuild -version | awk 'NR==2 {print $3}')"
IFS=. read -r XMAJ XMIN XPATCH <<<"$XCODE_VERSION"
for kv in "CFBundleSupportedPlatforms array" "CFBundleSupportedPlatforms:0 string MacOSX" \
          "DTPlatformName string macosx" "DTPlatformVersion string $SDK_VERSION" \
          "DTSDKName string macosx$SDK_VERSION" "DTSDKBuild string $SDK_BUILD" "DTPlatformBuild string $SDK_BUILD" \
          "DTXcode string $(printf '%d%d%d' "$XMAJ" "${XMIN:-0}" "${XPATCH:-0}")" "DTXcodeBuild string $XCODE_BUILD" \
          "DTCompiler string com.apple.compilers.llvm.clang.1_0" "BuildMachineOSBuild string $(sw_vers -buildVersion)"; do
    key="${kv%% *}"; [[ "$key" == *:* ]] || pb "Delete :$key"; pb "Add :$kv"
done
IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')"
codesign --force --deep --timestamp=none --entitlements Resources/Lingo.entitlements --sign "$IDENTITY" "$APP"

# Wrap it in an Xcode archive, so Xcode can sign it for the App Store and upload it.
ARCHIVE="dist/Lingo.xcarchive"
rm -rf "$ARCHIVE" dist/export
mkdir -p "$ARCHIVE/Products/Applications"
cp -R "$APP" "$ARCHIVE/Products/Applications/"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")"
cat > "$ARCHIVE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>ApplicationProperties</key>
    <dict>
        <key>ApplicationPath</key><string>Applications/Lingo.app</string>
        <key>Architectures</key><array><string>arm64</string></array>
        <key>CFBundleIdentifier</key><string>app.terjemah.mac</string>
        <key>CFBundleShortVersionString</key><string>$VERSION</string>
        <key>CFBundleVersion</key><string>$BUILD</string>
        <key>SigningIdentity</key><string>Apple Development</string>
        <key>Team</key><string>$TEAM_ID</string>
    </dict>
    <key>ArchiveVersion</key><integer>2</integer>
    <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
    <key>Name</key><string>Lingo</string>
    <key>SchemeName</key><string>Lingo</string>
</dict>
</plist>
PLIST
echo "Made $ARCHIVE (version $VERSION, build $BUILD)"
[[ "${1:-}" == "archive" ]] && exit 0

cat > dist/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>upload</string>
    <key>teamID</key><string>$TEAM_ID</string>
    <key>signingStyle</key><string>automatic</string>
    <key>testFlightInternalTestingOnly</key><true/>
    <key>uploadSymbols</key><false/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath dist/export \
    -exportOptionsPlist dist/ExportOptions.plist -allowProvisioningUpdates
echo "Uploaded build $BUILD. It shows in App Store Connect › TestFlight after Apple processes it."
