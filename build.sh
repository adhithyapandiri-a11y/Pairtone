#!/bin/bash
set -eu
cd "$(dirname "$0")"
target="${1:-../Pairtone.app}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export MACOSX_DEPLOYMENT_TARGET=14.2
args=(-O2 -std=c++20 -fobjc-arc)
frameworks=(-framework CoreAudio -framework Accelerate)
sources=(Shortcuts.swift Volume.swift AutoSync.swift Link.swift Sender.swift Receive.swift)
swiftc Shortcuts.swift Volume.swift AutoSync.swift AutoTests.swift -o "$tmp/auto-tests"
"$tmp/auto-tests"
clang++ Tests.mm "${args[@]}" -framework Foundation "${frameworks[@]}" -o "$tmp/tests"
"$tmp/tests"
for arch in arm64 x86_64; do
    platform="$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET"
    objects=("$tmp/Engine-$arch.o" "$tmp/Output-$arch.o")
    clang++ -target "$platform" "${args[@]}" -c Engine.mm -o "${objects[0]}"
    clang++ -target "$platform" "${args[@]}" -c Output.mm -o "${objects[1]}"
    common=(-target "$platform" -swift-version 5 -import-objc-header Engine.h "${sources[@]}" "${objects[@]}" -lc++ "${frameworks[@]}")
    if [[ "$arch" == "$(uname -m)" ]]; then
        swiftc "${common[@]}" LinkTests.swift -o "$tmp/link-tests"
        "$tmp/link-tests"
    fi
    swiftc "${common[@]}" -O Glass.swift main.swift -o "$tmp/$arch"
done
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
cp Info.plist "$target/Contents/"
binary="$target/Contents/MacOS/Pairtone"
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$binary"
for arch in arm64 x86_64; do lipo "$binary" -verify_arch "$arch"; done
./icon.sh "$target" "$tmp"
codesign --force --sign - --identifier local.pairtone.mac "$target"
codesign --verify --strict --verbose=2 "$target"
