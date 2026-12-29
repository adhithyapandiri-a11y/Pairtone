#!/bin/bash
# Print the path to a verified Sparkle distribution. Keep binaries out of git.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.1
sha=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
mkdir -p .build
archive=".build/Sparkle-$version.tar.xz"
tmp="$(mktemp -d .build/sparkle.XXXXXXXX)"
trap 'rm -rf "$tmp"' EXIT
if [[ ! -f "$archive" ]]; then
    curl --fail --silent --show-error --location --proto '=https' --retry 3 \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$tmp/download"
    echo "$sha  $tmp/download" | shasum -a 256 -c - >&2
    mv "$tmp/download" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c - >&2
mkdir "$tmp/dist"
tar -xf "$archive" -C "$tmp/dist" ./Sparkle.framework ./bin ./LICENSE
codesign --verify --deep --strict --all-architectures "$tmp/dist/Sparkle.framework"
dest="$PWD/.build/sparkle-$version"
rm -rf "$dest"
mv "$tmp/dist" "$dest"
echo "$dest"
