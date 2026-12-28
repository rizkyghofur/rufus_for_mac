#!/bin/sh
set -eu
export MACOSX_DEPLOYMENT_TARGET=13.0
here="$PWD"
for a in arm64 x86_64; do
 mkdir -p "win-$a"
 cd "win-$a"
 if [ ! -f Makefile ]; then
    PKG_CONFIG="$here/no-packages" LIBNTFS_3G_CFLAGS="-I$here/ntfs-3g-2026.12.17/include" LIBNTFS_3G_LIBS="$here/$a/libntfs-3g/.libs/libntfs-3g.a" CC=clang CFLAGS="-arch $a -Os -mmacosx-version-min=13.0" LDFLAGS="-arch $a" ../wimlib-1.14.5/configure --disable-shared --enable-static --without-fuse --with-ntfs-3g > build.out 2>&1
 fi
 make -j4 libwim.la programs/wimlib_imagex-imagex.o >> build.out 2>&1
 clang -arch "$a" -Os -mmacosx-version-min=13.0 -o wimlib-imagex programs/wimlib_imagex-imagex.o src/*.o "$here/$a/libntfs-3g/.libs/libntfs-3g.a" -liconv -lpthread
 cd "$here"
done
