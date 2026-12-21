#!/bin/zsh
# Builds the app and packages it as a drag-to-install disk image: dist/PowerWatch-<version>.dmg
set -euo pipefail
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
cd "${0:A:h}"

zsh ./build.sh --no-install
VERSION=$(cat VERSION)
NAME="Power Watch"
DMG="dist/PowerWatch-$VERSION.dmg"
STAGE=build/dmg
RW=build/rw.dmg

rm -rf "$STAGE" dist "$RW" && mkdir -p "$STAGE" dist
cp -R "build/$NAME.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "Packaging/How to open.txt" "$STAGE/"

# Window background (1x + 2x in one TIFF), in a hidden folder.
mkdir -p "$STAGE/.background"
xcrun swiftc -O Tools/MakeDMGBackground.swift -o build/makedmgbg
build/makedmgbg build/dmg-bg.png 1
build/makedmgbg build/dmg-bg@2x.png 2
tiffutil -cathidpicheck build/dmg-bg.png build/dmg-bg@2x.png -out "$STAGE/.background/background.tiff" 2>/dev/null

# Writable image first, so Finder can lay out the window.
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"
MOUNT=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk -F'\t' '/\/Volumes\// {print $NF}')

osascript <<OSA || echo "warning: Finder layout skipped"
tell application "Finder"
  tell disk "$NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 760, 528}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "$NAME.app" of container window to {140, 150}
    set position of item "Applications" of container window to {420, 150}
    set position of item "How to open.txt" of container window to {280, 268}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA

sync
hdiutil detach -quiet "$MOUNT"
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$RW"
echo "Disk image: $DMG ($(du -h "$DMG" | cut -f1))"
