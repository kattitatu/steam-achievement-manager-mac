#!/bin/zsh
# Builds "Steam Achievement Manager.app" into the build/ folder.
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Steam Achievement Manager.app"

# SwiftUI's macro plugin ships with Xcode, not the command line tools. Use Xcode's toolchain for this build only
# (this doesn't change your system-wide Xcode selection).
if [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

echo "Building…"
swift build -c release

echo "Creating the app icon…"
rm -rf build/AppIcon.iconset
mkdir -p build
swift Scripts/make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns

echo "Assembling the app bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/SAMMac" "$APP/Contents/MacOS/SAMMac"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature so macOS will run it. (No hardened runtime: the app loads Steam's own libraries.)
codesign --force --sign - "$APP"

echo "Done: $APP"
