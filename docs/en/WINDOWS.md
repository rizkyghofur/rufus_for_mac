[Bahasa Indonesia](../WINDOWS.md) · **English**

# Windows Support in Rufus for Mac 1.4

The implementation reference is [Rufus 4.16](https://github.com/pbatard/rufus/tree/v4.16), specifically [option selection](https://github.com/pbatard/rufus/blob/v4.16/src/rufus.c) and [Windows User Experience](https://github.com/pbatard/rufus/blob/v4.16/src/wue.c). The Swift panel exposes the option groups below. Choices are applied to the copy written onto the destination media, never to the source ISO.

| Option | Mechanism and Limitations |
|---|---|
| TPM, Secure Boot, RAM requirements | Writes `LabConfig` values during the `windowsPE` setup phase. Does not alter firmware. Newer Windows Setup builds may ignore these flags. |
| Microsoft account | Applies OOBE and `BypassNRO` according to Windows build support. Creating a local account is separate and optional. |
| Local account | Creates an Administrator account with a random temporary password. The XML representation is reversible — record the password when shown, change it after first sign-in, and safeguard the USB drive. The app never creates blank-password accounts. |
| Regional settings | Sets PC name, locale, time zone, and keyboard input. Mac-to-Windows time zone mapping covers common zones; UI language still depends on language packs present in the ISO. |
| Privacy | Disables Express settings and reduces OOBE prompts. This does not guarantee all telemetry stops. |
| Device encryption | Sets [PreventDeviceEncryption](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-securestartup-filterdriver-preventdeviceencryption) for Setup only. Verify BitLocker/encryption status after installation. |
| App & UX adjustments | Policies for OneDrive, new Outlook, Teams and Copilot, search, recommendations, news, Start, context menu, Edge, and Fast Startup. Not every cosmetic tweak from Windows Rufus is mirrored. |
| Unattended installation | [InstallTo](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-setup-imageinstall-osimage-installto) requires an existing Windows partition and a valid WIM image index. Never assume two PCs share the same disk number. No disk-wipe or full repartitioning command is emitted. |
| Windows UEFI CA 2023 bootloader | Extracts `EFI_EX` binaries and matching fonts from `boot.wim` for the target architecture. For Windows To Go, files come from the `Boot` directory inside the chosen Windows edition. Use verified official ISOs; the app does not validate firmware Secure Boot trust chains. |
| SkuSiPolicy | Setup can offer the installed Windows policy on first sign-in. Review [KB5042562](https://support.microsoft.com/help/5042562), update Windows, WinRE, and recovery media, then confirm `APPLY` on the PC. UEFI lockdowns can prevent booting; do not delete or overwrite an active policy. |
| S Mode | Writes [SkuPolicyRequired](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-codeintegrity-skupolicyrequired) in the `offlineServicing` pass. Incompatible command-based tweaks and local account options are rejected. |
| Keep internal disks offline | By default, Windows To Go writes `SanPolicy` 4 into the offline registry. Do not test this media on a PC holding critical data before physical verification. |

## Creating Windows To Go on macOS

[Microsoft discontinued Windows To Go](https://learn.microsoft.com/en-us/windows/deployment/planning/windows-to-go-overview) starting with Windows 10 version 2004. This experimental flow requires a trusted Windows image matching the target PC's CPU architecture and firmware. Use an empty test drive with 512-byte logical sectors; all existing partitions on the target drive will be erased.

1. Click **SELECT** and open a Windows ISO, then choose **Windows To Go**. WIM, ESD, and SWM files can also be opened directly. For split SWM images, select the first part and keep all parts with their original filenames in the same folder. The app reads edition indices from the Windows image metadata.
2. Select a USB SSD of at least 32 GB. Keep temporary free space on your Mac equal to the extracted edition size plus roughly 3 GiB. Choose GPT for UEFI. MBR supports UEFI and adds legacy BIOS boot on x86/x64 editions that include PCAT boot files. ARM64 uses UEFI only.
3. Choose an edition. If needed, open **Windows User Experience**. Leave internal disks offline, and do not rely on `SanPolicy` as the sole safeguard for drives containing important data.
4. Review the target drive, enable verification, and start. The app deploys Windows onto NTFS and creates a 512 MiB FAT32 boot partition. Boot manager files, EFI binaries, legacy BIOS bootloaders (when applicable), and the BCD template are extracted from the selected edition itself; the app bundles no Windows files.
5. When finished, eject the drive safely and select it from the test PC's boot menu. Windows still runs device detection and initial setup on first boot. Creating the drive does not require Windows PE, `BCDBoot`, or a Windows PC.

### How It Works and Limitations

- [wimlib](https://wimlib.net/) applies the Windows image to NTFS. [hivex](https://libguestfs.org/hivex.3.html) edits copies of `SYSTEM` and `BCD-Template` directly on macOS. The app reopens every written hive and verifies the resulting values.
- The BCD store records the GPT disk and partition GUIDs, or the MBR disk signature and partition byte offset. The first partition holds the boot manager; the second becomes `device` and `osdevice` for `winload`. Do not change partition identifiers after creation.
- `SYSTEM` updates the ControlSet pointed to by `Select/Default`, enabling `PortableOperatingSystem` and applying `SanPolicy` or `SkuPolicyRequired` when selected. Custom OOBE settings are written to `Windows/Panther/Unattend.xml`. Individual option behavior depends on the Windows edition.
- If the USB drive fails to boot, check CPU architecture, firmware mode, USB boot support, and Secure Boot certificate trust. Do not weaken PC security settings merely to boot test media.

## Formatting ReFS Locally on Mac

1. Enable *Include fixed USB disks* under advanced drive properties. Choose an empty external USB SSD or HDD and verify its name and capacity.
2. Choose **Non bootable → ReFS (Beta)**. Select version 3.4, 3.7, or 3.14 according to target Windows support, and pick 4 KB or 64 KB clusters. Volumes require at least 1152 MiB and must be smaller than 3.75 TiB; partition size is rounded down to a 64 MiB multiple.
3. Keep verification enabled and double-check disk identity before confirming erasure. macOS builds and checks the volume inside a temporary file before copying it to USB, with no follow-up Windows formatting script needed.
4. The app does not install a macOS ReFS driver. If macOS prompts to initialize the disk, click Ignore and eject safely. Verify that the target Windows PC can mount, write, read, and reopen the volume with test files before storing important data.

The formatter uses a macOS port of [linux-refs 2.0.0-beta6](https://github.com/nvaert1986/linux-refs/releases/tag/v2.0.0-beta6). Only empty temporary staging files are accepted by the formatter. Internal structural checks and sector comparison do not guarantee full Windows compatibility.

## Test Status

Automated tests use virtual partitions and synthetic Windows images. BCD generation, hive patching, NTFS contents, EFI boot options, ReFS formatting, and sector transfers are verified on macOS. Real Windows installations, physical PC booting, and mounting formatted ReFS volumes on Windows have not been tested yet — always use spare hardware.
