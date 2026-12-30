// SPDX-License-Identifier: MIT
//
// Benchmark 17: single-producer, single-consumer (SPSC) queue across the five
// optimization stages in Chapter 10 (Case 2):
//   Stage 0: mutex         (pthread_mutex_t guarding ring push and pop)
//   Stage 1: shared-line   (lock-free ring with head and tail on one cache line)
//   Stage 2: padded-128    (head and tail separated onto distinct 128-byte blocks)
//   Stage 3: cached-cursor (128-byte cursors + private shadow copy of peer cursor)
//   Stage 4: batched-64    (cached shadow cursors + publishing 64 items per release)

#include "common.h"

#include <pthread.h>
#include <stdatomic.h>

#define B17_CAP 4096u
#define B17_MASK (B17_CAP - 1u)
#define B17_MSGS_FULL 16000000u
#define B17_MSGS_SMOKE 200000u
#define B17_BATCH 64u

struct ring_mutex {
    pthread_mutex_t lock;
    uint64_t head;
    uint64_t tail;
    uint64_t slots[B17_CAP];
};

struct ring_shared {
    _Atomic uint64_t head;
    _Atomic uint64_t tail;
    _Alignas(128) uint64_t slots[B17_CAP];
};

struct ring_padded {
    _Alignas(128) _Atomic uint64_t head;
    uint64_t cached_tail;
    _Alignas(128) _Atomic uint64_t tail;
    uint64_t cached_head;
    _Alignas(128) uint64_t slots[B17_CAP];
};

enum b17_mode {
    B17_MUTEX,
    B17_SHARED,
    B17_PADDED,
    B17_CACHED,
    B17_BATCHED,
};

struct b17_shared_state {
    enum b17_mode mode;
    const char *core;
    uint64_t msgs;
    _Atomic int ready;
    _Atomic int go;
    uint64_t checksum;
    union {
        struct ring_mutex m;
        struct ring_shared s;
        struct ring_padded p;
    } q;
};

static void b17_wait_start(struct b17_shared_state *st)
{
#if defined(__APPLE__)
    bench_steer(st->core, -1);
#endif
    atomic_fetch_add_explicit(&st->ready, 1, memory_order_release);
    while (!atomic_load_explicit(&st->go, memory_order_acquire))
        ;
}

static void *b17_producer(void *raw)
{
    struct b17_shared_state *st = raw;
    b17_wait_start(st);
    const uint64_t n = st->msgs;

    switch (st->mode) {
    case B17_MUTEX: {
        struct ring_mutex *r = &st->q.m;
        for (uint64_t i = 1; i <= n; i++) {
            for (;;) {
                pthread_mutex_lock(&r->lock);
                if (r->head - r->tail < B17_CAP) {
                    r->slots[r->head & B17_MASK] = i;
                    r->head++;
                    pthread_mutex_unlock(&r->lock);
                    break;
                }
                pthread_mutex_unlock(&r->lock);
            }
        }
        break;
    }
    case B17_SHARED: {
        struct ring_shared *r = &st->q.s;
        for (uint64_t i = 1; i <= n; i++) {
            uint64_t h = atomic_load_explicit(&r->head, memory_order_relaxed);
            while (h - atomic_load_explicit(&r->tail, memory_order_acquire) >= B17_CAP)
                ;
            r->slots[h & B17_MASK] = i;
            atomic_store_explicit(&r->head, h + 1, memory_order_release);
        }
        break;
    }
    case B17_PADDED: {
        struct ring_padded *r = &st->q.p;
        for (uint64_t i = 1; i <= n; i++) {
            uint64_t h = atomic_load_explicit(&r->head, memory_order_relaxed);
            while (h - atomic_load_explicit(&r->tail, memory_order_acquire) >= B17_CAP)
                ;
            r->slots[h & B17_MASK] = i;
            atomic_store_explicit(&r->head, h + 1, memory_order_release);
        }
        break;
    }
    case B17_CACHED: {
        struct ring_padded *r = &st->q.p;
        uint64_t h = 0;
        uint64_t t_cache = 0;
        for (uint64_t i = 1; i <= n; i++) {
            if (h - t_cache >= B17_CAP) {
                do {
                    t_cache = atomic_load_explicit(&r->tail, memory_order_acquire);
                } while (h - t_cache >= B17_CAP);
            }
            r->slots[h & B17_MASK] = i;
            h++;
            atomic_store_explicit(&r->head, h, memory_order_release);
        }
        break;
    }
    case B17_BATCHED: {
        struct ring_padded *r = &st->q.p;
        uint64_t h = 0;
        uint64_t t_cache = 0;
        uint64_t i = 1;
        while (i <= n) {
            uint64_t chunk = n - i + 1;
            if (chunk > B17_BATCH)
                chunk = B17_BATCH;
            while (B17_CAP - (h - t_cache) < chunk)
                t_cache = atomic_load_explicit(&r->tail, memory_order_acquire);
            for (uint64_t k = 0; k < chunk; k++) {
                r->slots[(h + k) & B17_MASK] = i + k;
            }
            h += chunk;
            i += chunk;
            atomic_store_explicit(&r->head, h, memory_order_release);
        }
        break;
    }
    }
    return NULL;
}

static void *b17_consumer(void *raw)
{
    struct b17_shared_state *st = raw;
    b17_wait_start(st);
    const uint64_t n = st->msgs;
    uint64_t sum = 0;

    switch (st->mode) {
    case B17_MUTEX: {
        struct ring_mutex *r = &st->q.m;
        for (uint64_t i = 1; i <= n; i++) {
            for (;;) {
                pthread_mutex_lock(&r->lock);
                if (r->head != r->tail) {
                    sum += r->slots[r->tail & B17_MASK];
                    r->tail++;
                    pthread_mutex_unlock(&r->lock);
                    break;
                }
                pthread_mutex_unlock(&r->lock);
            }
        }
        break;
    }
    case B17_SHARED: {
        struct ring_shared *r = &st->q.s;
        for (uint64_t i = 1; i <= n; i++) {
            uint64_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
            while (atomic_load_explicit(&r->head, memory_order_acquire) == t)
                ;
            sum += r->slots[t & B17_MASK];
            atomic_store_explicit(&r->tail, t + 1, memory_order_release);
        }
        break;
    }
    case B17_PADDED: {
        struct ring_padded *r = &st->q.p;
        for (uint64_t i = 1; i <= n; i++) {
            uint64_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
            while (atomic_load_explicit(&r->head, memory_order_acquire) == t)
                ;
            sum += r->slots[t & B17_MASK];
            atomic_store_explicit(&r->tail, t + 1, memory_order_release);
        }
        break;
    }
    case B17_CACHED: {
        struct ring_padded *r = &st->q.p;
        uint64_t t = 0;
        uint64_t h_cache = 0;
        for (uint64_t i = 1; i <= n; i++) {
            if (h_cache == t) {
                do {
                    h_cache = atomic_load_explicit(&r->head, memory_order_acquire);
                } while (h_cache == t);
            }
            sum += r->slots[t & B17_MASK];
            t++;
            atomic_store_explicit(&r->tail, t, memory_order_release);
        }
        break;
    }
    case B17_BATCHED: {
        struct ring_padded *r = &st->q.p;
        uint64_t t = 0;
        uint64_t h_cache = 0;
        uint64_t rem = n;
        while (rem > 0) {
            uint64_t avail = h_cache - t;
            while (avail == 0) {
                h_cache = atomic_load_explicit(&r->head, memory_order_acquire);
                avail = h_cache - t;
            }
            uint64_t chunk = avail < rem ? avail : rem;
            if (chunk > B17_BATCH)
                chunk = B17_BATCH;
            for (uint64_t k = 0; k < chunk; k++)
                sum += r->slots[(t + k) & B17_MASK];
            t += chunk;
            rem -= chunk;
            atomic_store_explicit(&r->tail, t, memory_order_release);
        }
        break;
    }
    }

    st->checksum = sum;
    return NULL;
}

static enum b17_mode b17_parse_mode(const char *variant)
{
    if (!strcmp(variant, "mutex"))         return B17_MUTEX;
    if (!strcmp(variant, "shared-line"))   return B17_SHARED;
    if (!strcmp(variant, "padded-128"))    return B17_PADDED;
    if (!strcmp(variant, "cached-cursor")) return B17_CACHED;
    if (!strcmp(variant, "batched-64"))    return B17_BATCHED;
    bench_die("unknown b17 variant '%s'", variant);
}

static struct bench_result b17_run(const struct bench_config *config,
                                   const struct bench_options *options, uint64_t seed)
{
    (void)seed;
    enum b17_mode mode = b17_parse_mode(config->variant);
    // Mutex stage moves roughly 10-20x slower than batched; keep its message
    // count high enough for >100 ms sample without idling for seconds.
    uint64_t msgs = options->smoke ? B17_MSGS_SMOKE : B17_MSGS_FULL;
    if (mode == B17_MUTEX && !options->smoke)
        msgs = B17_MSGS_FULL / 8u;

    struct bench_buffer buf = bench_alloc(sizeof(struct b17_shared_state), BENCH_BASE_PAGES);
    struct b17_shared_state *st = buf.data;
    memset(st, 0, sizeof *st);
    st->mode = mode;
    st->core = options->core;
    st->msgs = msgs;
    if (mode == B17_MUTEX)
        pthread_mutex_init(&st->q.m.lock, NULL);

    pthread_t prod, cons;
    if (pthread_create(&prod, NULL, b17_producer, st) != 0 ||
        pthread_create(&cons, NULL, b17_consumer, st) != 0)
        bench_die("pthread_create failed");

    while (atomic_load_explicit(&st->ready, memory_order_acquire) < 2)
        ;
    uint64_t start = bench_now_ns();
    atomic_store_explicit(&st->go, 1, memory_order_release);
    pthread_join(prod, NULL);
    pthread_join(cons, NULL);
    uint64_t elapsed = bench_now_ns() - start;

    uint64_t expected = msgs * (msgs + 1u) / 2u;
    if (st->checksum != expected)
        bench_die("spsc checksum mismatch: got %" PRIu64 " expected %" PRIu64,
                  st->checksum, expected);

    if (mode == B17_MUTEX)
        pthread_mutex_destroy(&st->q.m.lock);
    bench_free(buf);

    double ns_per_msg = (double)elapsed / (double)msgs;
    double mmsg_s = 1000.0 / ns_per_msg;

    return (struct bench_result){
        .metrics = {
            {"throughput", "Mmsg/s", mmsg_s},
            {"latency", "ns/msg", ns_per_msg},
        },
        .metric_count = 2,
        .sample = {
            .ns_per_pass = ns_per_msg,
            .elapsed_ms = (double)elapsed / 1e6,
            .huge_kib = bench_huge_kib(),
            .settled = true,
        },
    };
}

static const struct bench_config b17_grid[] = {
    {"mutex",         B17_CAP},
    {"shared-line",   B17_CAP},
    {"padded-128",    B17_CAP},
    {"cached-cursor", B17_CAP},
    {"batched-64",    B17_CAP},
};

int main(int argc, char **argv)
{
    static const struct bench_definition def = {
        .id = "b17-spsc-stages",
        .param = "ring_cap",
        .value_flag = "--cap",
        .grid = b17_grid,
        .grid_count = BENCH_COUNT(b17_grid),
        .smoke_cap = B17_CAP,
        .page_policy = BENCH_BASE_POLICY,
        .run = b17_run,
    };
    return bench_main(argc, argv, &def);
}
