#!/bin/zsh
set -eu
cd -- "${0:A:h}"

app="$PWD/Bad Apple Windows.app"
build=$(mktemp -d "${TMPDIR:-/tmp}/bad-apple-windows.XXXXXX")
trap 'rm -f -- "$build/BadAppleWindows"; rmdir "$build"' EXIT

MACOSX_DEPLOYMENT_TARGET=14.0 swiftc -module-cache-path "${TMPDIR:-/tmp}/bad-apple-swift-cache" -O main.swift -o "$build/BadAppleWindows"
"$build/BadAppleWindows" --self-test

mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
mv "$build/BadAppleWindows" "$app/Contents/MacOS/BadAppleWindows"
if [[ -f "Bad Apple.mp4" ]]; then
    cp -c "Bad Apple.mp4" "$app/Contents/Resources/Bad Apple.mp4" ||
        cp "Bad Apple.mp4" "$app/Contents/Resources/Bad Apple.mp4"
fi
codesign --force --sign - "$app"
printf 'Built %s\n' "$app"
