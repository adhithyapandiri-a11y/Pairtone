#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-..}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
command -v dmgbuild >/dev/null || { echo 'Install dmgbuild 2.0.0 in a virtual environment first.' >&2; exit 1; }
./build.sh "$tmp/Pairtone.app"
swift Packaging/Background.swift "$tmp"
dmgbuild -s Packaging/dmg.py -D app="$tmp/Pairtone.app" -D background="$tmp/install.png" Pairtone "$tmp/Pairtone.dmg"
hdiutil verify "$tmp/Pairtone.dmg"
ditto -c -k --keepParent "$tmp/Pairtone.app" "$tmp/Pairtone.zip"
mv "$tmp/Pairtone.dmg" "$tmp/Pairtone.zip" "$out/"
