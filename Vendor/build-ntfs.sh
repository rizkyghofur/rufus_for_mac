#!/bin/sh
set -eu
export MACOSX_DEPLOYMENT_TARGET=13.0
here="$PWD"
for a in arm64 x86_64; do
 mkdir -p "$a"
 cd "$a"
 if [ ! -f Makefile ]; then
    PKG_CONFIG="$here/no-packages" CC=clang CFLAGS="-arch $a -Os -fno-common -mmacosx-version-min=13.0" LDFLAGS="-arch $a" ../ntfs-3g-2026.12.17/configure --disable-ntfs-3g --disable-nfconv --without-uuid --disable-plugins --disable-shared --enable-static --disable-dependency-tracking > config.out 2>&1
 fi
 make -C libntfs-3g -j3 >lib.out 2>&1
 make -C ntfsprogs -j3 mkntfs ntfscp >mk.out 2>&1
 cd "$here"
done
