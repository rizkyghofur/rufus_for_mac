#!/bin/bash
set -eu
vendor=$(cd "$(dirname "$0")" && pwd)
cp "$vendor/zero.h" .
(cd linux-refs-*/ && patch -s -p1 < "$vendor/refs-darwin.patch")
cd linux-refs-*/userspace
for a in arm64 x86_64;do
make -j6 -k B="out-$a" REFS_NO_LZ4=1 REFS_NO_ZSTD=1 REFS_NO_EFS=1 REFS_NO_ZLIB=1 WARN=-Werror=incompatible-pointer-types CFLAGS="-DEUCLEAN=990 -DEMEDIUMTYPE=991 -Dexplicit_bzero=explicitZero -include ../../zero.h -Os -arch $a -mmacosx-version-min=13.0" LDFLAGS=-Wl,-dead_strip "out-$a/mkfs.refs" >../../log-$a 2>&1
done
