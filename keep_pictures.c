// The tests of LoomDesktop delete the pictures they draw. Preloaded, this links each PNG into KEEP_PICTURES before it goes
// and names it in the log, between the lines of the test that drew it.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void keep(int folder, const char *path) {
    static atomic_int count;
    const char *target = getenv("KEEP_PICTURES");
    size_t length = path ? strlen(path) : 0;
    if (!target || length < 4 || strcmp(path + length - 4, ".png")) return;
    int saved = errno;
    char name[64], full[4096], line[96];
    snprintf(name, sizeof name, "%d-%d.png", (int)getpid(), atomic_fetch_add(&count, 1));
    snprintf(full, sizeof full, "%s/%s", target, name);
    if (linkat(folder, path, AT_FDCWD, full, 0) == 0) {
        int size = snprintf(line, sizeof line, "\nkept picture %s\n", name);
        if (write(STDERR_FILENO, line, (size_t)size) < 0) errno = 0;
    }
    errno = saved;
}

int unlink(const char *path) {
    int (*next)(const char *) = (int (*)(const char *))dlsym(RTLD_NEXT, "unlink");
    keep(AT_FDCWD, path);
    return next(path);
}

int unlinkat(int folder, const char *path, int flags) {
    int (*next)(int, const char *, int) = (int (*)(int, const char *, int))dlsym(RTLD_NEXT, "unlinkat");
    if (!(flags & AT_REMOVEDIR)) keep(folder, path);
    return next(folder, path, flags);
}

int remove(const char *path) {
    int (*next)(const char *) = (int (*)(const char *))dlsym(RTLD_NEXT, "remove");
    keep(AT_FDCWD, path);
    return next(path);
}
