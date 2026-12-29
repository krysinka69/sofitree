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
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"
