// SPDX-License-Identifier: MIT
//
// b3-set-conflicts: cost per access when a few lines compete for few L1d sets.
// `lines-16` and `lines-32` chase that many lines spaced one stride apart. They
// fit in any L1d, so a slow stride means conflicts and not capacity.
//   64 sets  (x86 P- and E-cores): lines repeat a set every 4 KiB.
//   256 sets (Apple P-cores):      lines repeat a set every 16 KiB.
// `column-sum` shows the same effect in a 2048 x 2048 matrix of doubles.
#include "common.h"

#define MATRIX_ORDER 2048u

struct walk {
    void **cursor;
    uint64_t lines;
};

struct matrix {
    const double *cells;
    size_t row_cells;
    double total;
};

static void walk_lines(void *context, uint64_t passes)
{
    struct walk *walk = context;
    void **line = walk->cursor;
    for (uint64_t loads = passes * walk->lines; loads > 0; loads--)
        line = *line;
    bench_keep(line);
    walk->cursor = line;
}

static void sum_columns(void *context, uint64_t passes)
{
    struct matrix *matrix = context;
    const double *cells = matrix->cells;
    size_t row_cells = matrix->row_cells;
    double total = 0;
    for (; passes > 0; passes--) {
        for (size_t column = 0; column < MATRIX_ORDER; column++) {
            for (size_t row = 0; row < MATRIX_ORDER; row++)
                total += cells[row * row_cells + column];
            bench_keep(cells);  // forbids interchange into a row-order walk
        }
    }
    matrix->total += total;
}

static struct bench_result run_lines(uint64_t lines, uint64_t stride, bool smoke, uint64_t seed)
{
    if (stride < BENCH_LINE || stride % BENCH_LINE)
        bench_die("--stride-bytes must be a multiple of %u", BENCH_LINE);
    struct bench_buffer buffer = bench_alloc(lines * stride, BENCH_HUGE_PAGES);
    struct walk walk = {buffer.data, lines};
    bench_build_cycle(buffer.data, lines, stride, seed);
    struct bench_sample sample = bench_measure(walk_lines, &walk, smoke);
    if ((void *)walk.cursor != buffer.data)
        bench_die("the walk did not return to its first line");
    bench_free(buffer);
    return (struct bench_result){
        .metrics = {{"access_time", "ns", sample.ns_per_pass / (double)lines}},
        .metric_count = 1,
        .sample = sample,
    };
}

static struct bench_result run_column_sum(uint64_t stride, bool smoke)
{
    if (stride < MATRIX_ORDER * sizeof(double) || stride % sizeof(double))
        bench_die("column-sum needs --stride-bytes of at least %zu, in whole doubles",
                  MATRIX_ORDER * sizeof(double));
    struct bench_buffer buffer = bench_alloc(MATRIX_ORDER * stride, BENCH_HUGE_PAGES);
    double *cells = buffer.data;
    size_t row_cells = stride / sizeof(double);
    for (size_t i = 0; i < MATRIX_ORDER * row_cells; i++)
        cells[i] = 1.0;

    struct matrix matrix = {cells, row_cells, 0};
    struct bench_sample sample = bench_measure(sum_columns, &matrix, smoke);
    double visits = matrix.total / ((double)MATRIX_ORDER * MATRIX_ORDER);
    if (visits < 1 || visits != (double)(uint64_t)visits)
        bench_die("the column sum skipped cells");
    bench_free(buffer);
    return (struct bench_result){
        .metrics = {{"access_time", "ns",
                     sample.ns_per_pass / ((double)MATRIX_ORDER * MATRIX_ORDER)}},
        .metric_count = 1,
        .sample = sample,
    };
}

// L1d line-size probe: 16 nodes on distinct pages, half at page offset 0 and half
// at offset 64. With 64-byte L1d lines they fill two 8-way sets and hit in L1d;
// with 128-byte L1d lines all 16 share one set and thrash.
static struct bench_result run_lines_split64(uint64_t lines, uint64_t stride,
                                             bool smoke, uint64_t seed)
{
    if (lines < 2 || lines % 2 != 0 || stride < 128 || stride % BENCH_LINE)
        bench_die("split64 needs an even line count and stride >= 128");
    struct bench_buffer buffer = bench_alloc(lines * stride, BENCH_HUGE_PAGES);
    char *base = buffer.data;
    uint64_t *order = malloc(lines * sizeof *order);
    if (!order)
        bench_die("out of memory");
    for (uint64_t i = 0; i < lines; i++)
        order[i] = i;
    for (uint64_t i = lines - 1; i > 0; i--) {
        uint64_t j = bench_random(&seed) % (i + 1);
        uint64_t tmp = order[i];
        order[i] = order[j];
        order[j] = tmp;
    }
    for (uint64_t i = 0; i < lines; i++) {
        uint64_t cur = order[i], nxt = order[(i + 1) % lines];
        uint64_t cur_off = cur * stride + (cur < lines / 2 ? 0u : 64u);
        uint64_t nxt_off = nxt * stride + (nxt < lines / 2 ? 0u : 64u);
        *(void **)(void *)(base + cur_off) = base + nxt_off;
    }
    free(order);

    struct walk walk = {(void **)(void *)base, lines};
    struct bench_sample sample = bench_measure(walk_lines, &walk, smoke);
    if ((void *)walk.cursor != buffer.data)
        bench_die("the split64 walk did not return to its first line");
    bench_free(buffer);
    return (struct bench_result){
        .metrics = {{"access_time", "ns", sample.ns_per_pass / (double)lines}},
        .metric_count = 1,
        .sample = sample,
    };
}

static struct bench_result run(const struct bench_config *config,
                               const struct bench_options *options, uint64_t seed)
{
    if (!strcmp(config->variant, "lines-16"))
        return run_lines(16, config->value, options->smoke, seed);
    if (!strcmp(config->variant, "lines-16-split64"))
        return run_lines_split64(16, config->value, options->smoke, seed);
    if (!strcmp(config->variant, "lines-32"))
        return run_lines(32, config->value, options->smoke, seed);
    return run_column_sum(config->value, options->smoke);
}

#define STRIDES(variant)                                                      \
    {variant, 64}, {variant, 128}, {variant, 256}, {variant, 512},            \
    {variant, 1024}, {variant, 2048},                                         \
    {variant, 4096}, {variant, 4096 + 64}, {variant, 4096 + 256},             \
    {variant, 8192}, {variant, 8192 + 64}, {variant, 8192 + 256},             \
    {variant, 16384}, {variant, 16384 + 64}, {variant, 16384 + 256},          \
    {variant, 32768}

static const struct bench_config grid[] = {
    STRIDES("lines-16"),
    {"lines-16-split64", 4096},
    {"lines-16-split64", 16384},
    STRIDES("lines-32"),
    {"column-sum", 8 * MATRIX_ORDER},
    {"column-sum", 8 * (MATRIX_ORDER + 8)},
    {"column-sum", 8 * (MATRIX_ORDER + 32)},
};

// Huge pages, because the same strides also collide in the L1 dTLB. With 4 KiB
// pages a 32 KiB stride would charge TLB conflicts to the cache.
static const struct bench_definition definition = {
    .id = "b3-set-conflicts",
    .param = "stride_bytes",
    .value_flag = "--stride-bytes",
    .grid = grid,
    .grid_count = BENCH_COUNT(grid),
    .page_policy = BENCH_HUGE_POLICY,
    .run = run,
};

int main(int argc, char **argv)
{
    return bench_main(argc, argv, &definition);
}
