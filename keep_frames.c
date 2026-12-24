// Keeps the screen after every measured frame of `LoomDesktop --bench`. Preloaded before libloom_gpui.so, it wraps the tick that
// the host calls before each frame, waits until the X server shows the frame before it, and copies the screen from Xvfb's -fbdir file.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static double (*bench_tick)(void);
static long warm_up, frames, last = LONG_MIN / 2;
static const uint8_t *screen;
static uint8_t *copy;
static size_t size;

static void fail(const char *text) {
    fprintf(stderr, "keep: %s\n", text);
    _exit(3);
}

static void keep(void) {
    int is_still = 0;
    memcpy(copy, screen, size);
    for (int turn = 0; turn < 100 && is_still < 3; turn++) {
        usleep(15000);
        is_still = memcmp(copy, screen, size) ? 0 : is_still + 1;
        if (!is_still) memcpy(copy, screen, size);
    }
    char path[4096];
    snprintf(path, sizeof path, "%s/%04ld", getenv("KEEP_FRAMES"), last);
    FILE *file = fopen(path, "w");
    if (!file || fwrite(copy, 1, size, file) != size || fclose(file)) fail("cannot write a frame");
}

static double tick(void) {
    if (last >= 0) keep();
    if (last >= frames - 1) _exit(0);
    double time = bench_tick();
    last = (long)(time * 120 + 0.5) - warm_up;
    return time;
}

void loom_host_on_tick(double (*callback)(void)) {
    void (*install)(double (*)(void)) = (void (*)(double (*)(void)))dlsym(RTLD_NEXT, "loom_host_on_tick");
    if (!install) fail("the host has no loom_host_on_tick");
    int file = open(getenv("KEEP_SCREEN"), O_RDONLY);
    struct stat info;
    if (file < 0 || fstat(file, &info)) fail("no screen file");
    size = (size_t)info.st_size;
    screen = mmap(NULL, size, PROT_READ, MAP_SHARED, file, 0);
    copy = malloc(size);
    if (screen == MAP_FAILED || !copy) fail("cannot map the screen");
    warm_up = atol(getenv("LOOM_COUNT_WARM_UP"));
    frames = atol(getenv("LOOM_COUNT_FRAMES"));
    bench_tick = callback;
    install(tick);
}
