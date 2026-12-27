#include <stddef.h>
#include <errno.h>
extern void *__libc_malloc(size_t), *__libc_calloc(size_t, size_t), *__libc_realloc(void *, size_t), *__libc_memalign(size_t, size_t);
static __thread long calls __attribute__((tls_model("initial-exec")));
static __thread long bytes __attribute__((tls_model("initial-exec")));
long share_calls(void) { return calls; }
long share_bytes(void) { return bytes; }
#define COUNT(size) do { calls++; bytes += (long)(size); } while (0)
void *malloc(size_t size) { COUNT(size); return __libc_malloc(size); }
void *calloc(size_t count, size_t size) { COUNT(count * size); return __libc_calloc(count, size); }
void *realloc(void *old, size_t size) { COUNT(size); return __libc_realloc(old, size); }
void *memalign(size_t alignment, size_t size) { COUNT(size); return __libc_memalign(alignment, size); }
void *aligned_alloc(size_t alignment, size_t size) { COUNT(size); return __libc_memalign(alignment, size); }
int posix_memalign(void **result, size_t alignment, size_t size) { COUNT(size); *result = __libc_memalign(alignment, size); return *result ? 0 : ENOMEM; }
