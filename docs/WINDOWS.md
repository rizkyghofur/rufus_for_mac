**Bahasa Indonesia** · [English](en/WINDOWS.md)

# Dukungan Windows di Rufus for Mac 1.5

Acuan implementasi adalah [Rufus 4.16](https://github.com/pbatard/rufus/tree/v4.16), khususnya [pemilihan opsi](https://github.com/pbatard/rufus/blob/v4.16/src/rufus.c) dan [Windows User Experience](https://github.com/pbatard/rufus/blob/v4.16/src/wue.c). Panel Swift menyediakan kelompok pengaturan di bawah ini. Pilihan diterapkan ke salinan pada media tujuan, bukan ke ISO sumber.

| Opsi | Mekanisme dan batasan |
|---|---|
| Persyaratan TPM, Secure Boot, RAM | Menyiapkan LabConfig pada fase windowsPE untuk installer. Tidak mengubah firmware. Versi Setup tertentu dapat mengabaikan opsi. |
| Akun Microsoft | OOBE dan BypassNRO sesuai dukungan build Windows. Akun lokal terpisah dan opsional. |
| Akun lokal | Administrator dengan sandi sementara acak. Representasi dalam XML dapat dibalik. Simpan sandi saat ditampilkan, ganti setelah masuk dan jaga media. Aplikasi tidak membuat akun dengan sandi kosong. |
| Regional | Nama PC, wilayah, zona waktu dan input. Pemetaan Mac mencakup sebagian zona. Bahasa antarmuka bergantung pada paket di ISO. |
| Privasi | Menonaktifkan Express settings dan mengurangi dialog OOBE. Ini tidak menjamin semua telemetri berhenti. |
| Enkripsi | Opsi [PreventDeviceEncryption](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-securestartup-filterdriver-preventdeviceencryption) hanya untuk installer. Periksa status perlindungan data setelah instalasi. |
| Penyesuaian aplikasi | Kebijakan OneDrive, paket Outlook baru, Teams dan Copilot, pencarian, rekomendasi, berita, Start, menu konteks, Edge dan Fast Startup. Tidak semua perubahan kosmetik Rufus diterapkan. |
| Instalasi otomatis | [InstallTo](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-setup-imageinstall-osimage-installto) memerlukan partisi Windows yang sudah ada dan nomor indeks WIM yang valid. Jangan mengandalkan nomor disk yang sama pada dua PC. Tidak ada perintah untuk membuat ulang semua partisi. |
| Bootloader UEFI CA 2023 | Menyalin file EFI_EX dan font terkait dari boot.wim untuk arsitektur yang sesuai. Untuk Windows To Go, sumbernya adalah direktori Boot dalam edisi Windows terpilih. Gunakan ISO asli yang telah diverifikasi. Aplikasi tidak memvalidasi rantai kepercayaan Secure Boot firmware. |
| SkuSiPolicy | Installer dapat menawarkan kebijakan dari Windows yang terpasang saat masuk pertama. Pengguna harus memeriksa [KB5042562](https://support.microsoft.com/help/5042562), memperbarui Windows, WinRE dan media pemulihan, lalu mengonfirmasi APPLY di PC. Penguncian UEFI dapat menggagalkan boot. Jangan hapus atau timpa kebijakan yang sudah diterapkan. |
| Mode S | [SkuPolicyRequired](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-codeintegrity-skupolicyrequired) pada fase offlineServicing. Pilihan berbasis perintah dan akun lokal yang tidak cocok ditolak. |
| Disk internal offline | Secara bawaan Windows To Go menulis SanPolicy 4 ke registry offline. Jangan gunakan media ini pada PC berisi data penting sebelum verifikasi fisik. |

## Membuat Windows To Go di macOS

[Microsoft menghentikan Windows To Go](https://learn.microsoft.com/en-us/windows/deployment/planning/windows-to-go-overview) mulai Windows 10 versi 2004. Alur eksperimental ini memerlukan image Windows tepercaya yang sesuai dengan prosesor dan firmware PC tujuan. Gunakan media uji kosong dengan sektor logis 512 byte. Semua partisi tujuan akan dihapus.

1. Klik **PILIH** dan buka ISO Windows. Pilih **Windows To Go**. Berkas WIM, ESD dan SWM bisa dibuka langsung. Untuk SWM, pilih bagian pertama dan simpan semua bagian dengan nama aslinya dalam satu folder. Aplikasi membaca indeks edisi dari metadata Windows.
2. Pilih SSD USB minimal 32 GB. Sediakan ruang sementara di Mac sebesar ukuran edisi setelah ekstraksi ditambah sekitar 3 GiB. Pilih GPT untuk UEFI. MBR mendukung UEFI dan menambahkan BIOS pada edisi x86/x64 yang memiliki berkas PCAT. ARM64 hanya menggunakan UEFI.
3. Pilih edisi. Bila perlu, buka **Windows User Experience**. Biarkan disk internal offline. Jangan mengandalkan kebijakan ini sebagai satu-satunya perlindungan untuk disk berisi data penting.
4. Tinjau tujuan, nyalakan verifikasi, lalu mulai. Aplikasi menyiapkan sistem pada NTFS dan membuat partisi boot FAT32 512 MiB. Boot manager, berkas EFI, bootloader BIOS bila diperlukan, serta templat BCD diambil dari edisi yang sama. Aplikasi tidak menyertakan salinan Windows.
5. Setelah selesai, keluarkan USB dan pilih USB dari menu boot PC uji. Windows tetap melakukan pengenalan perangkat dan pengaturan awal saat pertama dijalankan. Pembuatan media tidak memerlukan Windows PE, BCDBoot atau komputer Windows.

### Cara kerja dan batasan

- [wimlib](https://wimlib.net/) menerapkan image ke NTFS. [hivex](https://libguestfs.org/hivex.3.html) mengubah salinan SYSTEM dan BCD-Template di Mac. Aplikasi membuka kembali setiap hive hasil tulis dan mencocokkan nilai yang dihasilkan.
- BCD menyimpan identitas disk dan partisi GPT, atau tanda tangan disk dan offset byte partisi MBR. Partisi pertama memuat boot manager. Partisi kedua menjadi device dan osdevice untuk winload. Jangan mengubah identitas partisi setelah pembuatan.
- SYSTEM memakai ControlSet yang dipilih oleh Select/Default. Aplikasi mengatur PortableOperatingSystem dan menerapkan SanPolicy atau SkuPolicyRequired jika dipilih. Pengaturan awal kustom disimpan di Windows/Panther/Unattend.xml. Dukungan setiap opsi bergantung pada edisi Windows.
- Jika USB tidak bisa boot, periksa arsitektur, mode firmware, dukungan boot USB dan kepercayaan terhadap sertifikat boot. Jangan mengubah pengaturan keamanan PC hanya untuk menjalankan media uji.

## Memformat ReFS langsung di Mac

1. Aktifkan disk USB tipe fixed di properti drive lanjutan. Pilih SSD atau HDD USB kosong dan cocokkan nama serta kapasitasnya.
2. Pilih **Tanpa boot → ReFS (Beta)**. Pilih versi 3.4, 3.7 atau 3.14 sesuai dukungan Windows tujuan. Pilih klaster 4 KB atau 64 KB. Volume memerlukan setidaknya 1152 MiB dan harus lebih kecil dari 3,75 TiB. Ukuran partisi dibulatkan ke bawah ke kelipatan 64 MiB.
3. Biarkan verifikasi aktif. Periksa identitas disk saat mengonfirmasi penghapusan. Mac membuat dan memeriksa volume di berkas sementara sebelum menyalinnya ke USB. Tidak ada skrip Windows lanjutan.
4. Aplikasi tidak memasang driver ReFS. Bila macOS menawarkan inisialisasi disk, abaikan. Keluarkan disk dengan aman. Pastikan Windows tujuan dapat mengenali, menulis, membaca dan membuka ulang volume menggunakan data uji sebelum menyimpan data penting.

Formatter menggunakan port macOS dari [linux-refs 2.0.0-beta6](https://github.com/nvaert1986/linux-refs/releases/tag/v2.0.0-beta6). Hanya berkas sementara kosong yang bisa diterima oleh formatter. Pemeriksaan internal dan pembandingan sektor tidak membuktikan kompatibilitas Windows.

## Status uji

Tes otomatis menggunakan partisi virtual dan image Windows sintetis. Pembuatan BCD, perubahan hive, isi NTFS, pilihan boot EFI, format ReFS dan penyalinan sektor dapat diuji di Mac. Belum ada pengujian dengan Windows asli, boot PC fisik maupun pemasangan ReFS di Windows. Gunakan perangkat cadangan.
