#!/usr/bin/env bash
# For each installer in DIST, writes the archive the app's updater downloads and a signed feed for it:
#   vexmail-update-<kind>.zip and feed-<kind>.json
# Usage: VXRELEASE=<vxrelease> UPDATE_KEY=<secret key file> scripts/make_update_feeds.sh DIST VERSION
# BASE_URL overrides where the archives are downloaded from (for testing).
set -euo pipefail

DIST="${1:?usage: make_update_feeds.sh DIST VERSION}"
VERSION="${2:?usage: make_update_feeds.sh DIST VERSION}"
: "${VXRELEASE:?set VXRELEASE to the vxrelease tool}"
: "${UPDATE_KEY:?set UPDATE_KEY to the secret key file}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RELEASES="https://github.com/thomasgoossen04/VexMail/releases"
BASE_URL="${BASE_URL:-$RELEASES/download/v$VERSION}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

made=0
# kind, target OS, target architecture, installer file pattern
while read -r kind os arch pattern; do
    file="$(find "$DIST" -maxdepth 1 -type f -name "$pattern" | head -n1)"
    if [ -z "$file" ]; then
        echo "[update-feeds] no $kind installer ($pattern): no feed for it"
        continue
    fi
    rm -rf "$WORK/content"
    mkdir -p "$WORK/content"
    cp "$file" "$WORK/content/"
    zip="vexmail-update-$kind.zip"
    "$VXRELEASE" pack "$WORK/content" --out "$DIST/$zip"
    cat > "$DIST/release-$kind.toml" <<TOML
product = "vexmail-$kind"
channel = "stable"
version = "$VERSION"
# A release re-signs the feed; after two years without one, clients stop believing it.
expires_days = 730
notes_url = "$RELEASES/tag/v$VERSION"

[[asset]]
os = "$os"
arch = "$arch"
file = "$zip"
url = "$BASE_URL/$zip"
TOML
    "$VXRELEASE" sign "$DIST/release-$kind.toml" --key "$UPDATE_KEY" --out "$DIST/feed-$kind.json"
    rm "$DIST/release-$kind.toml"
    # Against the public key compiled into the app: a wrong secret key fails the release here.
    "$VXRELEASE" verify "$DIST/feed-$kind.json" --keyring "$ROOT/packaging/update-keys.json" --files "$DIST"
    made=$((made + 1))
done <<'KINDS'
arch linux x86_64 *.pkg.tar.zst
deb linux x86_64 *.deb
rpm linux x86_64 *.rpm
appimage linux x86_64 *.AppImage
windows windows x86_64 *-setup.exe
macos macos aarch64 *.dmg
KINDS

[ "$made" -gt 0 ] || { echo "[update-feeds] no installers in $DIST" >&2; exit 1; }
