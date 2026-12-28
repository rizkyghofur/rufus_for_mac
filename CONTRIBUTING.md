# Contributing to Rufus for Mac

**[English](#english)** · **[Bahasa Indonesia](#bahasa-indonesia)**

---

## English

Thank you for your interest in contributing to **Rufus for Mac**!

### Project Scope
- Independent native Swift macOS 13+ application (`arm64` + `x86_64`) with zero Homebrew or SwiftPM dependencies.
- Follows the workflow of [Rufus for Windows](https://github.com/pbatard/rufus) while respecting macOS APIs (IOKit, Disk Arbitration, `authopen`, AppKit, SwiftUI).
- All contributions are licensed under the **GNU General Public License v3.0** ([LICENSE.txt](LICENSE.txt)).

### Development Workflow
1. Fork and clone the repository.
2. Run the full test suite before and after making changes:
   ```sh
   ./test.sh
   ```
3. Build and verify the Universal Release app:
   ```sh
   ./build.sh
   ```
4. If your change affects packaging or release assets, also verify:
   ```sh
   ./rilis.sh --tanpa-build
   ```

### Safety & Testing Guidelines
- Never auto-select target disks or relax checks that exclude internal macOS system drives and virtual disks.
- Keep external formatters and helpers isolated to temporary staging files (`BootMedia` / `MediaLayout`); only verified raw transfer code should touch `/dev/rdiskN`.
- Add or update XCTest coverage in `RufusTests/` using temporary files or virtual disks, and state explicitly whether physical USB/PC boot testing was performed.
- Do not commit `build/`, `landing/`, binaries outside `Rufus/Boot/`, credentials, or Xcode user state.

### Pull Requests
- Use clear, focused commits (e.g. `feat:`, `fix:`, `docs:`, `build:`, `test:`).
- Fill out `.github/pull_request_template.md` and note test output from `./test.sh`.
- For security issues, follow [SECURITY.md](SECURITY.md) instead of opening a public PR or issue.

---

## Bahasa Indonesia

Terima kasih atas minat Anda untuk berkontribusi di **Rufus for Mac**!

### Ruang Lingkup Proyek
- Aplikasi macOS 13+ asli berbasis Swift (Universal `arm64` + `x86_64`) tanpa dependensi Homebrew maupun SwiftPM.
- Mengikuti alur kerja [Rufus untuk Windows](https://github.com/pbatard/rufus) dengan API macOS asli (IOKit, Disk Arbitration, `authopen`, AppKit, SwiftUI).
- Seluruh kontribusi dirilis di bawah **GNU General Public License v3.0** ([LICENSE.txt](LICENSE.txt)).

### Alur Pengembangan
1. Fork dan clone repositori ini.
2. Jalankan seluruh rangkaian uji sebelum dan sesudah perubahan:
   ```sh
   ./test.sh
   ```
3. Build dan verifikasi aplikasi Release Universal:
   ```sh
   ./build.sh
   ```
4. Jika perubahan menyentuh skrip paket/rilis, verifikasi juga:
   ```sh
   ./rilis.sh --tanpa-build
   ```

### Pedoman Keamanan & Pengujian
- Jangan pernah memilih disk tujuan secara otomatis atau melonggarkan filter yang mengecualikan disk internal macOS dan disk virtual.
- Pertahankan isolasi berkas sementara (`BootMedia` / `MediaLayout`) agar utilitas eksternal tidak pernah menerima node perangkat fisik secara langsung.
- Tambahkan atau perbarui pengujian XCTest di `RufusTests/` dengan berkas sementara atau disk virtual, dan jelaskan secara jujur mana yang sudah diuji di perangkat fisik dan mana yang baru sintetis.
- Jangan commit `build/`, `landing/`, kredensial, atau state lokal Xcode.

### Pull Request
- Gunakan pesan commit yang jelas dan terfokus (`feat:`, `fix:`, `docs:`, `build:`, `test:`).
- Lengkapi `.github/pull_request_template.md` beserta hasil `./test.sh`.
- Untuk laporan kerentanan keamanan, ikuti [SECURITY.md](SECURITY.md) alih-alih membuka issue atau PR publik.
