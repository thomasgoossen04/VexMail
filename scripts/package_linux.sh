#!/usr/bin/env bash
# Builds the Linux installers (.deb, .rpm, Arch .pkg.tar.zst) and the AppImage into dist/.
# Run after `vmm build --release --target linux`. Needs patchelf, nfpm and appimagetool
# ($NFPM and $APPIMAGETOOL override the PATH lookup).
set -euo pipefail
cd "$(dirname "$0")/.."

export VERSION="$(sed -n 's/^version = "\([^"]*\)"/\1/p' vmm.toml | head -n1)"
BUILD="target/x86_64-linux-gnu.2.28/release"
STAGE="dist/linux"
rm -rf "$STAGE" dist/VexMail.AppDir
mkdir -p "$STAGE"
install -m755 "$BUILD/VexMail" "$STAGE/VexMail"
install -m644 "$BUILD/libai_bridge.so" "$STAGE/libai_bridge.so"
# Resolve libai_bridge.so from the program's own directory, wherever it is installed.
patchelf --set-rpath '$ORIGIN' "$STAGE/VexMail"

NFPM="${NFPM:-nfpm}"
for format in deb rpm archlinux; do
    "$NFPM" package -f packaging/linux/nfpm.yaml -p "$format" -t dist/
done

APPDIR="dist/VexMail.AppDir"
mkdir -p "$APPDIR/usr/bin"
cp "$STAGE/VexMail" "$STAGE/libai_bridge.so" "$APPDIR/usr/bin/"
ln -s usr/bin/VexMail "$APPDIR/AppRun"
sed 's/^Exec=vexmail$/Exec=VexMail/' packaging/linux/vexmail.desktop > "$APPDIR/vexmail.desktop"
cp packaging/linux/vexmail.png "$APPDIR/vexmail.png"
cp packaging/linux/vexmail.png "$APPDIR/.DirIcon"
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 "${APPIMAGETOOL:-appimagetool}" --no-appstream \
    "$APPDIR" "dist/VexMail-${VERSION}-x86_64.AppImage"
rm -rf "$APPDIR" "$STAGE"
