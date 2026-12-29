#!/bin/sh
# Makes the download for a GitHub release: .build/dist/Sofitree.dmg, for Apple
# silicon and Intel Macs.
set -e
cd "$(dirname "$0")"
DIST=.build/dist
APP=$DIST/image/Sofitree.app
rm -rf "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# The command line tools build one processor type at a time.
build() {
  swift build -c release --product Sofitree --triple "$1-apple-macosx14.0" \
    --scratch-path ".build/dist-$1" > "$DIST/$1.log" 2>&1 || { cat "$DIST/$1.log"; return 1; }
}
build arm64 & ARM=$!
build x86_64 & INTEL=$!
wait $ARM
wait $INTEL
lipo -create -output "$APP/Contents/MacOS/Sofitree" \
  .build/dist-arm64/out/Products/Release/Sofitree \
  .build/dist-x86_64/out/Products/Release/Sofitree

# A build keeps the paths of its source files, home folder included. Take them
# out, and stop if one is left.
strip -S -x "$APP/Contents/MacOS/Sofitree"
if LC_ALL=C grep -aqF -e "$HOME" -e "$(id -un)" "$APP/Contents/MacOS/Sofitree"; then
  echo "The app still contains your home folder or user name" >&2
  exit 1
fi

swift make-icon.swift .build/Sofitree.iconset
iconutil -c icns .build/Sofitree.iconset -o "$APP/Contents/Resources/Sofitree.icns"
cp Info.plist "$APP/Contents/Info.plist"
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

ln -s /Applications "$DIST/image/Applications"
hdiutil create -quiet -volname Sofitree -srcfolder "$DIST/image" -format UDZO "$DIST/Sofitree.dmg"
echo "Built $DIST/Sofitree.dmg"
