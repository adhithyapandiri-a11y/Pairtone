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
clang++ -c Output.mm -std=c++20 -O2 -fobjc-arc -o "$tmp/Output.o"
swiftc -swift-version 5 -import-objc-header Engine.h Shortcuts.swift Volume.swift Link.swift Sender.swift Receive.swift LinkTests.swift "$tmp/Engine.o" "$tmp/Output.o" -lc++ -framework CoreAudio -framework Accelerate -o "$tmp/link-tests"
"$tmp/link-tests"
swiftc -swift-version 5 -O -import-objc-header Engine.h Shortcuts.swift Volume.swift AutoSync.swift Link.swift Sender.swift Glass.swift main.swift "$tmp/Engine.o" -lc++ -framework CoreAudio -framework Accelerate -o "$tmp/Pairtone"
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources" "$tmp/Pairtone.iconset"
cp Info.plist "$target/Contents/"
cp "$tmp/Pairtone" "$target/Contents/MacOS/"
./icon.sh "$target" "$tmp"
codesign --force --sign - --identifier local.pairtone.mac "$target"
codesign --verify --strict --verbose=2 "$target"
