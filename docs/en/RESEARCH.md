[Bahasa Indonesia](../RISET.md) · **English**

# macOS Port Notes

## Platform Boundaries
The [Rufus project](https://github.com/pbatard/rufus) and its [reference dialog](https://rufus.ie/pics/screenshot1_en.png) serve as the workflow reference. SwiftUI, AppKit, Disk Arbitration, IOKit, CryptoKit, and built-in macOS utilities replace Windows APIs. Since [macOS Catalina](https://support.apple.com/en-us/103076), i386 applications can no longer run on macOS, so Intel support targets `x86_64`.

## Pre-Erase Flow
1. The device list is enumerated from `IOMedia`. Each candidate must be a single whole disk, external, writable, and connected over USB. Fixed USB disks appear only when explicitly enabled. Additional validation checks disk identity and confirms macOS is running from internal storage. Every selection tracks the IOKit Registry Entry ID rather than relying only on a reusable BSD disk number.
2. The confirmation dialog displays the device name, BSD node, and capacity, with Cancel as the default choice. After confirmation, `diskutil` and IOKit re-verify identity, physical status, writability, and capacity. Do not unplug or swap devices during the process.
3. Images must be regular files. Modification timestamp, byte length, and file header are re-checked before writing. The file stays open and the disk is unmounted without forcing. In UEFI mode, all paths and estimated capacity are checked upfront; forbidden names, symlinks, filename collisions, sources without a recognized EFI loader, and oversized files abort the run.
4. Raw write mode opens `/dev/rdiskN`. When privilege elevation is required, macOS's built-in `authopen` prompts the user and passes the file descriptor back to the app. The app never stores passwords. Writes run in 1 MiB chunks aligned to 512- or 4096-byte sectors, followed by a cache flush and read-back verification if enabled. Stale backup GPT headers on the final sector beyond the written image are cleared when detected.
5. For FAT32/exFAT formatting and standard GPT/FAT32 installs without persistence, `diskutil` creates the partition scheme and volume. Custom cluster sizes use `newfs_msdos` or `newfs_exfat`. The data partition is located from the partition list, then its parent disk, filesystem type, label, and mount path are verified. On this GPT/FAT32 installer path, verification runs after unmounting and remounting the volume read-only.

Re-validation does not make `diskutil` operations atomic. Do not swap devices during an operation. Force quitting, power loss, unplugging, permission failures, or formatting failures after writing begins can leave media needing a reformat.

## Windows
[Microsoft's split WIM documentation](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/split-a-windows-image--wim--file-to-span-across-multiple-dvds?view=windows-11) describes spanning multiple SWM files on FAT32. The local implementation relocates compressed resources without re-encoding, targeting 3800 MiB per part. Automated tests use small synthetic WIM fixtures; validation with a real Windows installer larger than 4 GB is still required.

## Physical Hardware Verification Checklist
- Use an empty test flash drive and disconnect important storage before starting. Test on both Intel and Apple Silicon Macs, with and without removable-volume permission prompts.
- Test Microsoft-signed Windows ISOs, WIM files larger than 4 GB, x64 and ARM64 EFI loaders, and booting on matching UEFI PCs. Also verify GPT partition recognition on firmware that only inspects the first EFI partition.
- Test hybrid Linux ISOs in DD mode, verify checksums on a separate machine, and boot into the menu. Do not continue installing onto a system disk when only testing boot.
- Test cancellation, full media, swapping devices before confirmation, and write failures. Record error codes without sharing filenames or serial numbers.

## Version 1.5 Testing

- The 42 tests cover exFAT on MBR, inconsistent dynamic VHD metadata, simulated backup data and footer corruption, delayed and failed DBX scans, and GPT NTFS installer creation on 4Kn media.
- The 4Kn FAT12 image passed fsck_msdos. An independent extraction found 16 identical files on the 512-byte and 4096-byte EFI volumes. Firmware boot on a physical 4Kn drive remains untested.
- Rufus reads the backup through the temporary file descriptor before renaming it. VHD is limited to 2 TiB. Choose IMG for larger disks.

## Version 1.4 Testing

- 38 XCTest cases passed with 0 skipped (0 failed, 0 skipped) on `arm64`: 13 `BootTests`, 1 `PreviewTests`, 8 `ReleaseTests`, 12 `RufusTests`, and 4 `VirtualDiskTests`.
- Newly automated features verified: USB backup to `.img` and `.vhd` (fixed), dynamic `.vhd` expansion with partial bitmaps, single-image `.zip` extraction with size bounds, *write-read* fake-capacity detection (including simulated wrap-around, silent write drop on 4096-byte sectors, and cancellation), GitHub release parser for UEFI Shell + `#update` manifest, FAT16 + `fsck_msdos -n`, 4Kn (4096-byte sector) GPT layouts for FAT16/ext4/UDF/ReFS 3.14, old BIOS compatibility fixes (`0xEA`) + Rufus MBR BIOS ID (`0x81`), parser for 4 Microsoft UEFI DBX revocation lists (`.efiauth2`: 291 x64, 22 arm64, 47 ia32, 16 arm) & PE Authenticode SHA-256 hashing, splitting solid `install.esd` into `.swm` for FAT32, and 6 UI languages (`id`, `en`, `ms`, `de`, `ja`, `zh-Hans`).
- Apple notarization (`SIGN_ID` + `NOTARY_PROFILE` in `build.sh`/`release.sh`) has not been run yet because no `Developer ID Application` certificate is configured. Physical UEFI/Windows To Go boot and real-Windows ReFS read/write checks still require physical hardware.

## Version 1.3 Testing

- 28 XCTest cases passed with 0 skipped, covering all earlier tests plus synthetic Windows To Go (WIM, split SWM, and ARM64 ESD) and local ReFS formatting for versions 3.4, 3.7, and 3.14 with 4 KB and 64 KB clusters.
- Full-disk ReFS image transfer tests verify GPT (3.4, 4 KB cluster) and MBR (3.14, 64 KB cluster): primary and backup VBR placement at partition boundaries, 3 `SUPB` superblock copies (LCNs `0x1E`, `clusters - 2`, `clusters - 3`), 2 `CHKP` checkpoints with GUID/volsig and 13 roots, GPT/MBR partition headers, and partition scheme detection via `hdiutil attach -readonly -nomount`.
- Download link checks verified HTTP 200 responses for Ubuntu 26.04/24.04 `SHA256SUMS` catalogs and ISO files, Debian amd64/arm64, Microsoft Windows 11 x64/ARM64 pages, and `diskcopy.dll`. Physical Windows To Go boot and Windows ReFS read/write tests have not yet been performed.

## Version 1.2 Testing

- 27 XCTest cases covering input validation, virtual disk operations, Windows XML, UDF, NTFS-staged ReFS, synthetic `EFI_EX`, downloads via `URLProtocol`, synthetic `boot.wim`, GPT and MBR layouts, and Indonesian/English UI screenshots.
- All six UDF revisions passed `fsck_udf -n` on read-only virtual disks. In the ReFS staging test, `wimlib` read back the token and script from NTFS. `Format-Volume` was not run on Windows.
- MS-DOS reached `C:\>` in SeaBIOS and v86 with a 128 MiB image, tested using both local files and HTTPS download from Microsoft. The Microsoft download matched `DISKCOPY_HASH` in Rufus 4.16. The DLL is handled strictly as data.
- The native downloader fetched the 9 MiB iPXE ISO from `https://boot.ipxe.org/ipxe.iso` and matched `shasum`. Testing did not download a full Windows ISO. Microsoft portals and third-party URLs may change over time.
- All Windows results rely on synthetic fixtures. See the [Windows support matrix](WINDOWS.md) and the physical testing scope above.

## Version 1.1 Testing

21 XCTest cases passed with 0 skipped using temporary files and virtual devices. NTFS and FreeDOS also ran through `UsbWriter` and read-back verification on a 768 MiB virtual disk. GPT tests verified backup headers, the `UEFI:NTFS` partition, and reading an EFI binary back from NTFS. Windows To Go tests used synthetic WIMs, edition indices, PE architecture mismatches, mixed-case filenames, scripts, and target markers. [Windows Setup answer file](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-setup-automation-overview?view=windows-11) tests covered XML validation, copy and verification, NTFS read-back, and name collision rejection. No Windows code was executed.

BIOS boot testing used v86 0.5.530, SeaBIOS 1.16.2, and 128 MiB images produced by `BootMedia`. FreeDOS reached `C:\>`, Syslinux 4.07 and 6.04-pre1 reached `boot:`, while GRUB 2.14 and Grub4DOS 0.4.6a reached `grub>`. GRUB 2.16 without matching companion modules dropped to rescue mode, so releases bundle GRUB 2.14 core with matching `i386-pc` modules. Custom kernels and configuration files still must be provided for standalone bootloaders.

`BootMedia` builds temporary partition files before requesting disk access. Under this architecture, external helpers only receive temporary files and source paths. `MediaLayout` writes allocated data, the tail of the disk, and finally the start of the disk. Primary and backup GPT tables include CRC32 checksums, and verification reuses the same file descriptor after flushing. Physical hardware testing is still needed to confirm firmware and driver behavior.

For Windows To Go, see [Winpeshl.ini](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpeshlini-reference-launching-an-app-when-winpe-starts?view=windows-11) and [BCDBoot](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/bcdboot-command-line-options-techref-di?view=windows-11). Inspect the selected partition before confirming in WinPE on an isolated test machine. Ensure subsequent boots load the USB OS, internal drives remain offline, and internal boot settings remain untouched.

## Version 1.0 Local Results

- Xcode 27.3, Swift 6.4.4, macOS 27.3.1 on Apple Silicon. 11 tests passed with 0 failures or skipped tests.
- Integration tests used a 768 MiB virtual disk for DD, MBR/exFAT, and GPT/FAT32 with 4096-byte clusters. The test ISO contained a synthetic EFI layout; these tests verify file integrity, not booting.
- Extracted release bundle passed `codesign --verify --deep --strict`. Both `arm64` and `x86_64` (under Rosetta) processes launched and exited cleanly. Physical Intel Macs and older macOS versions have not been tested.
- The landing page was verified in Chrome at 320, 390, 960, and 1280 px widths across languages, themes, guides, downloads, and SHA-256 values.
