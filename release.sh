#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ "${1:-}" != "--no-build" ] && [ "${1:-}" != "--tanpa-build" ]; then ./build.sh; fi
APP=build/Release/Rufus.app
lipo "$APP/Contents/MacOS/Rufus" -verify_arch arm64
lipo "$APP/Contents/MacOS/Rufus" -verify_arch x86_64
codesign --verify --strict --deep "$APP"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
ZIP="landing/Rufus-$VERSION.zip"
DMG="landing/Rufus-$VERSION.dmg"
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
hdiutil create -volname "Rufus for Mac $VERSION" -srcfolder "$TEMP/dmg" -fs HFS+ -format UDRW -ov "$TEMP/rw.dmg" >/dev/null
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
boot="$TEMP/check/Rufus.app/Contents/Resources/Boot"
python3 Vendor/uefi-4kn.py "$boot/uefi-ntfs.img" "$TEMP/efi-4kn.img"
cmp "$TEMP/efi-4kn.img" "$boot/uefi-ntfs-4kn.img"
/sbin/fsck_msdos -n "$TEMP/efi-4kn.img"
SHA=$(shasum -a 256 "$TEMP/archive.zip" | cut -d' ' -f1)
KB=$((($(wc -c < "$TEMP/archive.zip") + 500) / 1000))
DMG_SHA=$(shasum -a 256 "$TEMP/installer.dmg" | cut -d' ' -f1)
DMG_KB=$((($(wc -c < "$TEMP/installer.dmg") + 500) / 1000))
src="$TEMP/rufus"
mkdir -p "$src"
export COPYFILE_DISABLE=1
cp -R .gitignore .github ChangeLog.txt LICENSE.txt *.md *.sh docs Rufus RufusTests Rufus.xcodeproj Vendor "$src/"
if [ -f landing/index.html ]; then
    export VERSION SHA KB DMG_SHA DMG_KB
    perl -pe '
      s/("version": ")[\d.]+/$1$ENV{VERSION}/g;
      s/("softwareVersion": ")[\d.]+/$1$ENV{VERSION}/g;
      s/(Rufus-)[\d.]+(?=(?:-Source)?\.(?:zip|dmg))/$1$ENV{VERSION}/g;
      s/(class="ver">)[\d.]+/$1$ENV{VERSION}/g;
      s/("fileSize": "|data-size="zip">)\d+ KB\b/$1$ENV{KB} KB/g;
      s/(data-size="dmg">)\d+ KB\b/$1$ENV{DMG_KB} KB/g;
      s/("sha256": "|id="zip-sha">)[0-9a-f]{64}/$1$ENV{SHA}/g;
      s/("dmgSHA256": "|id="dmg-sha">)[0-9a-f]{64}/$1$ENV{DMG_SHA}/g;
    ' landing/index.html > "$TEMP/index.html"
    test "$(grep -Fc "$SHA" "$TEMP/index.html")" -eq 2
    test "$(grep -Fc "$DMG_SHA" "$TEMP/index.html")" -eq 2
    grep -Fq "Rufus-$VERSION.dmg" "$TEMP/index.html"
    grep -Fq "$DMG_KB KB" "$TEMP/index.html"
    grep -Fq "Rufus-$VERSION.zip" "$TEMP/index.html"
    grep -Fq "Rufus-$VERSION-Source.zip" "$TEMP/index.html"
    grep -Fq "$KB KB" "$TEMP/index.html"
    grep -Fq "4 KB" "$TEMP/index.html"
    grep -Fq "64 KB" "$TEMP/index.html"
    mkdir -p "$src/landing"
    cp "$TEMP/index.html" landing/*.png "$src/landing/"
fi
(cd "$TEMP" && zip -qr source.zip rufus -x "*/xcuserdata/*" "*/.DS_Store" "*/._*" "*/xcdebugger/*" && unzip -tq source.zip)
mv "$TEMP/source.zip" "landing/Rufus-$VERSION-Source.zip"
mv "$TEMP/archive.zip" "$ZIP"
mv "$TEMP/installer.dmg" "$DMG"
if [ -f "$TEMP/index.html" ]; then
    mv "$TEMP/index.html" landing/index.html
    (cd landing && zip -q "$TEMP/web.zip" index.html *.png "Rufus-$VERSION.dmg" "Rufus-$VERSION.zip" "Rufus-$VERSION-Source.zip")
    unzip -tq "$TEMP/web.zip"
    mv "$TEMP/web.zip" "build/Rufus-$VERSION-Web.zip"
fi
echo "$DMG ($DMG_KB KB)  SHA-256 $DMG_SHA"
echo "$ZIP ($KB KB)  SHA-256 $SHA"
