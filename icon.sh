#!/bin/bash
set -eu
target="$1"
tmp="$2"
mkdir -p "$tmp/Pairtone.iconset"
swift Icon.swift "$tmp/icon.png"
for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$tmp/icon.png" --out "$tmp/Pairtone.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z "$((s*2))" "$((s*2))" "$tmp/icon.png" --out "$tmp/Pairtone.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$tmp/Pairtone.iconset" -o "$target/Contents/Resources/Pairtone.icns"
