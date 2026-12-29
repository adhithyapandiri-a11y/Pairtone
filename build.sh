#!/bin/bash
set -eu
cd "$(dirname "$0")"
target="${1:-../Pairtone.app}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
sparkle="$(./Packaging/sparkle.sh)"
export MACOSX_DEPLOYMENT_TARGET=14.2
export CARGO_TARGET_DIR="$PWD/Pairing/target"
export RUSTFLAGS="--remap-path-prefix=$HOME=/home/build --remap-path-prefix=$PWD=/src"
cargo build --manifest-path Pairing/Cargo.toml --locked --release --target aarch64-apple-darwin --target x86_64-apple-darwin
args=(-O2 -std=c++20 -fobjc-arc)
frameworks=(-framework CoreAudio -framework Accelerate)
sources=(Shortcuts.swift Volume.swift AutoSync.swift Link.swift WebHost.swift Sender.swift Receive.swift)
swiftc Shortcuts.swift Volume.swift AutoSync.swift AutoTests.swift -o "$tmp/auto-tests"
"$tmp/auto-tests"
clang++ Tests.mm "${args[@]}" -framework Foundation "${frameworks[@]}" -o "$tmp/tests"
"$tmp/tests"
for arch in arm64 x86_64; do
    platform="$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET"
    objects=("$tmp/Engine-$arch.o" "$tmp/Output-$arch.o")
    clang++ -target "$platform" "${args[@]}" -c Engine.mm -o "${objects[0]}"
    clang++ -target "$platform" "${args[@]}" -c Output.mm -o "${objects[1]}"
    rustarch="$arch"
    if [[ "$arch" == "arm64" ]]; then rustarch=aarch64; fi
    pairing="Pairing/target/$rustarch-apple-darwin/release/libpairtone_pairing.a"
    common=(-target "$platform" -swift-version 5 -import-objc-header Engine.h "${sources[@]}" "$pairing" -lc++ "${frameworks[@]}")
    if [[ "$arch" == "$(uname -m)" ]]; then
        clang++ -target "$platform" "${args[@]}" -DPAIRTONE_TEST -c Engine.mm -o "$tmp/TestEngine.o"
        swiftc -Xcc -DPAIRTONE_TEST "${common[@]}" "$tmp/TestEngine.o" "${objects[1]}" LinkTests.swift -o "$tmp/link-tests"
        "$tmp/link-tests"
    fi
    swiftc "${common[@]}" "${objects[@]}" -F "$sparkle" -framework Sparkle \
        -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' -O Glass.swift main.swift -o "$tmp/$arch"
done
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
mkdir -p "$target/Contents/Frameworks"
ditto "$sparkle/Sparkle.framework" "$target/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$target/Contents/Resources/SparkleLicense.txt"
cp Info.plist "$target/Contents/"
cp ThirdPartyNotices.txt "$target/Contents/Resources/"
binary="$target/Contents/MacOS/Pairtone"
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$binary"
for arch in arm64 x86_64; do lipo "$binary" -verify_arch "$arch"; done
./icon.sh "$target" "$tmp"
codesign --force --sign - --identifier local.pairtone.mac "$target"
codesign --verify --deep --strict --all-architectures --verbose=2 "$target"
