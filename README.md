# Rufus for Mac

[![Platform](https://img.shields.io/badge/macOS-13%2B%20Universal%20(arm64%20%2B%20x86__64)-0A84FF)](https://github.com/rizkyghofur/rufus_for_mac/releases)
[![Swift](https://img.shields.io/badge/Swift-Native%20AppKit%20%2F%20SwiftUI-F05138)](https://github.com/rizkyghofur/rufus_for_mac)
[![Release](https://img.shields.io/badge/Version-1.5-28A745)](https://github.com/rizkyghofur/rufus_for_mac/releases)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE.txt)

**[Bahasa Indonesia](#bahasa-indonesia)** · **[English](#english)**

---

## Bahasa Indonesia

**Rufus for Mac** adalah aplikasi macOS asli berbasis Swift (Universal `arm64` + `x86_64`, macOS 13+) untuk membuat flashdisk bootable, mencadangkan USB ke file image, dan memformat media penyimpanan dengan beragam sistem file. Antarmuka dan alur kerjanya mengikuti [Rufus untuk Windows](https://github.com/pbatard/rufus) dengan kontrol macOS modern.

> **Disclaimer & Peringatan:** Proyek ini merupakan implementasi Swift independen dan tidak terafiliasi dengan Pete Batard, proyek Rufus, Microsoft, maupun Apple. Proses penulisan menghapus seluruh isi flashdisk tujuan — selalu cadangkan data dan gunakan flashdisk kosong saat pengujian fisik. Build rilis lokal bertanda tangan ad-hoc (belum dinotarisasi Apple) sehingga Gatekeeper dapat meminta izin tambahan.

### Tangkapan Layar

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/rufus-id.png" width="360" alt="Jendela utama Rufus for Mac"/><br/><sub><b>Jendela Utama</b></sub></td>
    <td align="center"><img src="docs/screenshots/expanded-id.png" width="360" alt="Opsi lanjutan tanpa scrollbar"/><br/><sub><b>Properti Drive & Format Lanjutan</b></sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/windows-id.png" width="360" alt="Panel Windows User Experience"/><br/><sub><b>Windows User Experience</b></sub></td>
    <td align="center"><img src="docs/screenshots/portable-id.png" width="360" alt="Mode Windows To Go"/><br/><sub><b>Windows To Go (Eksperimental)</b></sub></td>
  </tr>
  <tr>
    <td align="center" colspan="2"><img src="docs/screenshots/refs-id.png" width="360" alt="Format ReFS lokal di Mac"/><br/><sub><b>Format ReFS 3.4 / 3.7 / 3.14 (Eksperimental)</b></sub></td>
  </tr>
</table>

### Perubahan versi 1.5

Rufus menolak tabel blok VHD dinamis yang tidak konsisten sebelum menulis. Pilihan exFAT menonaktifkan opsi BIOS lama. Installer GPT dengan NTFS di drive 4Kn memakai citra EFI khusus dengan sektor 4096 byte. Tombol Mulai menunggu pemeriksaan pencabutan bootloader ISO. Jika pemeriksaan tidak lengkap, dialog konfirmasi menampilkan peringatan.

### Fitur Utama

- **Installer Windows & Linux Bootable:** mendukung GPT dan MBR (UEFI & BIOS), partisi UEFI:NTFS untuk file > 4 GB, pemecahan otomatis `install.wim` maupun `install.esd`/WIM solid menjadi `.swm` untuk FAT32, serta persistensi Linux Live (ext3) untuk Ubuntu/Debian dengan GRUB.
- **Windows User Experience:** membuat `Autounattend.xml` / `Unattend.xml` untuk melewati cek TPM/Secure Boot/RAM, akun lokal dengan sandi sementara acak, melewati akun Microsoft online, wilayah/zona waktu/keyboard dari Mac, mencegah enkripsi BitLocker otomatis, pengurangan aplikasi bawaan, UEFI CA 2023 (`EFI_EX`), Mode S, SkuSiPolicy, dan instalasi otomatis terarah.
- **Windows To Go (Eksperimental):** menerapkan Windows langsung dari ISO, WIM, ESD, atau SWM terpecah ke SSD USB minimal 32 GB dan membangun store boot BCD serta registry `SYSTEM` langsung di Mac tanpa Windows PE.
- **Format Lengkap & ReFS Lokal:** FAT16, FAT32, exFAT, NTFS, ext2/3/4, UDF (revisi 1.02–2.60), dan **ReFS 3.4 / 3.7 / 3.14** (klaster 4 KB atau 64 KB) termasuk dukungan sektor logis **4096-byte (4Kn)** untuk skema GPT yang kompatibel.
- **Simpan USB & Format Image Ekstra:** simpan seluruh isi USB (*read-only*) ke `.vhd` (fixed) atau `.img` dan membaca ulang hasilnya untuk memverifikasi SHA-256. Gunakan IMG untuk kapasitas di atas 2 TiB. Mode DD mendukung ISO hybrid, IMG, RAW, DD, BIN, DMG, **VHD (fixed & dynamic)**, **ZIP satu image**, serta `.xz`, `.gz`, `.bz2`.
- **Bootloader DOS & BIOS Lama:** FreeDOS 1.4 offline, MS-DOS 8.0 (`diskcopy.dll` terverifikasi SHA-256), Syslinux 4.07 & 6.04-pre1, GRUB 2.14, Grub4DOS 0.4.6a, perbaikan BIOS lama (partisi ekstra `0xEA`), dan Rufus MBR dengan pilihan BIOS ID (`0x80`–`0x83`).
- **Keamanan, Diagnostik & Unduh ISO:**
  - **Deteksi kapasitas palsu (*write-read*):** menulis pola unik per sektor lalu membaca ulang seluruh disk untuk mendeteksi *wrap-around* dan sektor kosong, selain uji baca 1–4 kali.
  - **Validasi UEFI Secure Boot DBX:** menghitung digest PE Authenticode SHA-256 bootloader EFI dan mencocokkannya dengan daftar cabut Microsoft DBX (`.efiauth2` untuk x64, ARM64, IA32, ARM).
  - **Pengunduh ISO & Update OTA GitHub:** katalog resmi Ubuntu, Debian, **UEFI Shell (pbatard)** dengan verifikasi SHA-256 otomatis, halaman resmi Windows 10 & Windows 11 (x64/ARM64), tautan HTTPS langsung, serta **pembaruan OTA langsung dari GitHub Releases** (unduh `.dmg`/`.zip` dalam aplikasi, verifikasi `digest` SHA-256 + `codesign`, pasang otomatis & mulai ulang tanpa hosting eksternal).
  - **6 Bahasa Antarmuka:** Bahasa Indonesia, English, Bahasa Melayu, Deutsch, 日本語, dan 简体中文.

### Cara Kerja

#### Alur Penggunaan
1. Unduh `Rufus-1.5.dmg` dari halaman [Releases](https://github.com/rizkyghofur/rufus_for_mac/releases), buka file DMG, lalu seret `Rufus.app` ke folder **Applications** (`/Applications`). (Tersedia juga arsip `Rufus-1.5.zip`.)
2. Hubungkan flashdisk USB (atau aktifkan *Tampilkan disk USB tipe fixed* untuk SSD/HDD USB) dan pilih perangkat. Disk internal macOS dan disk virtual tidak pernah ditawarkan.
3. Klik **PILIH**, seret file image, atau buka panah **Unduh ISO…** (tersedia juga tombol simpan di samping daftar perangkat untuk mencadangkan USB ke `.vhd`/`.img`).
4. Sesuaikan mode, skema partisi, sistem file, atau buka **Windows User Experience…** bila diperlukan.
5. Klik **MULAI**, periksa ulang nama perangkat, node `/dev/diskN`, dan kapasitas pada dialog konfirmasi, lalu setujui penghapusan.

#### Arsitektur Internal
1. **Validasi Perangkat (`UsbDisk.swift`):** membaca properti `IOMedia` melalui IOKit dan Disk Arbitration (hanya whole-disk eksternal USB yang bisa ditulis) serta mengunci identitas menggunakan Registry Entry ID sebelum tiap tahap kritis.
2. **Persiapan Terisolasi (`BootMedia.swift`, `MediaLayout.swift`):** skema partisi baru (NTFS + UEFI:NTFS, Windows To Go, FAT16/32, ext2/3/4, UDF, ReFS, bootloader BIOS) disusun terlebih dahulu pada berkas *sparse* sementara di Mac sehingga alat eksternal tidak pernah menerima jalur perangkat fisik.
3. **Penulisan Aman tanpa Root Permanen (`DiskAccess.c`, `Transfer.swift`):** saat akses mentah `/dev/rdiskN` diperlukan, aplikasi memakai `/usr/libexec/authopen` bawaan macOS untuk meminta izin pengguna lalu menyerahkan file descriptor langsung ke proses aplikasi.
4. **Penulisan Berurutan & Verifikasi:** data partisi (`SEEK_DATA`), header cadangan, lalu tabel partisi utama/MBR ditulis per blok 1 MiB (`F_NOCACHE`), di-flush (`DKIOCSYNCHRONIZECACHE` / `fsync`), lalu dibandingkan ulang sektor demi sektor jika verifikasi aktif.

### Build, Pengujian & Rilis

Tidak memerlukan Homebrew maupun dependensi SwiftPM. Membutuhkan Xcode dengan SDK macOS (target aplikasi macOS 13.0, target tes macOS 14.0).

```sh
./test.sh    # Menjalankan seluruh 42 tes XCTest (unit, disk virtual, integrasi & preview)
./build.sh   # Build Release Universal (arm64 + x86_64) dan verifikasi codesign
./release.sh # Build, verifikasi SHA-256 vendor, dan buat paket rilis DMG & ZIP
```

Untuk penandatanganan Developer ID dan notarisasi Apple:
```sh
SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE="profil-notary" ./release.sh
```

Lihat catatan teknis, riwayat perubahan, panduan kontribusi, kebijakan keamanan, dan lisensi di [docs/RISET.md](docs/RISET.md), [docs/WINDOWS.md](docs/WINDOWS.md), [ChangeLog.txt](ChangeLog.txt), [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), [LICENSE.txt](LICENSE.txt), [Vendor/README.md](Vendor/README.md), dan [Rufus/Boot/NOTICE.txt](Rufus/Boot/NOTICE.txt).

---

## English

**Rufus for Mac** is a native Swift macOS utility (Universal `arm64` + `x86_64`, macOS 13+) for creating bootable USB drives, backing up USB drives to disk images, and formatting storage across Windows, Linux, DOS, and raw disk formats. Its layout and workflow are modeled after [Rufus for Windows](https://github.com/pbatard/rufus) with native macOS controls.

> **Disclaimer & Warning:** This is an independent Swift implementation unaffiliated with Pete Batard, the Rufus project, Microsoft, or Apple. Writing erases all partitions on the selected USB drive — always back up data and start physical testing with a spare drive. Local release builds are ad-hoc signed (not notarized by Apple), so Gatekeeper may ask for confirmation on first launch.

### Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/rufus-en.png" width="360" alt="Rufus for Mac main window"/><br/><sub><b>Main Window</b></sub></td>
    <td align="center"><img src="docs/screenshots/expanded-en.png" width="360" alt="Expanded advanced options without scrollbars"/><br/><sub><b>Advanced Drive & Format Options</b></sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/windows-en.png" width="360" alt="Windows User Experience panel"/><br/><sub><b>Windows User Experience</b></sub></td>
    <td align="center"><img src="docs/screenshots/portable-en.png" width="360" alt="Windows To Go mode"/><br/><sub><b>Windows To Go (Experimental)</b></sub></td>
  </tr>
  <tr>
    <td align="center" colspan="2"><img src="docs/screenshots/refs-en.png" width="360" alt="Local ReFS formatting on Mac"/><br/><sub><b>Local ReFS 3.4 / 3.7 / 3.14 Formatting (Experimental)</b></sub></td>
  </tr>
</table>

### Changes in 1.5

Rufus rejects inconsistent dynamic VHD block maps before writing. Selecting exFAT clears legacy BIOS options. GPT installers using NTFS on 4Kn drives now include a separate 4096-byte-sector EFI image. The Start button waits for the ISO revocation check. If the check is incomplete, the confirmation dialog says so.

### Key Features

- **Bootable Windows & Linux Installers:** GPT and MBR layouts (UEFI & BIOS), NTFS with automatic UEFI:NTFS partition for > 4 GB files, automatic splitting of both standard `install.wim` and solid `install.esd`/WIM into FAT32-compatible `.swm` parts, and Linux Live persistence (ext3) for Ubuntu/Debian GRUB ISOs.
- **Windows User Experience:** generates `Autounattend.xml` / `Unattend.xml` to bypass TPM/Secure Boot/RAM checks, create a local administrator with a random temporary password, skip online Microsoft account setup, copy regional/timezone/keyboard settings from Mac, prevent automatic BitLocker encryption, reduce bundled apps/Fast Startup, apply Windows UEFI CA 2023 (`EFI_EX`), enable S Mode, offer SkuSiPolicy, or target an existing partition.
- **Windows To Go (Experimental):** deploys Windows directly from an ISO, WIM, ESD, or split SWM onto a 32 GB+ USB SSD, patching offline `SYSTEM` and `BCD` hives on macOS with zero Windows PE step.
- **Broad Filesystems & Local ReFS:** FAT16, FAT32, exFAT, NTFS, ext2/3/4, UDF (revisions 1.02–2.60), and **ReFS 3.4 / 3.7 / 3.14** (4 KB or 64 KB clusters), including **4096-byte logical sector (4Kn)** support for compatible GPT layouts.
- **USB Backup & Extra Image Formats:** save an entire USB drive (*read-only*) to `.vhd` (fixed) or `.img` and verify the saved file by reading it back and comparing SHA-256. Choose IMG above 2 TiB. DD mode supports hybrid ISO, IMG, RAW, DD, BIN, DMG, **fixed & dynamic VHD**, **single-image ZIP**, and `.xz`, `.gz`, `.bz2`.
- **DOS & Legacy BIOS Bootloaders:** offline FreeDOS 1.4, MS-DOS 8.0 (SHA-256 verified `diskcopy.dll`), Syslinux 4.07 & 6.04-pre1, GRUB 2.14, Grub4DOS 0.4.6a, old BIOS compatibility fixes (extra `0xEA` partition), and Rufus MBR with selectable BIOS ID (`0x80`–`0x83`).
- **Safety, Diagnostics & ISO Downloader:**
  - **Fake-capacity detection (*write-read*):** writes a unique deterministic pattern to every sector, flushes, and reads back the full volume to catch wrap-around and silent write drops (alongside 1–4 pass read-only scans).
  - **UEFI Secure Boot DBX verification:** computes PE/COFF Authenticode SHA-256 hashes of EFI bootloaders and checks them against bundled Microsoft DBX revocation lists (`.efiauth2` for x64, ARM64, IA32, ARM).
  - **Built-in ISO Downloader & GitHub OTA Updates:** official Ubuntu, Debian, and **UEFI Shell (pbatard)** catalogs with automatic SHA-256 verification, Microsoft Windows 10 & Windows 11 (x64/ARM64) pages, direct HTTPS links, and **native in-app OTA updates via GitHub Releases** (downloads `.dmg`/`.zip`, verifies GitHub `digest` SHA-256 + `codesign`, installs atomically, and relaunches with zero external hosting).
  - **6 UI Languages:** English, Bahasa Indonesia, Bahasa Melayu, Deutsch, 日本語, and 简体中文.

### How It Works

#### User Workflow
1. Download `Rufus-1.5.dmg` from [Releases](https://github.com/rizkyghofur/rufus_for_mac/releases), open the disk image, and drag `Rufus.app` to **Applications** (`/Applications`). (`Rufus-1.5.zip` is also available.)
2. Connect a USB drive (or enable *Include fixed USB disks* for external USB SSDs/HDDs) and select it. Internal macOS drives and virtual disks are never offered.
3. Click **SELECT**, drag an image onto the window, or open the **Download ISO…** menu (or use the save button next to the device picker to back up a USB drive to `.vhd`/`.img`).
4. Choose partition scheme, file system, and optional **Windows User Experience…** settings.
5. Click **START**, double-check device name, `/dev/diskN` node, and capacity in the confirmation prompt, then confirm erasure.

#### Technical Pipeline
1. **Strict Device Validation (`UsbDisk.swift`):** enumerates writable external USB whole-disks via IOKit + Disk Arbitration and re-validates the IOKit Registry Entry ID before every destructive step.
2. **Isolated Sparse Staging (`BootMedia.swift`, `MediaLayout.swift`):** staged layouts (NTFS + UEFI:NTFS, Windows To Go, FAT16/32, ext2/3/4, UDF, ReFS, BIOS loaders) are formatted inside private sparse temporary files first, so helper binaries never receive a physical device path.
3. **Least-Privilege Device Access (`DiskAccess.c`, `Transfer.swift`):** opens `/dev/rdiskN` via macOS's built-in `/usr/libexec/authopen` helper (`O_RDWR` for writes, `O_RDONLY` for USB backups) so the app itself never runs as root.
4. **Ordered Write & Read-Back Verification:** transfers allocated data extents (`SEEK_DATA`), backup GPT tail, and finally primary MBR/GPT in 1 MiB `F_NOCACHE` blocks, flushes the device cache (`DKIOCSYNCHRONIZECACHE` / `fsync`), and verifies written bytes when enabled.

### Build, Test & Release

Zero Homebrew or SwiftPM dependencies required. Requires Xcode with macOS SDK (app target macOS 13.0, test target macOS 14.0).

```sh
./test.sh    # Run all 42 XCTest cases (unit, virtual disk, integration & UI previews)
./build.sh   # Build Universal Release (arm64 + x86_64) and verify code signatures
./release.sh # Build, verify Vendor SHA-256 inputs, and generate release DMG & ZIP packages
```

Optional Developer ID signing and Apple notarization:
```sh
SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE="your-profile" ./release.sh
```

See [docs/en/RESEARCH.md](docs/en/RESEARCH.md), [docs/en/WINDOWS.md](docs/en/WINDOWS.md), [ChangeLog.txt](ChangeLog.txt), [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), [LICENSE.txt](LICENSE.txt), [Vendor/README.md](Vendor/README.md), and [Rufus/Boot/NOTICE.txt](Rufus/Boot/NOTICE.txt) for architecture notes, changelog, contributing guide, security policy, GPL-3.0 license, and third-party notices.

### Known Limitations

- Legacy BIOS boot modes, Windows To Go, and ReFS 3.4/3.7 require 512-byte logical sectors; 4096-byte (4Kn) sectors are supported for GPT formatting (FAT16, FAT32, NTFS, UDF, ext2/3/4, ReFS 3.14) and GPT installers.
- Automated tests cover virtual disks, synthetic Windows WIM/ESD/SWM images, BIOS emulation (SeaBIOS/v86), and local ReFS strict checks; physical PC UEFI/Windows To Go boot and real Windows ReFS read/write tests remain recommended on spare hardware.
