// Counts the measured frames of `LoomDesktop --bench` alone. Preloaded before libloom_gpui.so, it wraps the tick that the host
// calls before each frame: callgrind starts from zero before frame 0 and dumps before the frame after the last one.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>
#include <valgrind/valgrind.h>

static double (*bench_tick)(void);
static long warm_up, frames, first = -1, last = LONG_MIN / 2;

static void finish(void) {
    VALGRIND_MONITOR_COMMAND("dump");
    FILE *file = fopen(getenv("LOOM_COUNT_FILE"), "w");
    if (!file) _exit(3);
    fprintf(file, "%ld %ld\n", first, last);
    fclose(file);
    _exit(0);
}

static double tick(void) {
    if (last >= frames - 1) finish();
    if (first < 0 && last >= -1) {
        first = last + 1;
        VALGRIND_MONITOR_COMMAND("zero");
    }
    double time = bench_tick();
    last = (long)(time * 120 + 0.5) - warm_up;
    return time;
}

void loom_host_on_tick(double (*callback)(void)) {
    void (*install)(double (*)(void)) = (void (*)(double (*)(void)))dlsym(RTLD_NEXT, "loom_host_on_tick");
    if (!install) {
        fprintf(stderr, "count: the host has no loom_host_on_tick\n");
        _exit(3);
    }
    warm_up = atol(getenv("LOOM_COUNT_WARM_UP"));
    frames = atol(getenv("LOOM_COUNT_FRAMES"));
    bench_tick = callback;
    install(tick);
}

// Rust seeds its hash maps here. A fixed seed walks them in the same order in every run.
ssize_t getrandom(void *buffer, size_t size, unsigned flags) {
    static atomic_ulong elsewhere = 1UL << 32;
    static unsigned long on_main;
    (void)flags;
    for (size_t at = 0; at < size; at += 8) {
        uint64_t value = (gettid() == getpid() ? ++on_main : atomic_fetch_add(&elsewhere, 1)) * 0x9e3779b97f4a7c15;
        value = (value ^ value >> 30) * 0xbf58476d1ce4e5b9;
        value = (value ^ value >> 27) * 0x94d049bb133111eb;
        value ^= value >> 31;
        memcpy((char *)buffer + at, &value, size - at < 8 ? size - at : 8);
    }
    return (ssize_t)size;
}
