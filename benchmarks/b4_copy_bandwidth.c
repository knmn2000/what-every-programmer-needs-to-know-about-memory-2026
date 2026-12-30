// SPDX-License-Identifier: MIT
//
// b4-copy-bandwidth: decimal GB/s of bytes copied, from L2-sized buffers to DRAM.
//
// The result counts bytes copied, not bytes moved. An ordinary store first reads
// the line it overwrites, so a copy in DRAM moves three bytes per byte copied:
// source read, ownership read and write-back. Skipping the ownership read leaves
// two. That multiplier is model arithmetic, so it goes to the log as a note and
// never into the CSV of measurements.
#include "common.h"

#if defined(__x86_64__)
#include <immintrin.h>
#endif

typedef void (*copy_fn)(unsigned char *dst, const unsigned char *src, size_t bytes);

struct copy {
    unsigned char *dst;
    const unsigned char *src;
    size_t bytes;
    copy_fn copy;
};

static void copy_repeatedly(void *context, uint64_t passes)
{
    struct copy *job = context;
    for (; passes > 0; passes--) {
        job->copy(job->dst, job->src, job->bytes);
        bench_keep(job->dst);
    }
}

// Without the empty asm, -O3 turns this loop into vector code or a memcpy call.
static void copy_scalar(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    uint64_t *to = (uint64_t *)(void *)dst;
    const uint64_t *from = (const uint64_t *)(const void *)src;
    for (size_t i = 0; i < bytes / sizeof *to; i++) {
        uint64_t word = from[i];
        __asm__ volatile("" : "+r"(word));
        to[i] = word;
    }
}

static void copy_memcpy(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    memcpy(dst, src, bytes);
}

#if defined(__x86_64__)

__attribute__((target("avx2")))
static void copy_streaming_avx2(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    for (size_t i = 0; i < bytes; i += 64) {
        __m256i low = _mm256_load_si256((const __m256i *)(const void *)(src + i));
        __m256i high = _mm256_load_si256((const __m256i *)(const void *)(src + i + 32));
        _mm256_stream_si256((__m256i *)(void *)(dst + i), low);
        _mm256_stream_si256((__m256i *)(void *)(dst + i + 32), high);
    }
    _mm_sfence();
}

static void copy_streaming_sse2(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    for (size_t i = 0; i < bytes; i += 16)
        _mm_stream_si128((__m128i *)(void *)(dst + i),
                         _mm_load_si128((const __m128i *)(const void *)(src + i)));
    _mm_sfence();
}

static void copy_streaming(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    if (__builtin_cpu_supports("avx2"))
        copy_streaming_avx2(dst, src, bytes);
    else
        copy_streaming_sse2(dst, src, bytes);
}

static void copy_rep_movsb(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    __asm__ volatile("rep movsb" : "+D"(dst), "+S"(src), "+c"(bytes) : : "memory");
}

#else

static void copy_stp(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    for (; bytes > 0; bytes -= 64, dst += 64, src += 64)
        __asm__ volatile("ldp q0, q1, [%1]\n\t"
                         "ldp q2, q3, [%1, #32]\n\t"
                         "stp q0, q1, [%0]\n\t"
                         "stp q2, q3, [%0, #32]"
                         : : "r"(dst), "r"(src) : "v0", "v1", "v2", "v3", "memory");
}

static void copy_streaming(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    for (; bytes > 0; bytes -= 64, dst += 64, src += 64)
        __asm__ volatile("ldp q0, q1, [%1]\n\t"
                         "ldp q2, q3, [%1, #32]\n\t"
                         "stnp q0, q1, [%0]\n\t"
                         "stnp q2, q3, [%0, #32]"
                         : : "r"(dst), "r"(src) : "v0", "v1", "v2", "v3", "memory");
    __asm__ volatile("dsb ishst" : : : "memory");
}

// DC ZVA claims a zeroed line without reading it, then ordinary stores fill it.
static void copy_dczva(unsigned char *dst, const unsigned char *src, size_t bytes)
{
    uint64_t dczid;
    __asm__("mrs %0, dczid_el0" : "=r"(dczid));
    size_t block = (size_t)4 << (dczid & 15);
    if ((dczid & 16) || block < 64 || bytes % block)
        bench_die("this system does not allow DC ZVA for %zu-byte copies", bytes);
    for (size_t i = 0; i < bytes; i += 64) {
        if (i % block == 0)
            __asm__ volatile("dc zva, %0" : : "r"(dst + i) : "memory");
        __asm__ volatile("ldp q0, q1, [%1]\n\t"
                         "ldp q2, q3, [%1, #32]\n\t"
                         "stp q0, q1, [%0]\n\t"
                         "stp q2, q3, [%0, #32]"
                         : : "r"(dst + i), "r"(src + i) : "v0", "v1", "v2", "v3", "memory");
    }
}

#endif

static const struct variant {
    const char *name;
    copy_fn copy;
    const char *traffic_note;
} variants[] = {
    {"scalar", copy_scalar,
     "dram_traffic_model=3x(source_read+ownership_read+write_back)"},
    {"memcpy", copy_memcpy,
     "dram_traffic_model=2x_or_3x(library_may_switch_to_non_temporal_stores)"},
#if defined(__x86_64__)
    {"streaming", copy_streaming, "dram_traffic_model=2x(source_read+streamed_write)"},
    {"rep_movsb", copy_rep_movsb,
     "dram_traffic_model=2x_or_3x(microcode_may_skip_the_ownership_read)"},
#else
    {"stp", copy_stp,
     "dram_traffic_model=3x(ordinary_STP_control_against_STNP)"},
    {"streaming", copy_streaming,
     "dram_traffic_model=2x_or_3x(STNP_is_a_hint_the_core_may_ignore)"},
    {"dczva", copy_dczva, "dram_traffic_model=2x(source_read+write_back)"},
#endif
};

static struct bench_result run(const struct bench_config *config,
                               const struct bench_options *options, uint64_t seed)
{
    const struct variant *variant = variants;
    while (strcmp(variant->name, config->variant) != 0)
        variant++;
    size_t bytes = config->value;
    if (bytes < BENCH_LINE || bytes % BENCH_LINE)
        bench_die("--size-bytes must be a multiple of %u", BENCH_LINE);

    struct bench_buffer src = bench_alloc(bytes, BENCH_BASE_PAGES);
    struct bench_buffer dst = bench_alloc(bytes, BENCH_BASE_PAGES);
    uint64_t *words = src.data;
    for (size_t i = 0; i < bytes / sizeof *words; i++)
        words[i] = bench_random(&seed);

    struct copy job = {dst.data, src.data, bytes, variant->copy};
    struct bench_sample sample = bench_measure(copy_repeatedly, &job, options->smoke);
    if (memcmp(dst.data, src.data, bytes) != 0)
        bench_die("%s did not copy the source", variant->name);
    bench_free(src);
    bench_free(dst);

    const char *note = variant->traffic_note;
#if defined(__aarch64__)
    static char dczva_note[96];
    if (!strcmp(variant->name, "dczva")) {
        uint64_t dczid;
        __asm__("mrs %0, dczid_el0" : "=r"(dczid));
        snprintf(dczva_note, sizeof dczva_note,
                 "dram_traffic_model=2x(source_read+write_back);dczid_el0_block=%zu",
                 (size_t)4 << (dczid & 15));
        note = dczva_note;
    }
#endif

    return (struct bench_result){
        .metrics = {{"copy_bandwidth", "GB/s", (double)bytes / sample.ns_per_pass}},
        .metric_count = 1,
        .sample = sample,
        .note = note,
    };
}

#define SIZES(variant)                                                   \
    {variant, BENCH_KIB(64)}, {variant, BENCH_KIB(512)},                 \
    {variant, BENCH_MIB(4)}, {variant, BENCH_MIB(32)},                   \
    {variant, BENCH_MIB(128)}, {variant, BENCH_MIB(256)}

static const struct bench_config grid[] = {
    SIZES("scalar"),
    SIZES("memcpy"),
#if defined(__x86_64__)
    SIZES("streaming"),
    SIZES("rep_movsb"),
#else
    SIZES("stp"),
    SIZES("streaming"),
    SIZES("dczva"),
#endif
};

static const struct bench_definition definition = {
    .id = "b4-copy-bandwidth",
    .param = "size_bytes",
    .value_flag = "--size-bytes",
    .grid = grid,
    .grid_count = BENCH_COUNT(grid),
    .smoke_cap = BENCH_MIB(16),
    .page_policy = BENCH_BASE_POLICY,
    .run = run,
};

int main(int argc, char **argv)
{
    return bench_main(argc, argv, &definition);
}
