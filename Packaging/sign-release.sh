#!/bin/bash
# Run only on the publisher's Mac after package.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(cd "${1:-..}" && pwd)"
tools="$(./Packaging/sparkle.sh)/bin"
account=local.pairtone.mac.updates
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
prefix="https://github.com/adhithyapandiri-a11y/Pairtone/releases/download/v$version/"
if [[ "$("$tools/generate_keys" --account "$account" -p)" != "$(plutil -extract SUPublicEDKey raw Info.plist)" ]]; then
    echo "Missing or mismatched Pairtone signing key." >&2
    exit 1
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Use one archive so Sparkle never picks the DMG instead of the ZIP.
mkdir "$tmp/feed"
cp "$out/Pairtone.zip" "$tmp/feed/"
ditto -x -k "$tmp/feed/Pairtone.zip" "$tmp/check"
app="$tmp/check/Pairtone.app"
codesign --verify --deep --strict --all-architectures "$app"
cmp Info.plist "$app/Contents/Info.plist"
"$tools/generate_appcast" --account "$account" --download-url-prefix "$prefix" "$tmp/feed"
feed="$tmp/feed/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$feed"
signature="$(python3 - "$feed" "$prefix" <<'PY'
import os, plistlib, sys, xml.etree.ElementTree as ET
with open("Info.plist", "rb") as f:
    info = plistlib.load(f)
channel = ET.parse(sys.argv[1]).find("channel")
sparkle = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
item, = channel.findall("item")
archive, = item.findall("enclosure")
if (channel.findtext(sparkle+"bundleIdentifier") != info["CFBundleIdentifier"]
    or item.findtext(sparkle+"version") != info["CFBundleVersion"]
    or item.findtext(sparkle+"shortVersionString") != info["CFBundleShortVersionString"]
    or archive.get("url") != sys.argv[2]+"Pairtone.zip"
    or int(archive.get("length")) != os.path.getsize(os.path.join(os.path.dirname(sys.argv[1]), "Pairtone.zip"))):
    sys.exit("The update feed does not match this release.")
print(archive.attrib[sparkle+"edSignature"])
PY
)"
"$tools/sign_update" --account "$account" --verify "$out/Pairtone.zip" "$signature"
mv "$feed" "$out/appcast.xml"
(cd "$out" && shasum -a 256 Pairtone.dmg Pairtone.zip appcast.xml >SHA256SUMS.txt)
