// SPDX-License-Identifier: MIT
//
// b2-mlp-chains: throughput of independent pointer chains in a DRAM-sized buffer.
// Little's Law predicts chains * 64 B / latency until the core runs out of
// miss-tracking entries. Beyond that point each chain step takes longer instead.
//
// `chase` uses base pages like b1, so one chain must reproduce b1 at this size.
// Nearly every load then also needs a page walk, and the walkers can saturate
// before the miss-tracking entries do. `chase-thp` (Linux only) uses 2 MiB pages
// to remove the walks, so its plateau is the one to read as the miss limit.
#include "common.h"

#define MAX_CHAINS 32

struct chains {
    void **cursor[MAX_CHAINS];
    void (*advance)(void ***cursor, uint64_t steps);
    uint64_t nodes_per_chain;
};

// Each chain has its own local, so the only dependency between two loads is
// within one chain. A loop over cursor[] would risk serializing on the array.
#define CHAINS_1(X) X(0)
#define CHAINS_2(X) CHAINS_1(X) X(1)
#define CHAINS_4(X) CHAINS_2(X) X(2) X(3)
#define CHAINS_8(X) CHAINS_4(X) X(4) X(5) X(6) X(7)
#define CHAINS_16(X) CHAINS_8(X) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15)
#define CHAINS_32(X)                                                         \
    CHAINS_16(X) X(16) X(17) X(18) X(19) X(20) X(21) X(22) X(23) X(24) X(25) \
    X(26) X(27) X(28) X(29) X(30) X(31)

#define LOAD_CURSOR(i) void **chain##i = cursor[i];
#define FOLLOW(i) chain##i = *chain##i;
#define SAVE_CURSOR(i) cursor[i] = chain##i;

#define DEFINE_ADVANCE(count)                                     \
    static void advance_##count(void ***cursor, uint64_t steps)   \
    {                                                             \
        CHAINS_##count(LOAD_CURSOR)                               \
        for (; steps > 0; steps--) {                              \
            CHAINS_##count(FOLLOW)                                \
        }                                                         \
        CHAINS_##count(SAVE_CURSOR)                               \
    }

DEFINE_ADVANCE(1)
DEFINE_ADVANCE(2)
DEFINE_ADVANCE(4)
DEFINE_ADVANCE(8)
DEFINE_ADVANCE(16)
DEFINE_ADVANCE(32)

static void advance_all(void *context, uint64_t passes)
{
    struct chains *chains = context;
    chains->advance(chains->cursor, passes * chains->nodes_per_chain);
    bench_keep(chains->cursor);
}

static struct bench_result run(const struct bench_config *config,
                               const struct bench_options *options, uint64_t seed)
{
    struct chains chains = {0};
    uint64_t count = config->value, bytes = options->buffer_bytes;
    switch (count) {
    case 1: chains.advance = advance_1; break;
    case 2: chains.advance = advance_2; break;
    case 4: chains.advance = advance_4; break;
    case 8: chains.advance = advance_8; break;
    case 16: chains.advance = advance_16; break;
    case 32: chains.advance = advance_32; break;
    default: bench_die("--chains must be 1, 2, 4, 8, 16 or 32");
    }
    if (bytes < BENCH_MIB(1) || bytes % BENCH_MIB(1))
        bench_die("--buffer-bytes must be a whole number of MiB");

#if defined(__APPLE__) && defined(__aarch64__)
// One node per 128-byte L2 granule on Apple Silicon so random steps never share an L2 line.
#define CHAIN_STRIDE 128u
#else
#define CHAIN_STRIDE BENCH_LINE
#endif

    // Chains split the buffer, so the total footprint is the same for every count.
    bool thp = !strcmp(config->variant, "chase-thp");
    struct bench_buffer buffer = bench_alloc(bytes, thp ? BENCH_HUGE_PAGES : BENCH_BASE_PAGES);
    uint64_t chain_bytes = bytes / count;
    chains.nodes_per_chain = chain_bytes / CHAIN_STRIDE;
    for (uint64_t i = 0; i < count; i++) {
        char *first = (char *)buffer.data + i * chain_bytes;
        bench_build_cycle(first, chains.nodes_per_chain, CHAIN_STRIDE, seed + (i << 32));
        chains.cursor[i] = (void **)first;
    }

    struct bench_sample sample = bench_measure(advance_all, &chains, options->smoke);
    for (uint64_t i = 0; i < count; i++)
        if ((char *)chains.cursor[i] != (char *)buffer.data + i * chain_bytes)
            bench_die("chain %" PRIu64 " did not return to its first node", i);
    bench_free(buffer);

    double step_ns = sample.ns_per_pass / (double)chains.nodes_per_chain;
    return (struct bench_result){
        .metrics = {{"bandwidth", "GB/s", (double)(count * BENCH_LINE) / step_ns},
                    {"chain_step", "ns", step_ns}},
        .metric_count = 2,
        .sample = sample,
    };
}

#define CHAIN_COUNTS(variant)                                      \
    {variant, 1}, {variant, 2}, {variant, 4}, {variant, 8},        \
    {variant, 16}, {variant, 32}

static const struct bench_config grid[] = {
    CHAIN_COUNTS("chase"),
#if defined(__linux__)
    CHAIN_COUNTS("chase-thp"),
#endif
};

static const struct bench_definition definition = {
    .id = "b2-mlp-chains",
    .param = "chains",
    .value_flag = "--chains",
    .grid = grid,
    .grid_count = BENCH_COUNT(grid),
    .buffer_bytes = BENCH_MIB(256),
    .smoke_buffer_bytes = BENCH_MIB(16),
    .page_policy = "chase: " BENCH_BASE_POLICY "; chase-thp: MADV_HUGEPAGE",
    .run = run,
};

int main(int argc, char **argv)
{
    return bench_main(argc, argv, &definition);
}
