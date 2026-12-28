#!/bin/sh
set -eu
cd "$(dirname "$0")"
xcodebuild -project Rufus.xcodeproj -scheme Rufus -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$PWD/build/Derived" \
    -jobs 3 build
APP=build/Release/Rufus.app
if [ -n "${SIGN_ID:-}" ]; then
    for name in mkntfs ntfscp wimlib-imagex mke2fs mkfs.refs wtg-hive; do
        codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP/Contents/Resources/Boot/$name"
    done
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
fi
lipo "$APP/Contents/MacOS/Rufus" -verify_arch arm64
lipo "$APP/Contents/MacOS/Rufus" -verify_arch x86_64
codesign --verify --deep --strict "$APP"
