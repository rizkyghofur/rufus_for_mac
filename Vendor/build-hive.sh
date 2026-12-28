#!/bin/sh
set -eu
for a in arm64 x86_64; do
 mkdir -p hive-$a
 cd hive-$a
 if [ ! -f Makefile ]; then PKG_CONFIG="$PWD/../no-packages" CC=clang CFLAGS="-arch $a -Os -mmacosx-version-min=13.0" LDFLAGS="-arch $a" ../hivex-1.3.26/configure --disable-nls --disable-ocaml --disable-perl --disable-python --disable-ruby --enable-static --disable-shared --disable-werror > cfg.log 2>&1; fi
 make -C gnulib/lib -j3 > gnulog 2>&1
 make -C lib -j3 libhivex.la > liblog 2>&1
 cd ..
done
vendor=$(cd "$(dirname "$0")" && pwd)
nt="$PWD"
for a in arm64 x86_64;do
clang -Os -arch "$a" -mmacosx-version-min=13.0 -DHAVE_CONFIG_H -I"$nt/$a" -I"$nt/ntfs-3g-2026.12.17/include/ntfs-3g" -Ihivex-1.3.26/include "$vendor/wtg.c" hive-$a/lib/.libs/libhivex.a hive-$a/gnulib/lib/.libs/libgnu.a "$nt/$a/libntfs-3g/.libs/libntfs-3g.a" -liconv -Wl,-dead_strip -o hive-$a/wtg-hive
done
