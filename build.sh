#!/bin/sh
# Builds Sofitree.app next to this script.
set -e
cd "$(dirname "$0")"
swift build -c release --product Sofitree
APP=Sofitree.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# A fresh file, not an overwrite, so a copy that is open right now keeps running.
rm -f "$APP/Contents/MacOS/Sofitree"
cp .build/release/Sofitree "$APP/Contents/MacOS/Sofitree"
if [ ! -f "$APP/Contents/Resources/Sofitree.icns" ]; then
  swift make-icon.swift .build/Sofitree.iconset
  iconutil -c icns .build/Sofitree.iconset -o "$APP/Contents/Resources/Sofitree.icns"
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.krysinka69.sofitree</string>
  <key>CFBundleName</key><string>Sofitree</string>
  <key>CFBundleExecutable</key><string>Sofitree</string>
  <key>CFBundleIconFile</key><string>Sofitree</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Folder</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>None</string>
    <key>LSItemContentTypes</key><array><string>public.folder</string></array>
  </dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"
