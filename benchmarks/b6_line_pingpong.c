// SPDX-License-Identifier: MIT
//
// Benchmark 6: false sharing across spacings (8, 32, 64, 128, 256 B) and
// shared vs 128-byte-sharded atomic counter scaling across 1 to 4 threads.
//
// On Apple Silicon (Host A), L1d uses 64-byte lines while sysctl hw.cachelinesize
// and L2 lines are 128 bytes. Threads inside one shared-L2 cluster resolve false
// sharing at the 64-byte L1d boundary; padding to 128 bytes remains the portable
// default across multi-cluster fabrics and x86-64 spatial prefetch pairs.

#include "common.h"

#include <pthread.h>
#include <stdatomic.h>

#define B6_ITERS_FULL 20000000u
#define B6_ITERS_SMOKE 1000000u
#define B6_MAX_THREADS 4u

struct b6_worker_arg {
    _Alignas(128) _Atomic uint64_t *target;
    _Atomic int *ready;
    _Atomic int *go;
    uint64_t iters;
    const char *core;
    bool atomic_rmw;
};

static void *b6_worker(void *raw)
{
    struct b6_worker_arg *arg = raw;
#if defined(__APPLE__)
    bench_steer(arg->core, -1);
#endif
    atomic_fetch_add_explicit(arg->ready, 1, memory_order_release);
    while (!atomic_load_explicit(arg->go, memory_order_acquire))
        ;

    _Atomic uint64_t *counter = arg->target;
    uint64_t n = arg->iters;
    if (arg->atomic_rmw) {
        for (uint64_t i = 0; i < n; i++)
            atomic_fetch_add_explicit(counter, 1, memory_order_relaxed);
    } else {
        for (uint64_t i = 0; i < n; i++) {
            uint64_t v = atomic_load_explicit(counter, memory_order_relaxed);
            atomic_store_explicit(counter, v + 1, memory_order_relaxed);
        }
    }
    return NULL;
}

static double b6_run_pair(size_t spacing, uint64_t iters, const char *core,
                          bool atomic_rmw)
{
    // Allocate one 4 KiB-aligned page so offset 0 starts on a 128 B boundary.
    struct bench_buffer buf = bench_alloc(4096, BENCH_BASE_PAGES);
    unsigned char *base = buf.data;
    _Atomic int ready = 0, go = 0;
    struct b6_worker_arg args[2] = {
        {.target = (_Atomic uint64_t *)(base + 0), .ready = &ready, .go = &go,
         .iters = iters, .core = core, .atomic_rmw = atomic_rmw},
        {.target = (_Atomic uint64_t *)(base + spacing), .ready = &ready, .go = &go,
         .iters = iters, .core = core, .atomic_rmw = atomic_rmw},
    };
    pthread_t th[2];
    for (int i = 0; i < 2; i++) {
        if (pthread_create(&th[i], NULL, b6_worker, &args[i]) != 0)
            bench_die("pthread_create failed");
    }
    while (atomic_load_explicit(&ready, memory_order_acquire) < 2)
        ;
    uint64_t start = bench_now_ns();
    atomic_store_explicit(&go, 1, memory_order_release);
    for (int i = 0; i < 2; i++)
        pthread_join(th[i], NULL);
    uint64_t elapsed = bench_now_ns() - start;
    bench_keep(base);
    bench_free(buf);
    return (double)elapsed / (double)iters;
}

static double b6_run_atomic(size_t threads, bool sharded, uint64_t iters,
                            const char *core)
{
    struct bench_buffer buf = bench_alloc(4096, BENCH_BASE_PAGES);
    unsigned char *base = buf.data;
    _Atomic int ready = 0, go = 0;
    struct b6_worker_arg args[B6_MAX_THREADS];
    pthread_t th[B6_MAX_THREADS];
    for (size_t i = 0; i < threads; i++) {
        size_t off = sharded ? i * 128u : 0u;
        args[i] = (struct b6_worker_arg){
            .target = (_Atomic uint64_t *)(base + off),
            .ready = &ready, .go = &go,
            .iters = iters, .core = core, .atomic_rmw = true,
        };
        if (pthread_create(&th[i], NULL, b6_worker, &args[i]) != 0)
            bench_die("pthread_create failed");
    }
    while (atomic_load_explicit(&ready, memory_order_acquire) < (int)threads)
        ;
    uint64_t start = bench_now_ns();
    atomic_store_explicit(&go, 1, memory_order_release);
    for (size_t i = 0; i < threads; i++)
        pthread_join(th[i], NULL);
    uint64_t elapsed = bench_now_ns() - start;
    bench_keep(base);
    bench_free(buf);
    // Aggregate throughput across all threads in ns per total operation.
    return (double)elapsed / (double)(iters * threads);
}

static struct bench_result b6_run(const struct bench_config *config,
                                  const struct bench_options *options, uint64_t seed)
{
    (void)seed;
    uint64_t iters = options->smoke ? B6_ITERS_SMOKE : B6_ITERS_FULL;
    double ns_per_op = 0.0;
    double elapsed_ms = 0.0;

    if (!strcmp(config->variant, "false-sharing") ||
        !strcmp(config->variant, "false-sharing-plain")) {
        bool rmw = !strcmp(config->variant, "false-sharing");
        // Warm once before timing.
        (void)b6_run_pair((size_t)config->value, iters / 10, options->core, rmw);
        ns_per_op = b6_run_pair((size_t)config->value, iters, options->core, rmw);
        elapsed_ms = (ns_per_op * (double)iters) / 1e6;
    } else if (!strcmp(config->variant, "shared-atomic") ||
               !strcmp(config->variant, "sharded-128")) {
        bool sharded = !strcmp(config->variant, "sharded-128");
        size_t threads = (size_t)config->value;
        (void)b6_run_atomic(threads, sharded, iters / 10, options->core);
        ns_per_op = b6_run_atomic(threads, sharded, iters, options->core);
        elapsed_ms = (ns_per_op * (double)(iters * threads)) / 1e6;
    } else {
        bench_die("unknown variant '%s'", config->variant);
    }

    return (struct bench_result){
        .metrics = {{"ns_per_op", "ns", ns_per_op}},
        .metric_count = 1,
        .sample = {.ns_per_pass = ns_per_op, .elapsed_ms = elapsed_ms,
                   .huge_kib = bench_huge_kib(), .settled = true},
    };
}

static const struct bench_config b6_grid[] = {
    {"false-sharing", 8},
    {"false-sharing", 32},
    {"false-sharing", 64},
    {"false-sharing", 128},
    {"false-sharing", 256},
    {"false-sharing-plain", 8},
    {"false-sharing-plain", 32},
    {"false-sharing-plain", 64},
    {"false-sharing-plain", 128},
    {"false-sharing-plain", 256},
    {"shared-atomic", 1},
    {"shared-atomic", 2},
    {"shared-atomic", 4},
    {"sharded-128", 1},
    {"sharded-128", 2},
    {"sharded-128", 4},
};

int main(int argc, char **argv)
{
    static const struct bench_definition def = {
        .id = "b6-line-pingpong",
        .param = "spacing_or_threads",
        .value_flag = "--param",
        .grid = b6_grid,
        .grid_count = BENCH_COUNT(b6_grid),
        .page_policy = BENCH_BASE_POLICY,
        .run = b6_run,
    };
    return bench_main(argc, argv, &def);
}
