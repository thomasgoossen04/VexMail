#!/usr/bin/env bash
# Builds dist/VexMail-<version>-windows-x86_64-setup.exe. Run after
# `vmm build --release --target windows`. Needs python3 and makensis ($MAKENSIS overrides the PATH lookup).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/^version = "\([^"]*\)"/\1/p' vmm.toml | head -n1)"
BUILD="target/x86_64-windows-gnu/release"
STAGE="dist/windows"
rm -rf "$STAGE"
mkdir -p "$STAGE"
# VexMail.exe opens no console window; VexMail-cli.exe is for `auth set-password` and `--web`.
python3 scripts/pe_subsystem.py gui "$BUILD/VexMail.exe" "$STAGE/VexMail.exe"
python3 scripts/pe_subsystem.py console "$BUILD/VexMail.exe" "$STAGE/VexMail-cli.exe"
cp "$BUILD/ai_bridge.dll" "$STAGE/"

# makensis resolves relative paths against the script's directory, so build from inside the stage.
cp packaging/windows/installer.nsi packaging/windows/vexmail.ico "$STAGE/"
"${MAKENSIS:-makensis}" -V2 -DVERSION="$VERSION" \
    -DOUTFILE="../VexMail-${VERSION}-windows-x86_64-setup.exe" "$STAGE/installer.nsi"
rm -rf "$STAGE"
