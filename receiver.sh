#!/bin/bash
set -eu
cd "$(dirname "$0")"
target="${1:-../Pairtone Receiver.app}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
cp Receiver.plist "$target/Contents/Info.plist"
for arch in arm64 x86_64; do
    platform="$arch-apple-macosx14.2"
    clang++ -target "$platform" -c Output.mm -std=c++20 -O2 -fobjc-arc -o "$tmp/$arch.o"
    swiftc -target "$platform" -swift-version 5 -O -import-objc-header Relay.h Link.swift Receive.swift ReceiverApp.swift "$tmp/$arch.o" -lc++ -framework CoreAudio -o "$tmp/$arch"
done
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$target/Contents/MacOS/Pairtone Receiver"
./icon.sh "$target" "$tmp"
codesign --force --sign - --identifier local.pairtone.receiver "$target"
codesign --verify --strict --verbose=2 "$target"
