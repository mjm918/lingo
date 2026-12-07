#!/bin/bash
# Makes the installer: Lingo-<version>.dmg. Opening it shows a window with Lingo and
# a shortcut to the Applications folder, to drag Lingo onto.
# Usage: scripts/make-dmg.sh [version]     (run scripts/build.sh first)
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/Lingo.app"
[ -d "$APP" ] || { echo "No $APP. Run scripts/build.sh first." >&2; exit 1; }
VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")}"
DMG="Lingo-$VERSION.dmg"

WORK="$(mktemp -d)"
cleanup() {
    hdiutil detach "$WORK/disk" -quiet -force 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

# What the window holds.
mkdir "$WORK/content"
ditto "$APP" "$WORK/content/Lingo.app"
ln -s /Applications "$WORK/content/Applications"
# Finder keeps a window's size and where its icons sit in a file called .DS_Store.
# Resources/Installer.DS_Store is that file, made once: a 660 by 400 window, big icons,
# "Lingo.app" on the left and "Applications" on the right. It goes by those two names.
# To change the look: open a copy of the installer that can be written to, arrange the
# window in Finder, and copy its .DS_Store back over Resources/Installer.DS_Store.
cp Resources/Installer.DS_Store "$WORK/content/.DS_Store"
# The disk shows Lingo's icon, not a plain white drive.
cp Resources/AppIcon.icns "$WORK/content/.VolumeIcon.icns"

# First a disk that can still be written to: "this disk has its own icon" is a mark on
# the disk itself, and can only be set once the disk exists.
hdiutil create -quiet -srcfolder "$WORK/content" -volname Lingo -fs HFS+ -format UDRW "$WORK/draft.dmg"
mkdir "$WORK/disk"
hdiutil attach "$WORK/draft.dmg" -quiet -nobrowse -noautoopen -mountpoint "$WORK/disk"
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$WORK/disk"
# macOS may leave its own notes on a disk it can write to. They are not ours to ship.
rm -rf "$WORK/disk/.fseventsd" "$WORK/disk/.Trashes"
hdiutil detach "$WORK/disk" -quiet

# Then the file people download: squeezed, and read-only.
rm -f "$DMG"
hdiutil convert "$WORK/draft.dmg" -quiet -format UDZO -imagekey zlib-level=9 -o "$DMG"
echo "Made $DMG"
