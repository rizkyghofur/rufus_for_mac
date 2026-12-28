#!/bin/sh
set -eu
export MACOSX_DEPLOYMENT_TARGET=13.0
for a in arm64 x86_64; do
 mkdir -p ext-$a
 cd ext-$a
 if [ ! -f Makefile ]; then
 CC=clang CFLAGS="-arch $a -Os -mmacosx-version-min=13.0" LDFLAGS="-arch $a" ../e2fsprogs-1.47.4/configure --enable-libuuid --enable-libblkid --disable-nls --disable-fuse2fs --disable-uuidd --without-libarchive > build.out 2>&1
 fi
 make -j3 libs >> build.out 2>&1
 make -j3 -C misc mke2fs >>build.out 2>&1
 cd ..
done
