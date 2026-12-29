#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1:-} != --package-only ]]; then
    ./build.sh
fi
app=".build/Bloody DNS.app"
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
name="bloody-dns-$version-$(uname -m)"
mkdir -p .build/release
if [[ ! -x .build/dmg-env/bin/python ]]; then
    uv venv .build/dmg-env --python 3.12
fi
uv pip install --python .build/dmg-env/bin/python 'dmgbuild==2.0.0' 'ds-store==1.3.4' 'mac-alias==2.2.4'
swift Packaging/Background.swift
stage=$(mktemp -d "$PWD/.build/release/stage.XXXXXX")
mount="$stage/verify"
cleanup() {
    if [[ -d "$mount/Bloody DNS.app" ]]; then hdiutil detach "$mount"; fi
    rmdir "$mount" "$stage" 2>/dev/null || true
}
trap cleanup EXIT
image="$stage/$name.dmg"
.build/dmg-env/bin/dmgbuild -s Packaging/dmg.py "Bloody DNS" "$image"
hdiutil verify "$image"
mkdir -p "$mount"
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$image"
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/.DS_Store"
test -s "$mount/.background.tiff"
test ! -e "$mount/Permissions.html"
test "$(find "$mount" -mindepth 1 -maxdepth 1 ! -name '.*' | wc -l | tr -d " ")" = 2
codesign --verify --deep --strict "$mount/Bloody DNS.app"
cmp "$app/Contents/MacOS/bloody-dns" "$mount/Bloody DNS.app/Contents/MacOS/bloody-dns"
cmp "$app/Contents/Frameworks/libBloody.dylib" "$mount/Bloody DNS.app/Contents/Frameworks/libBloody.dylib"
hdiutil detach "$mount"
mv "$image" .build/release/
(cd .build/release && shasum -a 256 "$name.dmg" > "$name.dmg.sha256" && shasum -a 256 -c "$name.dmg.sha256")
echo "Verified .build/release/$name.dmg"
