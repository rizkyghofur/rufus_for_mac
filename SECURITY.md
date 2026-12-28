# Security Policy

**[English](#reporting-a-security-vulnerability)** · **[Bahasa Indonesia](#melaporkan-kerentanan-keamanan)**

---

## Supported Versions

| Version | Supported |
|---|---|
| `1.5.x` | Yes |
| `< 1.5` | No |

## Reporting a Security Vulnerability

To report a **security** vulnerability in **Rufus for Mac** (for example, an issue that could allow unauthorized privilege escalation, destructive writes to unintended/internal disks, unsafe archive/image parsing, or code execution when handling untrusted media or manifests), please e-mail **rizky.abdulghofur@gmail.com**.

Please do **NOT** use the e-mail above for regular bug reports, feature requests, or general help creating bootable drives. Instead, open an issue at https://github.com/rizkyghofur/rufus_for_mac/issues.

> **Scope note:** Rufus for Mac is an independent Swift implementation for macOS and is unaffiliated with Pete Batard or Rufus for Windows. If your report affects upstream Rufus for Windows, please report it directly via https://github.com/pbatard/rufus/blob/master/SECURITY.md.

For any security vulnerability report, please include:
- A clear description of the vulnerability and affected component or file.
- Steps to reproduce or a minimal proof of concept (without sharing personal serial numbers or sensitive disk data).
- The version of Rufus for Mac, macOS version, and CPU architecture (`arm64` or `x86_64`).

We kindly ask you to follow [responsible disclosure](https://en.wikipedia.org/wiki/Responsible_disclosure) practices. In return, we will endeavour to acknowledge and respond to security vulnerability reports within **48 hours**.

---

## Melaporkan Kerentanan Keamanan

Untuk melaporkan kerentanan **keamanan** pada **Rufus for Mac** (misalnya celah eskalasi hak akses, risiko penulisan ke disk internal atau perangkat yang tidak dipilih, kesalahan parsing image/arsip yang tidak aman, atau eksekusi kode dari berkas tidak tepercaya), kirim e-mail ke **rizky.abdulghofur@gmail.com**.

**JANGAN** gunakan e-mail di atas untuk laporan bug biasa, permintaan fitur, atau kendala umum pembuatan flashdisk bootable. Untuk keperluan tersebut, buat issue di https://github.com/rizkyghofur/rufus_for_mac/issues.

> **Catatan cakupan:** Rufus for Mac adalah implementasi Swift independen untuk macOS dan tidak terafiliasi dengan Pete Batard maupun Rufus untuk Windows. Jika laporan Anda terkait Rufus untuk Windows, laporkan langsung melalui https://github.com/pbatard/rufus/blob/master/SECURITY.md.

Sertakan informasi berikut saat melapor:
- Penjelasan singkat kerentanan serta komponen atau berkas terdampak.
- Langkah reproduksi atau *proof of concept* minimal (tanpa menyertakan nomor seri perangkat atau data sensitif).
- Versi Rufus for Mac, versi macOS, serta arsitektur Mac (`arm64` atau `x86_64`).

Mohon patuhi praktik [responsible disclosure](https://en.wikipedia.org/wiki/Responsible_disclosure). Kami berupaya menanggapi laporan kerentanan keamanan dalam waktu **48 jam**.
