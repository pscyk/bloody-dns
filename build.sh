#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
target="$(uname -m)-apple-macosx15.0"
destination=".build/Bloody DNS.app"
stage=$(mktemp -d "$PWD/.build/bundle.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Bloody DNS.app"
common=(-swift-version 5 -target "$target" -parse-as-library -import-objc-header .build/Core.h .build/libBloody.dylib)
bridge=(Sources/{PlainDNS,Engine,Monitor,Probe,Bridge}.swift)
(
    cd Core
    blood pkg fetch
    if [[ ${1:-} != --dev ]]; then
        blood test
        blood check
        blood lint *.blood
    fi
    blood build bloody_dns --emit cdylib --emit-header ../.build/Core.h -o ../.build/libBloody.dylib
)
if [[ ${1:-} != --dev ]]; then
    for suite in PlainTests Integration ProbeTests BridgeTests; do
        swiftc "${common[@]}" "${bridge[@]}" "Tests/$suite.swift" -Xlinker -rpath -Xlinker '@executable_path' -o ".build/$suite"
        ".build/$suite" "$@"
    done
fi
mkdir -p "$app/Contents/"{MacOS,Resources,Frameworks} .build/AppIcon.iconset
swift Tools/Icon.swift
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
cp -R Notices "$app/Contents/Resources/"
cp .build/libBloody.dylib "$app/Contents/Frameworks/"
swiftc "${common[@]}" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' -O -whole-module-optimization Sources/*.swift -o "$app/Contents/MacOS/bloody-dns"
codesign --force --sign - "$app/Contents/Frameworks/libBloody.dylib"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
# Replace only a previous build of this app after the complete new bundle verifies.
if [[ -e "$destination" ]]; then
    test "$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist")" = app.bloody-dns.mac
    mv "$destination" "$stage/previous.app"
fi
if ! mv "$app" "$destination"; then
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$destination"; fi
    exit 1
fi
echo "Built $destination"
