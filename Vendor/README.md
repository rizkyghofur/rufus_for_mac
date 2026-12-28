# Komponen boot

Berkas di Rufus/Boot sudah siap untuk Xcode. Untuk membangun ulang dari proyek ini di Mac Apple Silicon dengan Xcode dan Rosetta, jalankan ./Vendor/rebuild.sh dari root proyek. Berikan direktori tujuan sebagai argumen pertama untuk membuat salinan uji. Skrip memeriksa SHA-256, mengekstrak arsip di folder sementara, membangun kedua arsitektur dan memasang tanda tangan ad hoc. Tidak perlu menginstal program ke sistem.

- ntfs.tgz, wim.tar.gz dan ext.tar.gz memuat sumber NTFS-3G, wimlib dan e2fsprogs. Build memakai libntfs-3g statis untuk wimlib-imagex.
- rufus.tar.gz memuat Rufus v4.16, header ms-sys, aset BIOS, UEFI:NTFS dan FreeDOS. Periksa [NOTICE.txt](../Rufus/Boot/NOTICE.txt) untuk asal, pemegang hak dan berkas lisensi.
- doskernel.zip dan dosfreecom.zip memuat paket FreeDOS 1.4 beserta SOURCE/*/SOURCES.ZIP. COMMAND.COM identik. KERNEL.SYS sesuai KERNL386.SYS dengan perubahan FORCELBA di offset 0x0D sebagaimana dijelaskan oleh Rufus.
- grub214 memuat boot.img, core.img, petunjuk build dari Rufus 4.15 serta patch Gentoo. grub-src.tar.xz berisi sumber GNU GRUB 2.14. grub-pc.zip berisi berkas .mod dan .lst dari i386-pc dalam rilis GNU untuk Windows.
- grub4dos.tgz memuat sumber chenall/grub4dos cabang 0.4.6a tanggal 26 Februari 2024, commit 6b489ae63756792671c69ab40508c779ccaa1e76. grldr sesuai hash yang dicatat Rufus.
- sl4.tar.xz dan sl6.tar.xz memuat rilis Syslinux 4.07 dan 6.04-pre1, termasuk kode sumber dan komponen BIOS.
- uefi-ntfs-2.8.tgz, uefi-driver-1.9.tgz dan efifs-1.12.tgz memuat sumber proyek pbatard untuk bootloader UEFI:NTFS, driver NTFS dan EfiFs. Driver dan bootloader di dalam image berasal dari rilis Rufus. Proses lokal tidak menandatangani ulang komponen UEFI.

Perintah di atas membangun utilitas macOS dan menyalin komponen firmware yang telah disertakan. Pembuatan ulang komponen firmware dari sumber terpisah dari build aplikasi dan dapat memerlukan perangkat pengembangan sistem lain.

## Komponen versi 1.3

- refs.tgz merujuk ke [linux-refs v2.0.0-beta6](https://github.com/nvaert1986/linux-refs/releases/tag/v2.0.0-beta6). refs-darwin.patch membatasi target pada berkas biasa kosong, mempertahankan pemeriksaan identitas dan penguncian, serta menggunakan fsync, arc4random_buf dan urutan argumen qsort_r Darwin. Utilitas mkfs.refs dijalankan sebagai proses terpisah. Aplikasi selalu memakai pemeriksaan ketat bawaan.
- hive.tgz memuat [hivex 1.3.26](https://download.libguestfs.org/hivex/hivex-1.3.26.tar.gz). build-hive.sh membangun wtg-hive statis dengan hivex dan libntfs-3g. Referensi struktur BCD dapat dilihat di [BCD-SYS](https://github.com/jpz4085/BCD-SYS). RufusTests/MockHive berasal dari fixture images/minimal milik hivex dengan kunci uji Objects, Select dan ControlSet002. Fixture hanya digunakan untuk tes.
