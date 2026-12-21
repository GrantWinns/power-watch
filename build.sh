#!/bin/zsh
# Builds "Power Watch.app" (Apple Silicon + Intel) and installs it into ~/Applications.
#   zsh ./build.sh            build + install locally
#   zsh ./build.sh --no-install  build only (used by package.sh)
set -euo pipefail
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
cd "${0:A:h}"
export CLANG_MODULE_CACHE_PATH=${CLANG_MODULE_CACHE_PATH:-"$PWD/.swift-module-cache"}

VERSION=$(cat VERSION)
APP="build/Power Watch.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset

# Icon
xcrun swiftc -O Tools/MakeIcon.swift -o build/makeicon
build/makeicon build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d build/icon-1024.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# Sign the nested executable first. The app embeds its exact digest for setup.
/bin/zsh ./Backpack/build.sh

# App: one binary for each chip, joined into a universal binary
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -parse-as-library -target $arch-apple-macos14.0 \
    Sources/*.swift build/BackpackDigest.swift -o build/PowerWatch-$arch
done
lipo -create build/PowerWatch-arm64 build/PowerWatch-x86_64 -output "$APP/Contents/MacOS/PowerWatch"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Power Watch</string>
  <key>CFBundleDisplayName</key><string>Power Watch</string>
  <key>CFBundleIdentifier</key><string>local.powerwatch</string>
  <key>CFBundleExecutable</key><string>PowerWatch</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>local.powerwatch.control</string>
    <key>CFBundleURLSchemes</key><array><string>powerwatch</string></array>
  </dict></array>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
PLIST

# Command-line control (see README, "Remote control")
/usr/bin/install -m 755 Tools/powerwatch "$APP/Contents/Resources/powerwatch"

# Ad-hoc signature (no Apple Developer ID). Required for the app to launch on Apple Silicon.
codesign --force --options runtime -s - "$APP"
codesign --verify --deep --strict "$APP"

[[ "${1:-}" == "--no-install" ]] && { echo "Built: $APP"; exit 0; }

# Install
pkill -x PowerWatch 2>/dev/null && sleep 1 || true
rm -rf ~/Applications/"Power Watch.app"
cp -R "$APP" ~/Applications/
# Tell macOS about the powerwatch:// links now (it can take a while to see a new app).
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f ~/Applications/"Power Watch.app" 2>/dev/null || true
echo "Installed: ~/Applications/Power Watch.app"
