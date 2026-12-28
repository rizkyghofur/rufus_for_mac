#!/bin/sh
set -eu
dest="$1"
vendor=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$dest"
universal() {
    lipo -create "$2" "$3" -output "$dest/$1"
    chmod 755 "$dest/$1"
    codesign --force --sign - --timestamp=none "$dest/$1"
}
for p in ntfscp mkntfs; do universal "$p" "arm64/ntfsprogs/$p" "x86_64/ntfsprogs/$p"; done
universal wimlib-imagex win-arm64/wimlib-imagex win-x86_64/wimlib-imagex
universal mkfs.refs linux-refs-*/userspace/out-arm64/mkfs.refs linux-refs-*/userspace/out-x86_64/mkfs.refs
universal wtg-hive hive-arm64/wtg-hive hive-x86_64/wtg-hive
cp linux-refs-*/COPYING "$dest/REFS-COPYING.txt"
cp hivex-*/LICENSE "$dest/HIVEX-LICENSE.txt"
universal mke2fs ext-arm64/misc/mke2fs ext-x86_64/misc/mke2fs
cp ntfs-3g-*/COPYING "$dest/NTFS-COPYING.txt"
cp ntfs-3g-*/COPYING.LIB "$dest/NTFS-LIB.txt"
cp wimlib-*/COPYING.GPLv3 "$dest/GPLv3.txt"
cp wimlib-*/COPYING "$dest/WIM-COPYING.txt"
cp wimlib-*/COPYING.LGPL "$dest/WIM-LGPL.txt"
cp e2fsprogs-*/NOTICE "$dest/EXT-NOTICE.txt"
cp "$vendor"/grub214/*.img "$vendor"/grldr "$vendor"/grub-pc.zip "$dest/"
cp "$vendor"/grub214/readme.txt "$dest/grub2.txt"
cp syslinux-6.04-pre1/bios/com32/elflink/ldlinux/ldlinux.c32 "$dest/"
cmp syslinux-6.04-pre1/bios/core/ldlinux.sys rufus-4.16/res/syslinux/ldlinux_v6.sys
cmp syslinux-6.04-pre1/bios/core/ldlinux.bss rufus-4.16/res/syslinux/ldlinux_v6.bss
cd rufus-4.16
for d in uefi freedos syslinux grub dbx; do cp res/$d/readme.txt "$dest/$d.txt"; done
cp res/uefi/uefi-ntfs.img res/freedos/COMMAND.COM res/freedos/KERNEL.SYS res/syslinux/ldlinux_v[46].* res/grub/grldr.mbr res/dbx/dbx_x64.efiauth2 res/dbx/dbx_aarch64.efiauth2 res/dbx/dbx_ia32.efiauth2 res/dbx/dbx_arm.efiauth2 "$dest"
python3 "$vendor/uefi-4kn.py" "$dest/uefi-ntfs.img" "$dest/uefi-ntfs-4kn.img"
/sbin/fsck_msdos -n "$dest/uefi-ntfs-4kn.img"
for h in mbr_syslinux mbr_rufus br_fat32_0x0 br_fat32_0x52 br_fat32_0x3f0 br_fat32fd_0x52 br_fat32fd_0x3f0 br_fat32pe_0x52 br_fat32pe_0x3f0 br_fat32pe_0x1800 br_ntfs_0x0 br_ntfs_0x54; do
 perl -0777 -ne 's/.*?\{//s; s/\}.*//s; while(/0x([0-9a-fA-F]{2})/g){print chr(hex $1)}' "src/ms-sys/inc/$h.h" > "$dest/$h.bin"
done
