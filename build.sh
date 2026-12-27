#!/bin/bash
set -eu
cd "$(dirname "$0")"
target="${1:-../Pairtone.app}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export MACOSX_DEPLOYMENT_TARGET=14.2
args=(-O2 -std=c++20 -fobjc-arc -framework Foundation -framework CoreAudio -framework Accelerate)
swiftc Shortcuts.swift Volume.swift AutoSync.swift AutoTests.swift -o "$tmp/auto-tests"
"$tmp/auto-tests"
clang++ Tests.mm "${args[@]}" -o "$tmp/tests"
"$tmp/tests"
clang++ -c Engine.mm -std=c++20 -O2 -fobjc-arc -o "$tmp/Engine.o"
swiftc -swift-version 5 -O -import-objc-header Engine.h Shortcuts.swift Volume.swift AutoSync.swift Glass.swift main.swift "$tmp/Engine.o" -lc++ -framework CoreAudio -framework Accelerate -o "$tmp/Pairtone"
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources" "$tmp/Pairtone.iconset"
cp Info.plist "$target/Contents/"
cp "$tmp/Pairtone" "$target/Contents/MacOS/"
swift Icon.swift "$tmp/icon.png"
for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$tmp/icon.png" --out "$tmp/Pairtone.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z "$((s*2))" "$((s*2))" "$tmp/icon.png" --out "$tmp/Pairtone.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$tmp/Pairtone.iconset" -o "$target/Contents/Resources/Pairtone.icns"
codesign --force --sign - --identifier local.pairtone.mac "$target"
codesign --verify --strict --verbose=2 "$target"
