#ifndef DiskAccess_h
#define DiskAccess_h

#include <stdint.h>

/// Ukuran disk dalam byte, atau 0 kalau tidak terbaca.
int64_t DiskByteCount(const char *path);
int64_t DiskDescriptorByteCount(int file);

/// Membuka disk untuk ditulis. Kalau macOS mewajibkan izin, muncul jendela kata sandi atau
/// Touch ID dengan `prompt` sebagai penjelasannya. Mengembalikan file descriptor, atau:
int DiskOpen(const char *path, const char *prompt);
/// Membuka disk hanya-baca untuk menyalin isi USB ke file image.
int DiskOpenRead(const char *path, const char *prompt);
enum {
    /// Pengguna menutup jendela izin.
    DiskOpenCancelled = -1,
    DiskOpenDenied = -2,
};

/// Memaksa data di cache perangkat benar-benar tertulis.
int DiskFlush(int file);

#endif
