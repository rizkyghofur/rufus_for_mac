#include <stddef.h>
static inline void explicitZero(void *buf, size_t n) {
 volatile unsigned char *p = buf;
 while (n--) *p++ = 0;
}
