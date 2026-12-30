// SPDX-License-Identifier: MIT
//
// Benchmark 13: Store-Buffering (SB) and Message-Passing (MP) hardware memory
// ordering litmus tests under C11 relaxed, release/acquire, and seq_cst.
//
// Uses two threads synchronized by a per-round spin barrier so both threads
// race closely on x/y (SB) or payload/flag (MP), placed on separate 128-byte
// cache granules so coherence ownership does not accidentally serialize them.

#include "common.h"

#include <pthread.h>
#include <stdatomic.h>

#define B13_ROUNDS_FULL 500000u
#define B13_ROUNDS_SMOKE 20000u

enum b13_mode {
    B13_SB_RELAXED,
    B13_SB_ACQ_REL,
    B13_SB_SEQ_CST,
    B13_MP_RELAXED,
    B13_MP_ACQ_REL,
};

struct b13_state {
    _Alignas(128) _Atomic uint64_t x;
    _Alignas(128) _Atomic uint64_t y;
    _Alignas(128) _Atomic uint64_t r0;
    _Alignas(128) _Atomic uint64_t r1;
    _Alignas(128) _Atomic uint64_t start_round;
    _Alignas(128) _Atomic uint64_t done0;
    _Alignas(128) _Atomic uint64_t done1;
    _Alignas(128) _Atomic int stop;
    enum b13_mode mode;
    const char *core;
    uint64_t seed0;
    uint64_t seed1;
};

static inline void b13_jitter(uint64_t *seed)
{
    unsigned spins = (unsigned)(bench_random(seed) & 7u);
    for (unsigned i = 0; i < spins; i++)
        __asm__ volatile("" : : : "memory");
}

static void *b13_thread0(void *raw)
{
    struct b13_state *s = raw;
#if defined(__APPLE__)
    bench_steer(s->core, -1);
#endif
    uint64_t seen = 0;
    for (;;) {
        uint64_t r;
        while ((r = atomic_load_explicit(&s->start_round, memory_order_acquire)) == seen) {
            if (atomic_load_explicit(&s->stop, memory_order_acquire))
                return NULL;
        }
        seen = r;
        b13_jitter(&s->seed0);

        if (s->mode == B13_SB_RELAXED) {
            atomic_store_explicit(&s->x, 1, memory_order_relaxed);
            uint64_t v = atomic_load_explicit(&s->y, memory_order_relaxed);
            atomic_store_explicit(&s->r0, v, memory_order_relaxed);
        } else if (s->mode == B13_SB_ACQ_REL) {
            atomic_store_explicit(&s->x, 1, memory_order_release);
            uint64_t v = atomic_load_explicit(&s->y, memory_order_acquire);
            atomic_store_explicit(&s->r0, v, memory_order_relaxed);
        } else if (s->mode == B13_SB_SEQ_CST) {
            atomic_store_explicit(&s->x, 1, memory_order_seq_cst);
            uint64_t v = atomic_load_explicit(&s->y, memory_order_seq_cst);
            atomic_store_explicit(&s->r0, v, memory_order_relaxed);
        } else if (s->mode == B13_MP_RELAXED) {
            atomic_store_explicit(&s->x, r, memory_order_relaxed);
            atomic_store_explicit(&s->y, r, memory_order_relaxed);
        } else {
            atomic_store_explicit(&s->x, r, memory_order_relaxed);
            atomic_store_explicit(&s->y, r, memory_order_release);
        }
        atomic_store_explicit(&s->done0, r, memory_order_release);
    }
}

static void *b13_thread1(void *raw)
{
    struct b13_state *s = raw;
#if defined(__APPLE__)
    bench_steer(s->core, -1);
#endif
    uint64_t seen = 0;
    for (;;) {
        uint64_t r;
        while ((r = atomic_load_explicit(&s->start_round, memory_order_acquire)) == seen) {
            if (atomic_load_explicit(&s->stop, memory_order_acquire))
                return NULL;
        }
        seen = r;
        b13_jitter(&s->seed1);

        if (s->mode == B13_SB_RELAXED) {
            atomic_store_explicit(&s->y, 1, memory_order_relaxed);
            uint64_t v = atomic_load_explicit(&s->x, memory_order_relaxed);
            atomic_store_explicit(&s->r1, v, memory_order_relaxed);
        } else if (s->mode == B13_SB_ACQ_REL) {
            atomic_store_explicit(&s->y, 1, memory_order_release);
            uint64_t v = atomic_load_explicit(&s->x, memory_order_acquire);
            atomic_store_explicit(&s->r1, v, memory_order_relaxed);
        } else if (s->mode == B13_SB_SEQ_CST) {
            atomic_store_explicit(&s->y, 1, memory_order_seq_cst);
            uint64_t v = atomic_load_explicit(&s->x, memory_order_seq_cst);
            atomic_store_explicit(&s->r1, v, memory_order_relaxed);
        } else if (s->mode == B13_MP_RELAXED) {
            uint64_t flag = atomic_load_explicit(&s->y, memory_order_relaxed);
            uint64_t payload = atomic_load_explicit(&s->x, memory_order_relaxed);
            atomic_store_explicit(&s->r0, flag, memory_order_relaxed);
            atomic_store_explicit(&s->r1, payload, memory_order_relaxed);
        } else {
            uint64_t flag = atomic_load_explicit(&s->y, memory_order_acquire);
            uint64_t payload = atomic_load_explicit(&s->x, memory_order_relaxed);
            atomic_store_explicit(&s->r0, flag, memory_order_relaxed);
            atomic_store_explicit(&s->r1, payload, memory_order_relaxed);
        }
        atomic_store_explicit(&s->done1, r, memory_order_release);
    }
}

static enum b13_mode b13_parse_mode(const char *variant)
{
    if (!strcmp(variant, "sb-relaxed")) return B13_SB_RELAXED;
    if (!strcmp(variant, "sb-acq-rel")) return B13_SB_ACQ_REL;
    if (!strcmp(variant, "sb-seq-cst")) return B13_SB_SEQ_CST;
    if (!strcmp(variant, "mp-relaxed")) return B13_MP_RELAXED;
    if (!strcmp(variant, "mp-acq-rel")) return B13_MP_ACQ_REL;
    bench_die("unknown variant '%s'", variant);
}

static struct bench_result b13_run(const struct bench_config *config,
                                   const struct bench_options *options, uint64_t seed)
{
    uint64_t rounds = options->smoke ? B13_ROUNDS_SMOKE : config->value;
    struct bench_buffer buf = bench_alloc(sizeof(struct b13_state), BENCH_BASE_PAGES);
    struct b13_state *s = buf.data;
    memset(s, 0, sizeof *s);
    s->mode = b13_parse_mode(config->variant);
    s->core = options->core;
    s->seed0 = seed * 0x9e3779b97f4a7c15u + 1u;
    s->seed1 = seed * 0xbf58476d1ce4e5b9u + 2u;

    pthread_t t0, t1;
    if (pthread_create(&t0, NULL, b13_thread0, s) != 0 ||
        pthread_create(&t1, NULL, b13_thread1, s) != 0)
        bench_die("pthread_create failed");

    uint64_t reordered = 0;
    uint64_t t_start = bench_now_ns();
    bool is_mp = (s->mode == B13_MP_RELAXED || s->mode == B13_MP_ACQ_REL);

    for (uint64_t r = 1; r <= rounds; r++) {
        if (!is_mp) {
            atomic_store_explicit(&s->x, 0, memory_order_relaxed);
            atomic_store_explicit(&s->y, 0, memory_order_relaxed);
        }
        atomic_thread_fence(memory_order_seq_cst);
        atomic_store_explicit(&s->start_round, r, memory_order_release);
        while (atomic_load_explicit(&s->done0, memory_order_acquire) != r ||
               atomic_load_explicit(&s->done1, memory_order_acquire) != r)
            ;
        uint64_t v0 = atomic_load_explicit(&s->r0, memory_order_relaxed);
        uint64_t v1 = atomic_load_explicit(&s->r1, memory_order_relaxed);
        if (!is_mp) {
            if (v0 == 0 && v1 == 0)
                reordered++;
        } else {
            if (v0 == r && v1 != r)
                reordered++;
        }
    }
    uint64_t elapsed = bench_now_ns() - t_start;

    atomic_store_explicit(&s->stop, 1, memory_order_release);
    pthread_join(t0, NULL);
    pthread_join(t1, NULL);
    bench_free(buf);

    double ns_per_round = (double)elapsed / (double)rounds;
    return (struct bench_result){
        .metrics = {
            {"reordered_count", "count", (double)reordered},
            {"ns_per_round", "ns", ns_per_round},
        },
        .metric_count = 2,
        .sample = {.ns_per_pass = ns_per_round, .elapsed_ms = (double)elapsed / 1e6,
                   .huge_kib = bench_huge_kib(), .settled = true},
    };
}

static const struct bench_config b13_grid[] = {
    {"sb-relaxed", B13_ROUNDS_FULL},
    {"sb-acq-rel", B13_ROUNDS_FULL},
    {"sb-seq-cst", B13_ROUNDS_FULL},
    {"mp-relaxed", B13_ROUNDS_FULL},
    {"mp-acq-rel", B13_ROUNDS_FULL},
};

int main(int argc, char **argv)
{
    static const struct bench_definition def = {
        .id = "b13-store-buffer-litmus",
        .param = "rounds",
        .value_flag = "--rounds",
        .grid = b13_grid,
        .grid_count = BENCH_COUNT(b13_grid),
        .smoke_cap = B13_ROUNDS_SMOKE,
        .page_policy = BENCH_BASE_POLICY,
        .run = b13_run,
    };
    return bench_main(argc, argv, &def);
}
