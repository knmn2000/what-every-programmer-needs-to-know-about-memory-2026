// SPDX-License-Identifier: MIT
//
// b5-translation: isolates data-TLB reach from L2/DRAM cache capacity, plus
// first-touch page-fault cost. Places one pointer node per OS page with a
// staggered 192-byte intra-page offset (coprime to 64- and 256-set caches) so
// all visited cache lines stay small inside L2 even as the virtual span reaches
// 256 MiB (16,384 x 16 KiB pages touch only 2 MiB of 128 B L2 granules).
#include "common.h"

struct tlb_walk {
    void **cursor;
    uint64_t pages;
};

static void walk_pages(void *context, uint64_t passes)
{
    struct tlb_walk *walk = context;
    void **node = walk->cursor;
    for (uint64_t loads = passes * walk->pages; loads > 0; loads--)
        node = *node;
    bench_keep(node);
    walk->cursor = node;
}

static size_t host_page_size(void)
{
    long ps = sysconf(_SC_PAGESIZE);
    return (ps > 0) ? (size_t)ps : 4096u;
}

static struct bench_result run(const struct bench_config *config,
                               const struct bench_options *options, uint64_t seed)
{
    size_t page_bytes = host_page_size();
    uint64_t span = config->value;
    if (span < 2 * page_bytes || span % page_bytes != 0)
        bench_die("--span-bytes must be a multiple of host page size (%zu) and at least 2 pages",
                  page_bytes);

    uint64_t pages = span / page_bytes;
    bool want_huge = !strcmp(config->variant, "huge-2m");

    // Allocate a fresh anonymous mapping without prefaulting so we can time
    // first-touch write faults separately before building the warmed cycle.
    size_t mapped_bytes = (size_t)span + 2 * BENCH_HUGE_PAGE;
    void *mapping = mmap(NULL, mapped_bytes, PROT_READ | PROT_WRITE,
                         MAP_PRIVATE | MAP_ANON, -1, 0);
    if (mapping == MAP_FAILED)
        bench_die("mmap of %" PRIu64 " bytes: %s", span, strerror(errno));
    uintptr_t start = (uintptr_t)mapping + BENCH_HUGE_PAGE - 1;
    char *base = (char *)(start & ~(uintptr_t)(BENCH_HUGE_PAGE - 1));

#if defined(__linux__)
    (void)madvise(mapping, mapped_bytes, want_huge ? MADV_HUGEPAGE : MADV_NOHUGEPAGE);
#else
    (void)want_huge;
#endif

    uint64_t ft_t0 = bench_now_ns();
    volatile unsigned char *bytes = (volatile unsigned char *)base;
    for (uint64_t p = 0; p < pages; p++)
        bytes[p * page_bytes] = 1;
    uint64_t ft_ns = bench_now_ns() - ft_t0;
    double first_touch_us = ((double)ft_ns / 1000.0) / (double)pages;

#if defined(__linux__)
    if (want_huge && bench_huge_kib() == 0)
        bench_die("no transparent huge pages available for huge-2m variant");
#endif

    // Build a single Sattolo cycle with one node per page and a staggered
    // 192-byte offset (3 x 64 B) so every L1d/L2 cache set is evenly spread.
    uint32_t *next = malloc((size_t)pages * sizeof *next);
    if (!next)
        bench_die("out of memory for %" PRIu64 " pages", pages);
    for (uint64_t i = 0; i < pages; i++)
        next[i] = (uint32_t)i;
    for (uint64_t i = pages - 1; i > 0; i--) {
        uint64_t j = bench_random(&seed) % i;
        uint32_t tmp = next[i];
        next[i] = next[j];
        next[j] = tmp;
    }

    size_t slots = page_bytes / 64u;
    for (uint64_t i = 0; i < pages; i++) {
        uint64_t dst = next[i];
        size_t off_i = ((i * 3u) % slots) * 64u;
        size_t off_d = ((dst * 3u) % slots) * 64u;
        *(void **)(void *)(base + i * page_bytes + off_i) =
            base + dst * page_bytes + off_d;
    }
    free(next);

    struct tlb_walk walk = {(void **)(void *)base, pages};
    struct bench_sample sample = bench_measure(walk_pages, &walk, options->smoke);
    if ((void *)walk.cursor != (void *)base)
        bench_die("the TLB cycle did not return to page 0");
    munmap(mapping, mapped_bytes);

    return (struct bench_result){
        .metrics = {
            {"load_latency", "ns", sample.ns_per_pass / (double)pages},
            {"first_touch_page", "us", first_touch_us},
        },
        .metric_count = 2,
        .sample = sample,
    };
}

#if defined(__APPLE__)
#define SPAN(variant, bytes) {variant, bytes}
#define SPANS(v)                                                               \
    SPAN(v, BENCH_KIB(256)),  SPAN(v, BENCH_KIB(512)),  SPAN(v, BENCH_KIB(768)), \
    SPAN(v, BENCH_MIB(1)),    SPAN(v, BENCH_KIB(1536)), SPAN(v, BENCH_MIB(2)),   \
    SPAN(v, BENCH_KIB(2560)), SPAN(v, BENCH_MIB(3)),    SPAN(v, BENCH_MIB(4)),   \
    SPAN(v, BENCH_MIB(6)),    SPAN(v, BENCH_MIB(8)),    SPAN(v, BENCH_MIB(12)),  \
    SPAN(v, BENCH_MIB(16)),   SPAN(v, BENCH_MIB(24)),   SPAN(v, BENCH_MIB(32)),  \
    SPAN(v, BENCH_MIB(48)),   SPAN(v, BENCH_MIB(64)),   SPAN(v, BENCH_MIB(96)),  \
    SPAN(v, BENCH_MIB(128)),  SPAN(v, BENCH_MIB(192)),  SPAN(v, BENCH_MIB(256))

static const struct bench_config grid[] = {
    SPANS("native-16k"),
};
#else
#define SPAN(variant, bytes) {variant, bytes}
#define SPANS(v)                                                               \
    SPAN(v, BENCH_KIB(64)),   SPAN(v, BENCH_KIB(128)),  SPAN(v, BENCH_KIB(256)), \
    SPAN(v, BENCH_KIB(512)),  SPAN(v, BENCH_MIB(1)),    SPAN(v, BENCH_MIB(2)),   \
    SPAN(v, BENCH_MIB(4)),    SPAN(v, BENCH_MIB(8)),    SPAN(v, BENCH_MIB(16)),  \
    SPAN(v, BENCH_MIB(32)),   SPAN(v, BENCH_MIB(64)),   SPAN(v, BENCH_MIB(128)), \
    SPAN(v, BENCH_MIB(256))

static const struct bench_config grid[] = {
    SPANS("base-4k"),
    SPANS("huge-2m"),
};
#endif

static const struct bench_definition definition = {
    .id = "b5-translation",
    .param = "span_bytes",
    .value_flag = "--span-bytes",
    .grid = grid,
    .grid_count = BENCH_COUNT(grid),
    .smoke_cap = BENCH_MIB(8),
    .page_policy = BENCH_BASE_POLICY,
    .run = run,
};

int main(int argc, char **argv)
{
    return bench_main(argc, argv, &definition);
}
