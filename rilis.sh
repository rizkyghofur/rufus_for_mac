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
DMG="landing/Rufus-$VERSI.dmg"
mkdir -p landing
TEMP=$(mktemp -d "$PWD/build/package.XXXXXXXX")
MNT=$(mktemp -d "${TMPDIR:-/tmp}/rufus-dmg.XXXXXXXX")
cleanup() {
    [ -d "$MNT" ] && hdiutil detach -force "$MNT" >/dev/null 2>&1 || true
    rm -rf "$MNT" "$TEMP"
}
trap cleanup EXIT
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
mkdir -p "$TEMP/dmg"
ditto "$TEMP/check/Rufus.app" "$TEMP/dmg/Rufus.app"
ln -s /Applications "$TEMP/dmg/Applications"
cp "$TEMP/check/Rufus.app/Contents/Resources/AppIcon.icns" "$TEMP/dmg/.VolumeIcon.icns"
hdiutil create -volname "Rufus for Mac $VERSI" -srcfolder "$TEMP/dmg" -fs HFS+ -format UDRW -ov "$TEMP/rw.dmg" >/dev/null
hdiutil attach -nobrowse -readwrite -mountpoint "$MNT" "$TEMP/rw.dmg" >/dev/null
if command -v SetFile >/dev/null 2>&1; then
    SetFile -a V "$MNT/.VolumeIcon.icns"
    SetFile -a C "$MNT"
fi
hdiutil detach "$MNT" >/dev/null || { sleep 1; hdiutil detach -force "$MNT" >/dev/null; }
hdiutil convert "$TEMP/rw.dmg" -format UDZO -imagekey zlib-level=9 -ov -o "$TEMP/installer.dmg" >/dev/null
if [ -n "${SIGN_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
    codesign --force --sign "$SIGN_ID" --timestamp "$TEMP/installer.dmg"
    xcrun notarytool submit "$TEMP/installer.dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$TEMP/installer.dmg"
fi
hdiutil verify "$TEMP/installer.dmg" >/dev/null
hdiutil attach -readonly -nobrowse -mountpoint "$MNT" "$TEMP/installer.dmg" >/dev/null
test "$(readlink "$MNT/Applications")" = "/Applications"
codesign --verify --deep --strict "$MNT/Rufus.app"
lipo "$MNT/Rufus.app/Contents/MacOS/Rufus" -verify_arch arm64
lipo "$MNT/Rufus.app/Contents/MacOS/Rufus" -verify_arch x86_64
hdiutil detach "$MNT" >/dev/null || { sleep 1; hdiutil detach -force "$MNT" >/dev/null; }
(cd Vendor && shasum -a 256 -c SHA256SUMS)
SIDIK=$(shasum -a 256 "$TEMP/archive.zip" | cut -d' ' -f1)
KB=$((($(wc -c < "$TEMP/archive.zip") + 500) / 1000))
DMG_SIDIK=$(shasum -a 256 "$TEMP/installer.dmg" | cut -d' ' -f1)
DMG_KB=$((($(wc -c < "$TEMP/installer.dmg") + 500) / 1000))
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
cp -R .gitignore .github ChangeLog.txt LICENSE.txt *.md *.sh docs Rufus RufusTests Rufus.xcodeproj Vendor "$src/"
cp "$TEMP/index.html" landing/*.png "$src/landing/"
(cd "$TEMP" && zip -qr source.zip rufus -x "*/xcuserdata/*" "*/.DS_Store" "*/._*" "*/xcdebugger/*" && unzip -tq source.zip)
mv "$TEMP/source.zip" "landing/Rufus-$VERSI-Source.zip"
mv "$TEMP/archive.zip" "$ZIP"
mv "$TEMP/installer.dmg" "$DMG"
mv "$TEMP/index.html" landing/index.html
(cd landing && zip -q "$TEMP/web.zip" index.html *.png "Rufus-$VERSI.dmg" "Rufus-$VERSI.zip" "Rufus-$VERSI-Source.zip")
unzip -tq "$TEMP/web.zip"
mv "$TEMP/web.zip" "build/Rufus-$VERSI-Web.zip"
echo "$DMG ($DMG_KB KB)  SHA-256 $DMG_SIDIK"
echo "$ZIP ($KB KB)  SHA-256 $SIDIK"
