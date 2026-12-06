#!/usr/bin/env bash
# Fetches the pinned godot-sqlite release and unpacks every platform's libraries
# into client/addons/godot-sqlite (for local runs on platforms other than Linux
# x86_64). CI and a fresh clone do not need this: the Linux x86_64 libraries are
# vendored. See client/addons/godot-sqlite/VENDORED.md. Do not commit the output.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
. "$root/tools/versions.env"

url="https://github.com/2shady4u/godot-sqlite/releases/download/${GODOT_SQLITE_VERSION}/addons.zip"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

curl -fsSL "$url" -o "$tmp/addons.zip"
actual="$(sha256sum "$tmp/addons.zip" 2>/dev/null | cut -d' ' -f1 || shasum -a 256 "$tmp/addons.zip" | cut -d' ' -f1)"
if [ "$actual" != "$GODOT_SQLITE_SHA256" ]; then
  echo "godot-sqlite addons.zip sha256 mismatch: got $actual, want $GODOT_SQLITE_SHA256" >&2
  exit 1
fi
unzip -q "$tmp/addons.zip" -d "$tmp/x"
dest="$root/client/addons/godot-sqlite"
mkdir -p "$dest/bin"
cp -R "$tmp/x/addons/godot-sqlite/bin/." "$dest/bin/"
cp "$tmp/x/addons/godot-sqlite/gdsqlite.gdextension" "$dest/gdsqlite.gdextension"
echo "godot-sqlite ${GODOT_SQLITE_VERSION} unpacked into $dest (all platforms; do not commit)"
