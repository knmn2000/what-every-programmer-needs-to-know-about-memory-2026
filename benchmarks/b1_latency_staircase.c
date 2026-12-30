// SPDX-License-Identifier: MIT
//
// b1-latency-staircase: ns per dependent load as the working set grows.
// One random cycle visits every line, so no load can start before the previous
// one returns and no prefetcher can guess the next address.
#include "common.h"

struct chase {
    void **cursor;
    uint64_t nodes;
};

static void chase(void *context, uint64_t passes)
{
    struct chase *walk = context;
    void **node = walk->cursor;
    for (uint64_t loads = passes * walk->nodes; loads > 0; loads--)
        node = *node;
    bench_keep(node);
    walk->cursor = node;
}

#if defined(__APPLE__) && defined(__aarch64__)
// One node per 128-byte L2 coherence granule so two nodes never share an L2 line.
#define CHASE_STRIDE 128u
#else
#define CHASE_STRIDE BENCH_LINE
#endif

static struct bench_result run(const struct bench_config *config,
                               const struct bench_options *options, uint64_t seed)
{
    uint64_t bytes = config->value;
    if (bytes % CHASE_STRIDE || bytes < 2 * CHASE_STRIDE)
        bench_die("--size-bytes must be a multiple of %u and at least two lines", CHASE_STRIDE);

    struct bench_buffer buffer = bench_alloc(bytes, BENCH_BASE_PAGES);
    struct chase walk = {buffer.data, bytes / CHASE_STRIDE};
    bench_build_cycle(buffer.data, walk.nodes, CHASE_STRIDE, seed);
    struct bench_sample sample = bench_measure(chase, &walk, options->smoke);
    if ((void *)walk.cursor != buffer.data)
        bench_die("the chase did not return to its first node");
    bench_free(buffer);

    return (struct bench_result){
        .metrics = {{"load_latency", "ns", sample.ns_per_pass / (double)walk.nodes}},
        .metric_count = 1,
        .sample = sample,
    };
}

#define SIZE(bytes) {"random-chase", bytes}
static const struct bench_config grid[] = {
    SIZE(BENCH_KIB(4)),   SIZE(BENCH_KIB(8)),   SIZE(BENCH_KIB(16)),  SIZE(BENCH_KIB(24)),
    SIZE(BENCH_KIB(32)),  SIZE(BENCH_KIB(48)),  SIZE(BENCH_KIB(64)),  SIZE(BENCH_KIB(96)),
    SIZE(BENCH_KIB(128)), SIZE(BENCH_KIB(192)), SIZE(BENCH_KIB(256)), SIZE(BENCH_KIB(384)),
    SIZE(BENCH_KIB(512)), SIZE(BENCH_MIB(1)),   SIZE(BENCH_MIB(2)),   SIZE(BENCH_MIB(3)),
    SIZE(BENCH_MIB(4)),   SIZE(BENCH_MIB(6)),   SIZE(BENCH_MIB(8)),   SIZE(BENCH_MIB(12)),
    SIZE(BENCH_MIB(16)),  SIZE(BENCH_MIB(24)),  SIZE(BENCH_MIB(32)),  SIZE(BENCH_MIB(48)),
    SIZE(BENCH_MIB(64)),  SIZE(BENCH_MIB(128)), SIZE(BENCH_MIB(256)), SIZE(BENCH_MIB(512)),
};

// Base pages, so the TLB knees appear beside the cache knees.
static const struct bench_definition definition = {
    .id = "b1-latency-staircase",
    .param = "size_bytes",
    .value_flag = "--size-bytes",
    .grid = grid,
    .grid_count = BENCH_COUNT(grid),
    .smoke_cap = BENCH_MIB(4),
    .page_policy = BENCH_BASE_POLICY,
    .run = run,
};

int main(int argc, char **argv)
{
    return bench_main(argc, argv, &definition);
}
