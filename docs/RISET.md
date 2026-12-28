**Bahasa Indonesia** · [English](en/RESEARCH.md)

# Catatan port macOS

## Batas platform
[Proyek Rufus](https://github.com/pbatard/rufus) dan [dialog acuan](https://rufus.ie/pics/screenshot1_en.png) dipakai untuk memahami urutan kerja. SwiftUI, AppKit, Disk Arbitration, IOKit, CryptoKit dan utilitas bawaan macOS menggantikan API Windows. Sejak [macOS Catalina](https://support.apple.com/en-us/103076), aplikasi i386 tidak dapat dijalankan. Intel berarti x86_64.

## Alur sebelum penghapusan
1. Daftar perangkat diambil dari IOMedia. Perangkat harus berupa satu disk penuh, eksternal, bisa ditulis, dan berprotokol USB. Disk tipe fixed hanya muncul jika diaktifkan. Verifikasi tambahan meminta identitas disk dan memeriksa bahwa macOS berjalan dari penyimpanan internal. Setiap pilihan mengacu pada ID registri IOKit, bukan hanya nomor disk yang dapat dipakai lagi.
2. Konfirmasi menampilkan nama, BSD node dan kapasitas. Pilihan batal menjadi bawaan. Setelah persetujuan, diskutil dan IOKit memeriksa kembali identitas, status fisik, writable dan kapasitas. Jangan cabut atau ganti perangkat selama proses.
3. Image harus berupa file biasa. Tanggal, panjang dan header diperiksa kembali. File dibiarkan terbuka dan disk dilepas tanpa force. Dalam mode UEFI, semua jalur serta perkiraan kapasitas diperiksa dahulu. Nama terlarang, tautan, tabrakan nama, sumber tanpa loader EFI yang dikenali dan berkas yang terlalu besar menghentikan proses.
4. Mode mentah membuka /dev/rdiskN. Bila perlu, authopen bawaan sistem meminta izin dan menyerahkan deskriptor ke aplikasi. Aplikasi tidak menyimpan sandi. Penulisan berukuran 1 MiB dengan penyesuaian sektor 512 atau 4096 byte, diikuti flush dan perbandingan ulang jika diaktifkan. Header GPT cadangan lama pada sektor terakhir di luar image dihapus bila terdeteksi.
5. Pada format FAT32/exFAT dan instalasi standar GPT/FAT32 tanpa persistensi, diskutil membuat skema dan volume. Ukuran klaster khusus menggunakan newfs_msdos atau newfs_exfat. Partisi data dicari dari hasil list, lalu parent disk, jenis sistem file, label dan lokasi mount diperiksa. Pada jalur instalasi GPT/FAT32 ini, verifikasi dilakukan setelah volume dilepas lalu dipasang hanya-baca.

Pemeriksaan ulang tidak membuat operasi diskutil atomik. Jangan menukar perangkat selama proses. Penghentian paksa, kehilangan daya, pencabutan perangkat, kegagalan izin atau format setelah proses dimulai dapat meninggalkan media yang perlu diformat ulang.

## Windows
[Dokumentasi Microsoft untuk split WIM](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/split-a-windows-image--wim--file-to-span-across-multiple-dvds?view=windows-11) menjelaskan penggunaan beberapa berkas SWM pada FAT32. Implementasi lokal memindah resource terkompresi tanpa mengubah isinya dengan target 3800 MiB per bagian. Tes menggunakan fixture WIM sintetis ukuran kecil. Validasi installer Windows nyata berukuran lebih dari 4 GB tetap diperlukan.

## Pengujian lanjutan di perangkat fisik
- Gunakan flashdisk uji kosong dan cabut media penting sebelum mulai. Coba pada Mac Intel dan Apple Silicon, dengan dan tanpa permintaan izin akses perangkat lepas-pasang.
- Uji ISO Windows bertanda tangan dari Microsoft, WIM di atas 4 GB, EFI x64 dan ARM64, serta boot pada PC UEFI yang cocok. Periksa juga pembacaan partisi GPT pada firmware yang hanya mencari partisi EFI pertama.
- Uji Linux hybrid dengan DD, verifikasi checksum di komputer terpisah dan masuk ke menu boot. Jangan lanjut instalasi ke disk sistem saat hanya menguji boot.
- Uji pembatalan, perangkat penuh, ganti perangkat sebelum konfirmasi dan kegagalan tulis. Catat kode kesalahan tanpa mengirim nama file atau nomor seri.

## Pengujian versi 1.5

- Paket uji berisi 42 tes. Kasus baru meliputi pemilihan exFAT dengan MBR, VHD dinamis yang rusak, perubahan data dan footer saat verifikasi cadangan, penundaan atau kegagalan pemeriksaan DBX, serta installer NTFS pada GPT 4Kn.
- Pemeriksaan FAT12 pada citra EFI 4Kn menggunakan fsck_msdos. Perbandingan isi kedua citra menemukan 16 berkas identik. Ini belum membuktikan kompatibilitas firmware PC fisik.
- Versi ini membaca ulang IMG dan VHD dari deskriptor berkas sementara sebelum mengganti nama. Format VHD dibatasi sampai 2 TiB. Gunakan IMG untuk disk yang lebih besar.

## Pengujian versi 1.4

- 38 tes XCTest lulus tanpa tes dilewati (0 gagal, 0 dilewati) pada arsitektur `arm64`: 13 `BootTests`, 1 `PreviewTests`, 8 `ReleaseTests`, 12 `RufusTests`, dan 4 `VirtualDiskTests`.
- Fitur baru yang teruji otomatis: simpan USB ke `.img` dan `.vhd` (fixed), ekspansi `.vhd` dynamic dengan bitmap parsial, dekompresi `.zip` satu image dengan batas ukuran, uji kapasitas palsu *write-read* (termasuk simulasi *wrap-around*, *silent drop* pada sektor 4096-byte, dan pembatalan), parser rilis GitHub UEFI Shell + manifest `#update`, FAT16 + `fsck_msdos -n`, skema GPT 4Kn (4096-byte) untuk FAT16/ext4/UDF/ReFS 3.14, perbaikan BIOS lama (`0xEA`) + Rufus MBR BIOS ID (`0x81`), parser 4 daftar cabut Microsoft UEFI DBX (`.efiauth2`: 291 x64, 22 arm64, 47 ia32, 16 arm) & hash PE Authenticode SHA-256, pemecahan `install.esd` solid menjadi `.swm` untuk FAT32, serta 6 bahasa antarmuka (`id`, `en`, `ms`, `de`, `ja`, `zh-Hans`).
- Notarisasi Apple (`SIGN_ID` + `NOTARY_PROFILE` di `build.sh`/`release.sh`) belum dijalankan karena belum ada sertifikat `Developer ID Application`. Boot fisik UEFI/Windows To Go dan uji baca/tulis ReFS di Windows nyata tetap memerlukan perangkat fisik.

## Pengujian versi 1.3

- 28 tes XCTest lulus tanpa tes dilewati, mencakup seluruh uji versi sebelumnya ditambah Windows To Go sintetis (WIM, SWM terpecah, dan ESD ARM64) serta format ReFS lokal versi 3.4, 3.7 dan 3.14 untuk klaster 4 KB dan 64 KB.
- Pengujian transfer citra disk penuh ReFS memeriksa skema GPT (3.4, klaster 4 KB) dan MBR (3.14, klaster 64 KB): penempatan VBR utama dan cadangan di batas partisi, 3 salinan superblock `SUPB` (LCN `0x1E`, `clusters - 2`, `clusters - 3`), 2 checkpoint `CHKP` beserta GUID/volsig dan 13 root, header partisi GPT/MBR, serta deteksi skema partisi lewat `hdiutil attach -readonly -nomount`.
- Pemeriksaan tautan unduhan memastikan katalog `SHA256SUMS` dan berkas ISO Ubuntu 26.04/24.04, Debian amd64/arm64, halaman Microsoft Windows 11 x64/ARM64, serta `diskcopy.dll` merespons HTTP 200. Boot fisik Windows To Go dan uji baca/tulis ReFS di Windows tetap belum dilakukan.

## Pengujian versi 1.2

- 27 tes XCTest mencakup validasi input, operasi disk virtual, XML Windows, UDF, ReFS tahap NTFS, EFI_EX sintetis, unduhan melalui URLProtocol, boot.wim sintetis, tata letak GPT serta MBR, dan tangkapan antarmuka Indonesia/Inggris.
- Keenam revisi UDF lulus fsck_udf -n melalui disk virtual hanya-baca. Dalam pengujian ReFS, wimlib membaca ulang token dan skrip dari NTFS. Format-Volume belum dijalankan di Windows.
- MS-DOS mencapai C:\> di SeaBIOS dan v86 dengan image 128 MiB. Pengujian menggunakan berkas lokal dan pengunduhan HTTPS dari Microsoft. Sumber dari Microsoft memiliki SHA-256 yang sama dengan DISKCOPY_HASH di Rufus 4.16. DLL diperlakukan sebagai data.
- Pengunduh asli menyalin ISO iPXE 9 MiB dari https://boot.ipxe.org/ipxe.iso dan hasilnya cocok dengan shasum. Pengujian tidak mengunduh ISO Windows penuh. Portal Microsoft dan tautan tertentu dapat berubah.
- Semua hasil Windows memakai data sintetis. Lihat [matriks Windows](WINDOWS.md) dan cakupan pengujian fisik di atas.

## Pengujian versi 1.1

Sebanyak 21 tes XCTest lulus tanpa dilewati. Pengujian memakai file sementara dan perangkat virtual. NTFS serta FreeDOS juga melewati UsbWriter dan pemeriksaan baca ulang pada disk virtual 768 MiB. Tes GPT memeriksa header cadangan, partisi UEFI:NTFS dan satu file EFI yang diambil lagi dari NTFS. Tes Windows To Go memakai WIM sintetis, indeks edisi, perbedaan arsitektur PE, nama berkas dengan kapitalisasi berbeda, skrip dan penanda target. Tes [file jawaban Windows Setup](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-setup-automation-overview?view=windows-11) mencakup validasi XML, salin dan verifikasi berkas, pembacaan kembali dari NTFS serta penolakan benturan nama. Tidak ada kode Windows yang dijalankan.

Uji boot BIOS menggunakan v86 0.5.530, SeaBIOS 1.16.2 dan image 128 MiB hasil BootMedia. FreeDOS mencapai prompt C, Syslinux 4.07 dan 6.04-pre1 mencapai `boot:`, sedangkan GRUB 2.14 dan Grub4DOS 0.4.6a mencapai grub>. GRUB 2.16 tanpa modul pendamping masuk ke rescue, sehingga rilis memakai core 2.14 beserta modul i386-pc yang cocok. Kernel dan konfigurasi khusus tetap perlu disediakan untuk bootloader mandiri.

BootMedia membuat file partisi sementara sebelum meminta akses disk. Pada skema baru, proses eksternal hanya menerima file sementara dan sumber. MediaLayout menulis data yang dialokasikan, ujung disk, lalu kepala disk. Tabel partisi GPT utama dan cadangan dilengkapi CRC32. Verifikasi memakai deskriptor yang sama setelah flush. Uji fisik tetap diperlukan untuk memastikan perilaku firmware dan driver.

Untuk Windows To Go, lihat [Winpeshl.ini](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpeshlini-reference-launching-an-app-when-winpe-starts?view=windows-11) dan [BCDBoot](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/bcdboot-command-line-options-techref-di?view=windows-11). Periksa partisi yang dipilih sebelum konfirmasi di WinPE pada mesin uji terisolasi. Pastikan boot berikutnya memuat OS USB, disk internal tetap offline dan konfigurasi boot internal tidak berubah.

## Hasil lokal versi 1.0

- Xcode 27.3, Swift 6.4.4, macOS 27.3.1 pada Apple Silicon. Sebanyak 11 tes lulus tanpa kegagalan atau tes yang dilewati.
- Tes integrasi menggunakan disk virtual 768 MiB untuk DD, MBR/exFAT dan GPT/FAT32 dengan klaster 4096 byte. ISO uji memuat struktur EFI sintetis. Tes ini memeriksa hasil salin, bukan boot.
- Paket hasil ekstraksi lolos codesign --verify --deep --strict. Proses aplikasi arm64 dan x86_64 melalui Rosetta berhasil diluncurkan dan ditutup normal. Mac Intel fisik dan versi macOS lama belum diuji.
- Landing page diuji di Chrome pada lebar 320, 390, 960 dan 1280 piksel. Bahasa, tema, panduan, unduhan, dan SHA-256 diperiksa.
