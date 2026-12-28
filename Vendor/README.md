**[Bahasa Indonesia](#bahasa-indonesia)** · **[English](#english)**

---

## Bahasa Indonesia

### Komponen Boot

Berkas di `Rufus/Boot` sudah siap untuk Xcode. Untuk membangun ulang dari proyek ini di Mac Apple Silicon dengan Xcode dan Rosetta, jalankan `./Vendor/rebuild.sh` dari root proyek. Berikan direktori tujuan sebagai argumen pertama untuk membuat salinan uji. Skrip memeriksa SHA-256, mengekstrak arsip di folder sementara, membangun kedua arsitektur (`arm64` + `x86_64`), dan memasang tanda tangan ad-hoc. Tidak perlu menginstal program tambahan ke sistem.

- `ntfs.tgz`, `wim.tar.gz`, dan `ext.tar.gz` memuat sumber NTFS-3G, wimlib, dan e2fsprogs. Build memakai `libntfs-3g` statis untuk `wimlib-imagex`.
- `rufus.tar.gz` memuat Rufus v4.16, header `ms-sys`, aset BIOS, `UEFI:NTFS`, daftar cabut DBX, dan FreeDOS. Periksa [NOTICE.txt](../Rufus/Boot/NOTICE.txt) untuk asal, pemegang hak, dan berkas lisensi.
- `doskernel.zip` dan `dosfreecom.zip` memuat paket FreeDOS 1.4 beserta `SOURCE/*/SOURCES.ZIP`. `COMMAND.COM` identik; `KERNEL.SYS` sesuai `KERNL386.SYS` dengan perubahan `FORCELBA` di offset `0x0D` sebagaimana dijelaskan oleh Rufus.
- `grub214` memuat `boot.img`, `core.img`, petunjuk build dari Rufus 4.15 serta patch Gentoo. `grub-src.tar.xz` berisi sumber GNU GRUB 2.14. `grub-pc.zip` berisi berkas `.mod` dan `.lst` dari `i386-pc` dalam rilis GNU untuk Windows.
- `grub4dos.tgz` memuat sumber `chenall/grub4dos` cabang `0.4.6a` tanggal 26 Februari 2024, commit `6b489ae63756792671c69ab40508c779ccaa1e76`. `grldr` sesuai hash yang dicatat Rufus.
- `sl4.tar.xz` dan `sl6.tar.xz` memuat rilis Syslinux 4.07 dan 6.04-pre1, termasuk kode sumber dan komponen BIOS.
- `uefi-ntfs-2.8.tgz`, `uefi-driver-1.9.tgz`, dan `efifs-1.12.tgz` memuat sumber proyek pbatard untuk bootloader `UEFI:NTFS`, driver NTFS, dan EfiFs. Driver dan bootloader di dalam image berasal dari rilis Rufus; proses lokal tidak menandatangani ulang komponen UEFI.

Perintah di atas membangun utilitas macOS dan menyalin komponen firmware yang telah disertakan. Pembuatan ulang komponen firmware dari sumber terpisah dari build aplikasi dan dapat memerlukan perangkat pengembangan sistem lain.

#### Komponen Versi 1.3+

- `refs.tgz` merujuk ke [linux-refs v2.0.0-beta6](https://github.com/nvaert1986/linux-refs/releases/tag/v2.0.0-beta6). `refs-darwin.patch` membatasi target pada berkas biasa kosong, mempertahankan pemeriksaan identitas dan penguncian, serta menggunakan `fsync`, `arc4random_buf`, dan urutan argumen `qsort_r` Darwin. Utilitas `mkfs.refs` dijalankan sebagai proses terpisah dengan pemeriksaan ketat bawaan.
- `hive.tgz` memuat [hivex 1.3.26](https://download.libguestfs.org/hivex/hivex-1.3.26.tar.gz). `build-hive.sh` membangun `wtg-hive` statis dengan `hivex` dan `libntfs-3g`. Referensi struktur BCD dapat dilihat di [BCD-SYS](https://github.com/jpz4085/BCD-SYS). `RufusTests/MockHive` berasal dari fixture `images/minimal` milik hivex dengan kunci uji `Objects`, `Select`, dan `ControlSet002`, khusus untuk tes.

---

## English

### Boot & Filesystem Components

The prebuilt helper binaries and firmware assets in `Rufus/Boot` are ready for Xcode. To rebuild all macOS helper binaries from source on an Apple Silicon Mac with Xcode and Rosetta, run `./Vendor/rebuild.sh` from the repository root (pass a destination directory as the first argument to write into a test copy). The script verifies `SHA256SUMS`, unpacks archives in a temporary directory, compiles universal (`arm64` + `x86_64`) binaries, and applies ad-hoc signatures with zero Homebrew or system package installs.

- `ntfs.tgz`, `wim.tar.gz`, and `ext.tar.gz` contain upstream sources for NTFS-3G, wimlib, and e2fsprogs. `wimlib-imagex` links statically against `libntfs-3g`.
- `rufus.tar.gz` contains Rufus v4.16 sources, `ms-sys` headers, BIOS boot assets, `UEFI:NTFS`, Microsoft UEFI DBX lists, and FreeDOS assets. See [NOTICE.txt](../Rufus/Boot/NOTICE.txt) for provenance, copyright holders, and license files.
- `doskernel.zip` and `dosfreecom.zip` contain FreeDOS 1.4 packages with `SOURCE/*/SOURCES.ZIP`. `COMMAND.COM` is unmodified; `KERNEL.SYS` matches `KERNL386.SYS` with the `FORCELBA` flag at offset `0x0D` documented by Rufus.
- `grub214` holds `boot.img`, `core.img`, build notes from Rufus 4.15, and the Gentoo patch. `grub-src.tar.xz` holds GNU GRUB 2.14 sources, and `grub-pc.zip` holds matching `i386-pc` `.mod` and `.lst` files from the GNU Windows release.
- `grub4dos.tgz` holds `chenall/grub4dos` branch `0.4.6a` (26 Feb 2024, commit `6b489ae63756792671c69ab40508c779ccaa1e76`), with `grldr` matching the SHA-256 pinned in Rufus.
- `sl4.tar.xz` and `sl6.tar.xz` hold Syslinux 4.07 and 6.04-pre1 source releases and BIOS components.
- `uefi-ntfs-2.8.tgz`, `uefi-driver-1.9.tgz`, and `efifs-1.12.tgz` hold pbatard's sources for `UEFI:NTFS`, the NTFS UEFI driver, and EfiFs. The EFI binaries inside the image come from the pinned Rufus release; local builds do not re-sign UEFI binaries.

The rebuild script compiles the macOS helper binaries and copies the bundled firmware blobs. Rebuilding firmware components from source is separate from the macOS app build and may require cross-compilation toolchains.

#### Components Added in Version 1.3+

- `refs.tgz` tracks [linux-refs v2.0.0-beta6](https://github.com/nvaert1986/linux-refs/releases/tag/v2.0.0-beta6). `refs-darwin.patch` restricts targets to empty regular files, preserves identity/locking checks, and adapts `fsync`, `arc4random_buf`, and Darwin's `qsort_r` argument order. `mkfs.refs` runs as a separate subprocess with strict built-in validation.
- `hive.tgz` tracks [hivex 1.3.26](https://download.libguestfs.org/hivex/hivex-1.3.26.tar.gz). `build-hive.sh` builds `wtg-hive` statically against `hivex` and `libntfs-3g`. BCD partition layout references [BCD-SYS](https://github.com/jpz4085/BCD-SYS). `RufusTests/MockHive` derives from hivex's `images/minimal` test fixture with synthetic `Objects`, `Select`, and `ControlSet002` keys for automated tests only.

## Citra UEFI 4Kn versi 1.5

`uefi-4kn.py` mengemas ulang citra FAT12 UEFI:NTFS dari Rufus 4.16. Skrip hanya memproses sumber dengan SHA-256 yang sudah ditentukan. Alokasi asli 2 KiB disusun ulang menjadi klaster 4 KiB dengan mempertahankan nama, direktori dan berkas EFI. Skrip rilis membuat ulang citra dari sumber terpaket, mencocokkan semua byte dan menjalankan fsck_msdos. Python 3 hanya dipakai saat pembuatan paket.
