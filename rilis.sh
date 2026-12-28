#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ "${1:-}" != "--tanpa-build" ]; then ./build.sh; fi
APP=build/Release/Rufus.app
lipo "$APP/Contents/MacOS/Rufus" -verify_arch arm64
lipo "$APP/Contents/MacOS/Rufus" -verify_arch x86_64
codesign --verify --strict --deep "$APP"
VERSI=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
ZIP="landing/Rufus-$VERSI.zip"
mkdir -p landing
TEMP=$(mktemp -d "$PWD/build/package.XXXXXXXX")
trap 'rm -rf "$TEMP"' EXIT
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$TEMP/archive.zip"
if [ -n "${SIGN_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$TEMP/archive.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$TEMP/archive.zip"
    ditto -c -k --norsrc --noextattr --keepParent "$APP" "$TEMP/archive.zip"
fi
ditto -x -k "$TEMP/archive.zip" "$TEMP/check"
codesign --verify --deep --strict "$TEMP/check/Rufus.app"
if [ -n "${SIGN_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
    spctl -a -vv "$TEMP/check/Rufus.app"
fi
for name in mkntfs ntfscp wimlib-imagex mke2fs mkfs.refs wtg-hive; do
    helper="$TEMP/check/Rufus.app/Contents/Resources/Boot/$name"
    test -x "$helper"
    lipo "$helper" -verify_arch arm64
    lipo "$helper" -verify_arch x86_64
    codesign --verify --strict "$helper"
done
(cd Vendor && shasum -a 256 -c SHA256SUMS)
SIDIK=$(shasum -a 256 "$TEMP/archive.zip" | cut -d' ' -f1)
KB=$((($(wc -c < "$TEMP/archive.zip") + 500) / 1000))
export VERSI SIDIK KB
perl -pe '
  s/("version": ")[\d.]+/$1$ENV{VERSI}/g;
  s/("softwareVersion": ")[\d.]+/$1$ENV{VERSI}/g;
  s/(Rufus-)[\d.]+(?=(?:-Source)?\.zip)/$1$ENV{VERSI}/g;
  s/(class="ver">)[\d.]+/$1$ENV{VERSI}/g;
  s/("fileSize": "|white-space:nowrap">|\()\d+ KB\b/$1$ENV{KB} KB/g;
  s/[0-9a-f]{64}/$ENV{SIDIK}/g;
' landing/index.html > "$TEMP/index.html"
grep -Fq "$SIDIK" "$TEMP/index.html"
grep -Fq "Rufus-$VERSI.zip" "$TEMP/index.html"
grep -Fq "Rufus-$VERSI-Source.zip" "$TEMP/index.html"
grep -Fq "$KB KB" "$TEMP/index.html"
grep -Fq "4 KB" "$TEMP/index.html"
grep -Fq "64 KB" "$TEMP/index.html"
src="$TEMP/rufus"
mkdir -p "$src/landing"
export COPYFILE_DISABLE=1
cp -R .gitignore *.md *.sh docs Rufus RufusTests Rufus.xcodeproj Vendor "$src/"
cp "$TEMP/index.html" landing/*.png "$src/landing/"
(cd "$TEMP" && zip -qr source.zip rufus -x "*/xcuserdata/*" "*/.DS_Store" "*/._*" "*/xcdebugger/*" && unzip -tq source.zip)
mv "$TEMP/source.zip" "landing/Rufus-$VERSI-Source.zip"
mv "$TEMP/archive.zip" "$ZIP"
mv "$TEMP/index.html" landing/index.html
(cd landing && zip -q "$TEMP/web.zip" index.html *.png "Rufus-$VERSI.zip" "Rufus-$VERSI-Source.zip")
unzip -tq "$TEMP/web.zip"
mv "$TEMP/web.zip" "build/Rufus-$VERSI-Web.zip"
echo "$ZIP ($KB KB)  SHA-256 $SIDIK"
