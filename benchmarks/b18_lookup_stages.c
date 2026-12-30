// SPDX-License-Identifier: MIT
//
// Benchmark 18: key-value lookup stages from Chapter 10 (Case 3):
//   Stage 0: rb-tree       (heap-allocated red-black tree, 1 node per malloc)
//   Stage 1: btree-16      (sorted B-tree, 15 keys / 16 children per 256 B node)
//   Stage 2: swiss-simd    (open-addressed table, 16-byte SIMD control groups)
//   Stage 3: swiss-batch16 (same Swiss table, 16 independent lookups prefetched)

#include "common.h"

#if defined(__aarch64__)
#include <arm_neon.h>
#elif defined(__x86_64__)
#include <emmintrin.h>
#endif

#define B18_QUERIES_FULL 1000000u
#define B18_QUERIES_SMOKE 50000u
#define B18_BATCH 16u

static inline uint64_t b18_hash(uint64_t x)
{
    x ^= x >> 30;
    x *= 0xbf58476d1ce4e5b9u;
    x ^= x >> 27;
    x *= 0x94d049bb133111ebu;
    return x ^ (x >> 31);
}

// ------------------------------------------------------------ Stage 0: RB-tree

struct rb_node {
    uint64_t key;
    uint64_t val;
    struct rb_node *left;
    struct rb_node *right;
    struct rb_node *parent;
    uint8_t red;
};

static void rb_rot_left(struct rb_node **root, struct rb_node *x)
{
    struct rb_node *y = x->right;
    x->right = y->left;
    if (y->left)
        y->left->parent = x;
    y->parent = x->parent;
    if (!x->parent)
        *root = y;
    else if (x == x->parent->left)
        x->parent->left = y;
    else
        x->parent->right = y;
    y->left = x;
    x->parent = y;
}

static void rb_rot_right(struct rb_node **root, struct rb_node *y)
{
    struct rb_node *x = y->left;
    y->left = x->right;
    if (x->right)
        x->right->parent = y;
    x->parent = y->parent;
    if (!y->parent)
        *root = x;
    else if (y == y->parent->left)
        y->parent->left = x;
    else
        y->parent->right = x;
    x->right = y;
    y->parent = x;
}

static void rb_insert(struct rb_node **root, struct rb_node *z)
{
    struct rb_node *y = NULL;
    struct rb_node *x = *root;
    while (x) {
        y = x;
        x = z->key < x->key ? x->left : x->right;
    }
    z->parent = y;
    if (!y)
        *root = z;
    else if (z->key < y->key)
        y->left = z;
    else
        y->right = z;
    z->left = z->right = NULL;
    z->red = 1;

    while (z->parent && z->parent->red) {
        struct rb_node *gp = z->parent->parent;
        if (z->parent == gp->left) {
            struct rb_node *u = gp->right;
            if (u && u->red) {
                z->parent->red = 0;
                u->red = 0;
                gp->red = 1;
                z = gp;
            } else {
                if (z == z->parent->right) {
                    z = z->parent;
                    rb_rot_left(root, z);
                }
                z->parent->red = 0;
                gp->red = 1;
                rb_rot_right(root, gp);
            }
        } else {
            struct rb_node *u = gp->left;
            if (u && u->red) {
                z->parent->red = 0;
                u->red = 0;
                gp->red = 1;
                z = gp;
            } else {
                if (z == z->parent->left) {
                    z = z->parent;
                    rb_rot_right(root, z);
                }
                z->parent->red = 0;
                gp->red = 1;
                rb_rot_left(root, gp);
            }
        }
    }
    (*root)->red = 0;
}

static inline uint64_t rb_find(const struct rb_node *root, uint64_t key)
{
    const struct rb_node *cur = root;
    while (cur) {
        if (key == cur->key)
            return cur->val;
        cur = key < cur->key ? cur->left : cur->right;
    }
    return 0;
}

// ------------------------------------------------------------ Stage 1: B-tree
// 15 keys and 16 child indices (256-byte node = 4 cache lines). Built bottom-up
// from the sorted key array, with nodes placed in a randomized order inside the
// backing array so parent-to-child hops defeat sequential prefetching.

#define BT_KEYS 15u
#define BT_FAN 16u

struct bt_node {
    uint64_t keys[BT_KEYS];   // 120 B
    uint32_t child[BT_FAN];   //  64 B (child index, or 0 for leaves)
    uint32_t vals[BT_KEYS];   //  60 B (low 32 bits of val; upper bits deterministic)
    uint32_t count;           //   4 B
    uint32_t is_leaf;         //   4 B
    uint32_t pad;             //   4 B -> total 256 B
};

_Static_assert(sizeof(struct bt_node) == 256, "bt_node must be 256 bytes");

struct bt_tree {
    struct bt_node *nodes;
    uint32_t root;
    size_t count;
};

static uint32_t bt_build_rec(struct bt_node *nodes, size_t max_nodes,
                             const uint32_t *perm, size_t *cursor,
                             const uint64_t *sorted_keys, size_t lo, size_t hi)
{
    size_t n = hi - lo;
    if (*cursor >= max_nodes)
        bench_die("btree node pool exhausted (%zu)", max_nodes);
    uint32_t id = perm[(*cursor)++];
    struct bt_node *nd = &nodes[id];
    memset(nd, 0, sizeof *nd);

    if (n <= BT_KEYS) {
        nd->is_leaf = 1;
        nd->count = (uint32_t)n;
        for (size_t i = 0; i < n; i++) {
            nd->keys[i] = sorted_keys[lo + i];
            nd->vals[i] = (uint32_t)(sorted_keys[lo + i] ^ 0x5a5a5a5au);
        }
        return id;
    }

    // Partition [lo, hi) into 2..16 well-packed child subtrees separated by pivots.
    nd->is_leaf = 0;
    size_t fan = (n + BT_KEYS - 1) / BT_KEYS;
    if (fan < 2)
        fan = 2;
    if (fan > BT_FAN)
        fan = BT_FAN;
    size_t pivots = fan - 1;
    nd->count = (uint32_t)pivots;

    size_t pos = lo;
    size_t rem = n - pivots;
    for (size_t c = 0; c < fan; c++) {
        size_t chunk = rem / (fan - c);
        rem -= chunk;
        nd->child[c] = bt_build_rec(nodes, max_nodes, perm, cursor,
                                    sorted_keys, pos, pos + chunk);
        pos += chunk;
        if (c < pivots) {
            nd->keys[c] = sorted_keys[pos];
            nd->vals[c] = (uint32_t)(sorted_keys[pos] ^ 0x5a5a5a5au);
            pos++;
        }
    }
    return id;
}

static inline uint64_t bt_find(const struct bt_tree *t, uint64_t key)
{
    uint32_t idx = t->root;
    for (;;) {
        const struct bt_node *nd = &t->nodes[idx];
        uint32_t lo = 0, hi = nd->count;
        while (lo < hi) {
            uint32_t mid = (lo + hi) >> 1;
            if (nd->keys[mid] < key)
                lo = mid + 1;
            else
                hi = mid;
        }
        if (lo < nd->count && key == nd->keys[lo])
            return nd->vals[lo];
        if (nd->is_leaf)
            return 0;
        idx = nd->child[lo];
    }
}

// -------------------------------------------------- Stages 2 & 3: Swiss table
// 16-byte control groups (H2 tags: 0x80..0xFF for occupied, 0x00 for empty)
// plus parallel key/value slots at <= 75% load factor.

#define SWISS_EMPTY 0x00u

struct swiss_slot {
    uint64_t key;
    uint64_t val;
};

struct swiss_table {
    uint8_t *ctrl;
    struct swiss_slot *slots;
    size_t mask; // total_slots - 1, multiple of 16 minus 1
};

static struct swiss_table swiss_create(size_t nkeys)
{
    size_t cap = 32;
    while (cap * 3 < nkeys * 4)
        cap <<= 1;
    struct swiss_table st = {0};
    st.mask = cap - 1;
    if (posix_memalign((void **)&st.ctrl, 64, cap + 16) != 0)
        bench_die("posix_memalign ctrl failed");
    if (posix_memalign((void **)&st.slots, 64, cap * sizeof *st.slots) != 0)
        bench_die("posix_memalign slots failed");
    memset(st.ctrl, SWISS_EMPTY, cap + 16);
    memset(st.slots, 0, cap * sizeof *st.slots);
    return st;
}

static void swiss_destroy(struct swiss_table *st)
{
    free(st->ctrl);
    free(st->slots);
}

static void swiss_insert(struct swiss_table *st, uint64_t key, uint64_t val)
{
    uint64_t h = b18_hash(key);
    uint8_t h2 = (uint8_t)((h & 0x7fu) | 0x80u);
    size_t idx = (size_t)(h >> 7) & st->mask;
    while (st->ctrl[idx] != SWISS_EMPTY)
        idx = (idx + 1) & st->mask;
    st->ctrl[idx] = h2;
    if (idx < 16)
        st->ctrl[st->mask + 1 + idx] = h2; // mirror first 16 ctrl bytes for unaligned group load
    st->slots[idx] = (struct swiss_slot){key, val};
}

static inline uint32_t swiss_match_group(const uint8_t *ctrl, uint8_t tag)
{
#if defined(__aarch64__)
    uint8x16_t grp = vld1q_u8(ctrl);
    uint8x16_t cmp = vceqq_u8(grp, vdupq_n_u8(tag));
    static const uint8_t weights[16] = {
        1, 2, 4, 8, 16, 32, 64, 128,
        1, 2, 4, 8, 16, 32, 64, 128
    };
    uint8x16_t masked = vandq_u8(cmp, vld1q_u8(weights));
    uint8x8_t lo = vget_low_u8(masked);
    uint8x8_t hi = vget_high_u8(masked);
    return (uint32_t)vaddv_u8(lo) | ((uint32_t)vaddv_u8(hi) << 8);
#elif defined(__x86_64__)
    __m128i grp = _mm_loadu_si128((const __m128i *)ctrl);
    __m128i cmp = _mm_cmpeq_epi8(grp, _mm_set1_epi8((char)tag));
    return (uint32_t)_mm_movemask_epi8(cmp);
#else
    uint32_t mask = 0;
    for (uint32_t i = 0; i < 16; i++)
        if (ctrl[i] == tag)
            mask |= 1u << i;
    return mask;
#endif
}

static inline uint64_t swiss_find(const struct swiss_table *st, uint64_t key)
{
    uint64_t h = b18_hash(key);
    uint8_t h2 = (uint8_t)((h & 0x7fu) | 0x80u);
    size_t pos = (size_t)(h >> 7) & st->mask;
    for (;;) {
        uint32_t m = swiss_match_group(st->ctrl + pos, h2);
        while (m) {
            uint32_t bit = (uint32_t)__builtin_ctz(m);
            size_t slot = (pos + bit) & st->mask;
            if (st->slots[slot].key == key)
                return st->slots[slot].val;
            m &= m - 1;
        }
        if (swiss_match_group(st->ctrl + pos, SWISS_EMPTY))
            return 0;
        pos = (pos + 16) & st->mask;
    }
}

static uint64_t swiss_find_batch16(const struct swiss_table *st,
                                   const uint64_t *queries, size_t nq)
{
    uint64_t sum = 0;
    size_t i = 0;
    for (; i + B18_BATCH <= nq; i += B18_BATCH) {
        uint64_t keys[B18_BATCH];
        size_t pos[B18_BATCH];
        uint8_t h2[B18_BATCH];
        for (size_t b = 0; b < B18_BATCH; b++) {
            uint64_t k = queries[i + b];
            uint64_t h = b18_hash(k);
            keys[b] = k;
            h2[b] = (uint8_t)((h & 0x7fu) | 0x80u);
            pos[b] = (size_t)(h >> 7) & st->mask;
            __builtin_prefetch(st->ctrl + pos[b], 0, 1);
            __builtin_prefetch(st->slots + pos[b], 0, 1);
        }
        for (size_t b = 0; b < B18_BATCH; b++) {
            size_t p = pos[b];
            for (;;) {
                uint32_t m = swiss_match_group(st->ctrl + p, h2[b]);
                bool found = false;
                while (m) {
                    uint32_t bit = (uint32_t)__builtin_ctz(m);
                    size_t slot = (p + bit) & st->mask;
                    if (st->slots[slot].key == keys[b]) {
                        sum += st->slots[slot].val;
                        found = true;
                        break;
                    }
                    m &= m - 1;
                }
                if (found || swiss_match_group(st->ctrl + p, SWISS_EMPTY))
                    break;
                p = (p + 16) & st->mask;
            }
        }
    }
    for (; i < nq; i++)
        sum += swiss_find(st, queries[i]);
    return sum;
}

// ------------------------------------------------------------------ driver

static int cmp_u64(const void *a, const void *b)
{
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

struct b18_ctx {
    const char *variant;
    const struct rb_node *rb_root;
    const struct bt_tree *bt;
    const struct swiss_table *st;
    const uint64_t *queries;
    size_t nq;
    uint64_t last_sum;
};

static void b18_pass(void *raw, uint64_t passes)
{
    struct b18_ctx *ctx = raw;
    uint64_t sum = 0;
    for (uint64_t p = 0; p < passes; p++) {
        if (!strcmp(ctx->variant, "rb-tree")) {
            for (size_t i = 0; i < ctx->nq; i++)
                sum += rb_find(ctx->rb_root, ctx->queries[i]);
        } else if (!strcmp(ctx->variant, "btree-16")) {
            for (size_t i = 0; i < ctx->nq; i++)
                sum += bt_find(ctx->bt, ctx->queries[i]);
        } else if (!strcmp(ctx->variant, "swiss-simd")) {
            for (size_t i = 0; i < ctx->nq; i++)
                sum += swiss_find(ctx->st, ctx->queries[i]);
        } else {
            sum += swiss_find_batch16(ctx->st, ctx->queries, ctx->nq);
        }
    }
    ctx->last_sum = sum;
    bench_keep(&ctx->last_sum);
}

static struct bench_result b18_run(const struct bench_config *config,
                                   const struct bench_options *options, uint64_t seed)
{
    size_t nkeys = (size_t)config->value;
    size_t nq = options->smoke ? B18_QUERIES_SMOKE : B18_QUERIES_FULL;

    uint64_t *keys = malloc(nkeys * sizeof *keys);
    uint64_t *queries = malloc(nq * sizeof *queries);
    if (!keys || !queries)
        bench_die("out of memory for %zu keys", nkeys);

    // Deterministic unique keys in shuffled order.
    uint64_t rng = seed;
    for (size_t i = 0; i < nkeys; i++)
        keys[i] = ((uint64_t)i * 2654435761u) ^ 0x123456789abcdef0u;
    for (size_t i = nkeys - 1; i > 0; i--) {
        size_t j = bench_random(&rng) % (i + 1);
        uint64_t tmp = keys[i];
        keys[i] = keys[j];
        keys[j] = tmp;
    }

    uint64_t expected_sum = 0;
    for (size_t i = 0; i < nq; i++) {
        uint64_t k = keys[bench_random(&rng) % nkeys];
        queries[i] = k;
        expected_sum += (uint32_t)(k ^ 0x5a5a5a5au);
    }

    struct rb_node *rb_root = NULL;
    struct rb_node **rb_allocs = NULL;
    struct bt_tree bt = {0};
    struct swiss_table st = {0};

    if (!strcmp(config->variant, "rb-tree")) {
        rb_allocs = malloc(nkeys * sizeof *rb_allocs);
        if (!rb_allocs)
            bench_die("out of memory for rb_allocs");
        for (size_t i = 0; i < nkeys; i++) {
            struct rb_node *nd = malloc(sizeof *nd);
            if (!nd)
                bench_die("out of memory for rb_node");
            nd->key = keys[i];
            nd->val = (uint32_t)(keys[i] ^ 0x5a5a5a5au);
            rb_allocs[i] = nd;
            rb_insert(&rb_root, nd);
        }
    } else if (!strcmp(config->variant, "btree-16")) {
        qsort(keys, nkeys, sizeof *keys, cmp_u64);
        size_t max_nodes = (nkeys / 4) + 1024;
        bt.nodes = calloc(max_nodes, sizeof *bt.nodes);
        uint32_t *perm = malloc(max_nodes * sizeof *perm);
        if (!bt.nodes || !perm)
            bench_die("out of memory for btree");
        for (size_t i = 0; i < max_nodes; i++)
            perm[i] = (uint32_t)i;
        for (size_t i = max_nodes - 1; i > 0; i--) {
            size_t j = bench_random(&rng) % (i + 1);
            uint32_t t = perm[i]; perm[i] = perm[j]; perm[j] = t;
        }
        size_t cursor = 0;
        bt.root = bt_build_rec(bt.nodes, max_nodes, perm, &cursor, keys, 0, nkeys);
        bt.count = cursor;
        free(perm);
    } else {
        st = swiss_create(nkeys);
        for (size_t i = 0; i < nkeys; i++)
            swiss_insert(&st, keys[i], (uint32_t)(keys[i] ^ 0x5a5a5a5au));
    }

    struct b18_ctx ctx = {
        .variant = config->variant,
        .rb_root = rb_root,
        .bt = &bt,
        .st = &st,
        .queries = queries,
        .nq = nq,
    };

    // Single verification pass before timing.
    b18_pass(&ctx, 1);
    if (ctx.last_sum != expected_sum)
        bench_die("%s verification mismatch: got %" PRIu64 " expected %" PRIu64,
                  config->variant, ctx.last_sum, expected_sum);

    struct bench_sample sample = bench_measure(b18_pass, &ctx, options->smoke);
    double ns_per_lookup = sample.ns_per_pass / (double)nq;
    double mlookups_s = 1000.0 / ns_per_lookup;

    if (rb_allocs) {
        for (size_t i = 0; i < nkeys; i++)
            free(rb_allocs[i]);
        free(rb_allocs);
    }
    free(bt.nodes);
    if (st.ctrl)
        swiss_destroy(&st);
    free(queries);
    free(keys);

    return (struct bench_result){
        .metrics = {
            {"latency", "ns/lookup", ns_per_lookup},
            {"throughput", "Mlookups/s", mlookups_s},
        },
        .metric_count = 2,
        .sample = sample,
    };
}

static const struct bench_config b18_grid[] = {
    {"rb-tree",       16384},
    {"rb-tree",       65536},
    {"rb-tree",       262144},
    {"rb-tree",       1048576},
    {"rb-tree",       2097152},
    {"btree-16",      16384},
    {"btree-16",      65536},
    {"btree-16",      262144},
    {"btree-16",      1048576},
    {"btree-16",      2097152},
    {"swiss-simd",    16384},
    {"swiss-simd",    65536},
    {"swiss-simd",    262144},
    {"swiss-simd",    1048576},
    {"swiss-simd",    2097152},
    {"swiss-batch16", 16384},
    {"swiss-batch16", 65536},
    {"swiss-batch16", 262144},
    {"swiss-batch16", 1048576},
    {"swiss-batch16", 2097152},
};

int main(int argc, char **argv)
{
    static const struct bench_definition def = {
        .id = "b18-lookup-stages",
        .param = "keys",
        .value_flag = "--keys",
        .grid = b18_grid,
        .grid_count = BENCH_COUNT(b18_grid),
        .smoke_cap = 16384,
        .page_policy = BENCH_BASE_POLICY,
        .run = b18_run,
    };
    return bench_main(argc, argv, &def);
}
