#!/bin/zsh
# Builds build/ClaudeStrip.app (Apple Silicon + Intel) and build/ClaudeStrip.dmg.
set -e
cd "$(dirname "$0")/.."
VERSION="${VERSION:-1.1.0}"
APP=build/ClaudeStrip.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/tmp

# Binary
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos13.0 -o build/tmp/ClaudeStrip-$arch Sources/main.swift
done
lipo -create -output "$APP/Contents/MacOS/ClaudeStrip" build/tmp/ClaudeStrip-*

# Icon
ICONSET=build/tmp/AppIcon.iconset && mkdir -p $ICONSET
swift scripts/make-icon.swift build/tmp/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/tmp/icon.png --out $ICONSET/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/tmp/icon.png --out $ICONSET/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $ICONSET -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.lucagrp06.claudestrip</string>
  <key>CFBundleName</key><string>ClaudeStrip</string>
  <key>CFBundleDisplayName</key><string>ClaudeStrip</string>
  <key>CFBundleExecutable</key><string>ClaudeStrip</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"

# Disk image: drag ClaudeStrip into Applications
DMG_SRC=build/tmp/dmg && mkdir -p $DMG_SRC
cp -R "$APP" $DMG_SRC/ && ln -s /Applications $DMG_SRC/Applications
hdiutil create -volname ClaudeStrip -srcfolder $DMG_SRC -ov -format UDZO build/ClaudeStrip.dmg >/dev/null
rm -rf build/tmp
echo "Built $APP and build/ClaudeStrip.dmg"
