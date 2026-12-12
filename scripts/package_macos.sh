#!/usr/bin/env bash
# Builds dist/VexMail-<version>-macos-aarch64.dmg (drag VexMail.app onto Applications). Run on a Mac
# after `vmm build --release`. The app is ad-hoc signed, not notarized.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/^version = "\([^"]*\)"/\1/p' vmm.toml | head -n1)"
BUILD="$(dirname "$(find target -type f -name VexMail -path '*release*' | head -n1)")"
ROOT="dist/dmg"
APP="$ROOT/VexMail.app/Contents"
rm -rf "$ROOT"
mkdir -p "$APP/MacOS" "$APP/Resources"
cp "$BUILD/VexMail" "$BUILD/libai_bridge.dylib" "$APP/MacOS/"
install_name_tool -add_rpath @executable_path "$APP/MacOS/VexMail" 2>/dev/null || true
sed "s/@VERSION@/$VERSION/g" packaging/macos/Info.plist > "$APP/Info.plist"

ICONSET="dist/vexmail.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256; do
    sips -z $size $size packaging/linux/vexmail.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Resources/vexmail.icns"

codesign --force --deep --sign - "$ROOT/VexMail.app"
ln -s /Applications "$ROOT/Applications"
hdiutil create -volname VexMail -srcfolder "$ROOT" -ov -format UDZO "dist/VexMail-${VERSION}-macos-aarch64.dmg"
rm -rf "$ROOT" "$ICONSET"
