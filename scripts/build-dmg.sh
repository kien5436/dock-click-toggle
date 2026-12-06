#!/bin/zsh
set -eu

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$repo_dir/.build/DockClickToggle.app"
staging_dir="$repo_dir/.build/dmg-staging"
version="${DMG_VERSION:-$(git -C "$repo_dir" describe --tags --exact-match 2>/dev/null || git -C "$repo_dir" rev-parse --short HEAD 2>/dev/null || echo dev)}"
dmg_path="$repo_dir/.build/DockClickToggle-${version}.dmg"

"$repo_dir/scripts/build.sh" >/dev/null

rm -rf "$staging_dir"
mkdir -p "$staging_dir"
cp -R "$app_dir" "$staging_dir/DockClickToggle.app"

rm -f "$dmg_path"
/usr/bin/hdiutil create \
    -volname "DockClickToggle" \
    -srcfolder "$staging_dir" \
    -ov -format UDZO \
    "$dmg_path" >/dev/null

echo "$dmg_path"
