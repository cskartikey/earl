#!/bin/sh
# Builds a universal dist/Earl.app and dist/Earl-<version>.zip.
set -e
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Support/Earl-Info.plist)
APP=dist/Earl.app

# Two builds + lipo: a one-step universal build needs full Xcode.
swift build -c release --arch arm64 --product Earl
swift build -c release --arch x86_64 --product Earl

ICONSET=.build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
swift Support/make-icon.swift .build/icon-1024.png
for s in 16 32 128 256 512; do
    sips -z $s $s .build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) .build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/Earl" \
    .build/arm64-apple-macosx/release/Earl .build/x86_64-apple-macosx/release/Earl
cp Support/Earl-Info.plist "$APP/Contents/Info.plist"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signed so macOS remembers the Bluetooth permission.
codesign --force --sign - "$APP"

ZIP="dist/Earl-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Earl")) and $ZIP"
