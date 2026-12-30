// SPDX-License-Identifier: MIT
//
// Benchmark 16: dense double-precision matrix multiplication (C = A * B) across
// five optimization stages from Chapter 10 (Case 1):
//   Stage 0: columns     (i-j-k, strided column walk over B)
//   Stage 1: rows        (i-k-j, contiguous row sweeps over B and C)
//   Stage 2: blocked     (32x32 tiles, unpadded power-of-two row stride)
//   Stage 3: padded      (32x32 tiles, rows padded by +32 doubles = +256 B)
//   Stage 4: packed-simd (packed panels + 4x4 register-tiled FMA micro-kernel)

#include "common.h"

#include <math.h>
#if defined(__aarch64__)
#include <arm_neon.h>
#elif defined(__x86_64__) && defined(__AVX2__) && defined(__FMA__)
#include <immintrin.h>
#endif

#define B16_TILE 32u
#define B16_PAD_DOUBLES 32u
#define B16_MC 64u
#define B16_KC 256u
#define B16_NC 256u

static void b16_fill_matrix(double *m, size_t n, size_t ld, uint64_t seed)
{
    for (size_t i = 0; i < n; i++) {
        double *row = m + i * ld;
        for (size_t j = 0; j < n; j++)
            row[j] = (double)((bench_random(&seed) & 0x3ffu) + 1u) * (1.0 / 1024.0);
    }
}

static void b16_zero_matrix(double *m, size_t n, size_t ld)
{
    for (size_t i = 0; i < n; i++)
        memset(m + i * ld, 0, n * sizeof(double));
}

// Stage 0: i-j-k (column walk over B).
static void b16_columns(size_t n, size_t ld,
                        const double *restrict a,
                        const double *restrict b,
                        double *restrict c)
{
    for (size_t i = 0; i < n; i++) {
        for (size_t j = 0; j < n; j++) {
            double sum = 0.0;
            for (size_t k = 0; k < n; k++)
                sum += a[i * ld + k] * b[k * ld + j];
            c[i * ld + j] = sum;
        }
    }
}

// Stage 1: i-k-j (contiguous row access over B and C).
static void b16_rows(size_t n, size_t ld,
                     const double *restrict a,
                     const double *restrict b,
                     double *restrict c)
{
    b16_zero_matrix(c, n, ld);
    for (size_t i = 0; i < n; i++) {
        double *ci = c + i * ld;
        const double *ai = a + i * ld;
        for (size_t k = 0; k < n; k++) {
            double aik = ai[k];
            const double *bk = b + k * ld;
            for (size_t j = 0; j < n; j++)
                ci[j] += aik * bk[j];
        }
    }
}

// Stages 2 & 3: 32x32 tiled i-k-j (unpadded ld == n vs padded ld == n + 32).
static void b16_blocked(size_t n, size_t ld,
                        const double *restrict a,
                        const double *restrict b,
                        double *restrict c)
{
    b16_zero_matrix(c, n, ld);
    for (size_t ii = 0; ii < n; ii += B16_TILE) {
        size_t i_end = ii + B16_TILE < n ? ii + B16_TILE : n;
        for (size_t kk = 0; kk < n; kk += B16_TILE) {
            size_t k_end = kk + B16_TILE < n ? kk + B16_TILE : n;
            for (size_t jj = 0; jj < n; jj += B16_TILE) {
                size_t j_end = jj + B16_TILE < n ? jj + B16_TILE : n;
                for (size_t i = ii; i < i_end; i++) {
                    double *ci = c + i * ld;
                    const double *ai = a + i * ld;
                    for (size_t k = kk; k < k_end; k++) {
                        double aik = ai[k];
                        const double *bk = b + k * ld;
                        for (size_t j = jj; j < j_end; j++)
                            ci[j] += aik * bk[j];
                    }
                }
            }
        }
    }
}

// Stage 4: Goto/BLIS-style panel packing + 4x4 register-tiled FMA micro-kernel.
static void b16_pack_a(size_t mc, size_t kc, size_t ld,
                       const double *restrict a, double *restrict ap)
{
    for (size_t i = 0; i < mc; i += 4) {
        for (size_t k = 0; k < kc; k++) {
            ap[0] = a[(i + 0) * ld + k];
            ap[1] = a[(i + 1) * ld + k];
            ap[2] = a[(i + 2) * ld + k];
            ap[3] = a[(i + 3) * ld + k];
            ap += 4;
        }
    }
}

static void b16_pack_b(size_t kc, size_t nc, size_t ld,
                       const double *restrict b, double *restrict bp)
{
    for (size_t j = 0; j < nc; j += 4) {
        for (size_t k = 0; k < kc; k++) {
            const double *row = b + k * ld + j;
            bp[0] = row[0];
            bp[1] = row[1];
            bp[2] = row[2];
            bp[3] = row[3];
            bp += 4;
        }
    }
}

static void b16_microkernel_4x4(size_t kc, size_t ld,
                                const double *restrict ap,
                                const double *restrict bp,
                                double *restrict c)
{
#if defined(__aarch64__)
    float64x2_t c00 = vld1q_f64(c + 0 * ld + 0), c01 = vld1q_f64(c + 0 * ld + 2);
    float64x2_t c10 = vld1q_f64(c + 1 * ld + 0), c11 = vld1q_f64(c + 1 * ld + 2);
    float64x2_t c20 = vld1q_f64(c + 2 * ld + 0), c21 = vld1q_f64(c + 2 * ld + 2);
    float64x2_t c30 = vld1q_f64(c + 3 * ld + 0), c31 = vld1q_f64(c + 3 * ld + 2);

    for (size_t k = 0; k < kc; k++) {
        float64x2_t b0 = vld1q_f64(bp + 0);
        float64x2_t b1 = vld1q_f64(bp + 2);
        float64x2_t a01 = vld1q_f64(ap + 0);
        float64x2_t a23 = vld1q_f64(ap + 2);
        c00 = vfmaq_laneq_f64(c00, b0, a01, 0);
        c01 = vfmaq_laneq_f64(c01, b1, a01, 0);
        c10 = vfmaq_laneq_f64(c10, b0, a01, 1);
        c11 = vfmaq_laneq_f64(c11, b1, a01, 1);
        c20 = vfmaq_laneq_f64(c20, b0, a23, 0);
        c21 = vfmaq_laneq_f64(c21, b1, a23, 0);
        c30 = vfmaq_laneq_f64(c30, b0, a23, 1);
        c31 = vfmaq_laneq_f64(c31, b1, a23, 1);
        ap += 4;
        bp += 4;
    }

    vst1q_f64(c + 0 * ld + 0, c00); vst1q_f64(c + 0 * ld + 2, c01);
    vst1q_f64(c + 1 * ld + 0, c10); vst1q_f64(c + 1 * ld + 2, c11);
    vst1q_f64(c + 2 * ld + 0, c20); vst1q_f64(c + 2 * ld + 2, c21);
    vst1q_f64(c + 3 * ld + 0, c30); vst1q_f64(c + 3 * ld + 2, c31);
#elif defined(__x86_64__) && defined(__AVX2__) && defined(__FMA__)
    __m256d c0 = _mm256_loadu_pd(c + 0 * ld);
    __m256d c1 = _mm256_loadu_pd(c + 1 * ld);
    __m256d c2 = _mm256_loadu_pd(c + 2 * ld);
    __m256d c3 = _mm256_loadu_pd(c + 3 * ld);

    for (size_t k = 0; k < kc; k++) {
        __m256d bv = _mm256_loadu_pd(bp);
        c0 = _mm256_fmadd_pd(_mm256_set1_pd(ap[0]), bv, c0);
        c1 = _mm256_fmadd_pd(_mm256_set1_pd(ap[1]), bv, c1);
        c2 = _mm256_fmadd_pd(_mm256_set1_pd(ap[2]), bv, c2);
        c3 = _mm256_fmadd_pd(_mm256_set1_pd(ap[3]), bv, c3);
        ap += 4;
        bp += 4;
    }

    _mm256_storeu_pd(c + 0 * ld, c0);
    _mm256_storeu_pd(c + 1 * ld, c1);
    _mm256_storeu_pd(c + 2 * ld, c2);
    _mm256_storeu_pd(c + 3 * ld, c3);
#else
    double acc[4][4];
    for (size_t r = 0; r < 4; r++)
        for (size_t col = 0; col < 4; col++)
            acc[r][col] = c[r * ld + col];

    for (size_t k = 0; k < kc; k++) {
        for (size_t r = 0; r < 4; r++) {
            double ar = ap[r];
            for (size_t col = 0; col < 4; col++)
                acc[r][col] += ar * bp[col];
        }
        ap += 4;
        bp += 4;
    }

    for (size_t r = 0; r < 4; r++)
        for (size_t col = 0; col < 4; col++)
            c[r * ld + col] = acc[r][col];
#endif
}

static void b16_packed_simd(size_t n, size_t ld,
                            const double *restrict a,
                            const double *restrict b,
                            double *restrict c,
                            double *restrict ap,
                            double *restrict bp)
{
    b16_zero_matrix(c, n, ld);
    for (size_t jc = 0; jc < n; jc += B16_NC) {
        size_t nc = jc + B16_NC <= n ? B16_NC : n - jc;
        for (size_t pc = 0; pc < n; pc += B16_KC) {
            size_t kc = pc + B16_KC <= n ? B16_KC : n - pc;
            b16_pack_b(kc, nc, ld, b + pc * ld + jc, bp);
            for (size_t ic = 0; ic < n; ic += B16_MC) {
                size_t mc = ic + B16_MC <= n ? B16_MC : n - ic;
                b16_pack_a(mc, kc, ld, a + ic * ld + pc, ap);
                for (size_t jr = 0; jr < nc; jr += 4) {
                    const double *b_panel = bp + jr * kc;
                    for (size_t ir = 0; ir < mc; ir += 4) {
                        const double *a_panel = ap + ir * kc;
                        b16_microkernel_4x4(kc, ld, a_panel, b_panel,
                                            c + (ic + ir) * ld + (jc + jr));
                    }
                }
            }
        }
    }
}

static void b16_verify(size_t n, size_t ld, const double *a, const double *b,
                       const double *c)
{
    // Check 16 pseudo-random output entries directly against dot products.
    uint64_t s = 0x16161616u;
    for (int t = 0; t < 16; t++) {
        size_t i = bench_random(&s) % n;
        size_t j = bench_random(&s) % n;
        double ref = 0.0;
        for (size_t k = 0; k < n; k++)
            ref += a[i * ld + k] * b[k * ld + j];
        double diff = fabs(c[i * ld + j] - ref);
        if (diff > 1e-6 * (fabs(ref) + 1.0))
            bench_die("gemm verification failed at (%zu,%zu): got %.9f ref %.9f",
                      i, j, c[i * ld + j], ref);
    }
}

struct b16_ctx {
    const char *variant;
    size_t n;
    size_t ld;
    const double *a;
    const double *b;
    double *c;
    double *ap;
    double *bp;
};

static void b16_pass(void *raw, uint64_t passes)
{
    struct b16_ctx *ctx = raw;
    for (uint64_t p = 0; p < passes; p++) {
        if (!strcmp(ctx->variant, "columns"))
            b16_columns(ctx->n, ctx->ld, ctx->a, ctx->b, ctx->c);
        else if (!strcmp(ctx->variant, "rows"))
            b16_rows(ctx->n, ctx->ld, ctx->a, ctx->b, ctx->c);
        else if (!strcmp(ctx->variant, "blocked") || !strcmp(ctx->variant, "padded"))
            b16_blocked(ctx->n, ctx->ld, ctx->a, ctx->b, ctx->c);
        else
            b16_packed_simd(ctx->n, ctx->ld, ctx->a, ctx->b, ctx->c, ctx->ap, ctx->bp);
        bench_keep(ctx->c);
    }
}

static struct bench_result b16_run(const struct bench_config *config,
                                   const struct bench_options *options, uint64_t seed)
{
    size_t n = (size_t)config->value;
    if (n < 4 || (n % 4) != 0)
        bench_die("matrix_n must be a multiple of 4, not %zu", n);
    bool padded = !strcmp(config->variant, "padded");
    size_t ld = padded ? n + B16_PAD_DOUBLES : n;
    size_t mat_bytes = n * ld * sizeof(double);

    struct bench_buffer ba = bench_alloc(mat_bytes, BENCH_BASE_PAGES);
    struct bench_buffer bb = bench_alloc(mat_bytes, BENCH_BASE_PAGES);
    struct bench_buffer bc = bench_alloc(mat_bytes, BENCH_BASE_PAGES);
    struct bench_buffer bap = bench_alloc(B16_MC * B16_KC * sizeof(double), BENCH_BASE_PAGES);
    struct bench_buffer bbp = bench_alloc(B16_KC * B16_NC * sizeof(double), BENCH_BASE_PAGES);

    b16_fill_matrix(ba.data, n, ld, seed);
    b16_fill_matrix(bb.data, n, ld, seed ^ 0x9e3779b9u);

    struct b16_ctx ctx = {
        .variant = config->variant,
        .n = n,
        .ld = ld,
        .a = ba.data,
        .b = bb.data,
        .c = bc.data,
        .ap = bap.data,
        .bp = bbp.data,
    };

    struct bench_sample sample;
    if (!options->smoke && n >= 1024) {
        // Large matrices already take >100 ms per pass; one warmup pass plus one
        // fresh timed pass avoids wasting minutes multiplying passes.
        if (strcmp(config->variant, "columns") != 0)
            b16_pass(&ctx, 1);
        double elapsed = bench_time_passes(b16_pass, &ctx, 1);
        sample = (struct bench_sample){
            .ns_per_pass = elapsed,
            .elapsed_ms = elapsed / 1e6,
            .huge_kib = bench_huge_kib(),
            .settled = true,
        };
    } else {
        sample = bench_measure(b16_pass, &ctx, options->smoke);
    }

    b16_verify(n, ld, ba.data, bb.data, bc.data);

    double flops = 2.0 * (double)n * (double)n * (double)n;
    double gflops = flops / sample.ns_per_pass;
    double ms = sample.ns_per_pass / 1e6;

    bench_free(bbp);
    bench_free(bap);
    bench_free(bc);
    bench_free(bb);
    bench_free(ba);

    return (struct bench_result){
        .metrics = {
            {"throughput", "GFLOP/s", gflops},
            {"time_ms", "ms", ms},
        },
        .metric_count = 2,
        .sample = sample,
    };
}

static const struct bench_config b16_grid[] = {
    {"columns",     2048},
    {"rows",        2048},
    {"blocked",     2048},
    {"padded",      2048},
    {"packed-simd", 2048},
};

int main(int argc, char **argv)
{
    static const struct bench_definition def = {
        .id = "b16-gemm-stages",
        .param = "matrix_n",
        .value_flag = "--size",
        .grid = b16_grid,
        .grid_count = BENCH_COUNT(b16_grid),
        .smoke_cap = 128,
        .page_policy = BENCH_BASE_POLICY,
        .run = b16_run,
    };
    return bench_main(argc, argv, &def);
}
