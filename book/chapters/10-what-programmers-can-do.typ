#import "../memfig.typ": *

= What Programmers Can Do

A program can spend less time on memory by fetching fewer lines, by overlapping the fetches that remain, or by moving them to a moment when nothing is waiting. Choosing among the three takes a count of lines, misses, and bytes before any code changes. The first four sections work through that count for loops, records, allocations, and pages, and the last four apply it to one program each, stage by stage. Numbers attributed to Host A or to a citation were measured. All others are arithmetic on the reference models: a 4 GHz core with 75 ns DRAM and #box[60 GB/s] of memory bandwidth, and a GPU with #box[3 TB/s] of HBM behind a #box[64 GB/s] host link. The programs for the first three cases ship in `benchmarks/` and ran natively on Host A's performance cores (`n = 11` separate processes per stage); Case 4 models a discrete GPU pipeline on our reference device.

== Working-set budgets and loop tiling <sec-play-budgets>

Suppose a program finds the minimum of a 1 GiB array in one loop and its maximum in the next. By the time the second loop starts, the first elements have long been evicted, so both loops read the array from DRAM, 2 GiB in total and 35.8 ms at #box[60 GB/s]. Neither loop needs the other's result, so a single loop could compute both in 17.9 ms. When the two steps cannot share a loop body, for example because each is a library call that takes a buffer, running both over one short stretch of the array before moving to the next gives the same saving (@lst-tiled-passes). Such a stretch is called a tile.

#figure(
  mf-code(
    ```c
    // Two passes: x[] leaves cache in between
    for (size_t i = 0; i < n; i++)
        lo = x[i] < lo ? x[i] : lo;
    for (size_t i = 0; i < n; i++)
        hi = x[i] > hi ? x[i] : hi;

    // Both passes over one tile at a time
    enum { TILE = 768 };
    for (size_t t = 0; t < n; t += TILE) {
        size_t end = n - t < TILE ? n : t + TILE;
        for (size_t i = t; i < end; i++)
            lo = x[i] < lo ? x[i] : lo;
        for (size_t i = t; i < end; i++)
            hi = x[i] > hi ? x[i] : hi;
    }
    ```,
  ),
  kind: raw,
  caption: [Tiling lets the second pass find each 6 KiB stretch of `x` still in L1, so DRAM supplies the array once.],
) <lst-tiled-passes>

Not every pair of loops can be rearranged this way. A variance about the mean needs a total that exists only after the first pass has finished, so its two passes stay in order. The halving also assumes read-only passes. If a loop stores its results, the ownership reads and write-backs of @sec-write-ownership come on top of the 1 GiB and have to be counted separately.

To find how long a tile may be, follow one line from one use to the next and count the distinct lines touched in between. The count includes every array that the loop reads, the lines allocated for its stores, temporaries and the stack, and whatever a second hardware thread on the same core brings in. A line used a hundred times counts once. Three arrays of 768 doubles come to 18,432 bytes, or 288 aligned lines, which is 56.25% of a 32 KiB L1 data cache. @tab-budget repeats the count for tiles that take the same share of L2 and L3, and there the translations run out before the bytes do. The L3-sized tile spans 4,608 pages of 4 KiB, more than twice what the second-level TLB holds (@sec-tlb-reach).

#figure(
  {
    set text(size: 8.4pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (72pt, 56pt, 30pt, 38pt, 44pt),
      align: (left, right, right, right, right),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Resource], [Holds], [768], [49,152], [786,432]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [L1 data], [512 lines], [56%], [36×], [576×],
      [L2], [32,768 lines], [0.9%], [56%], [9×],
      [L3], [524,288 lines], [0.1%], [3.5%], [56%],
      [L1 data TLB], [64 pages], [9%], [4.5×], [72×],
      [Second-level TLB], [2,048 pages], [0.3%], [14%], [2.3×],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Share of each resource that three page-aligned arrays of 768, 49,152, or 786,432 doubles need in the reference model, with 4 KiB pages. Multiples mean that the tile does not fit.],
) <tab-budget>

A budget that fits shows only that the tile could stay resident. Nine lines that map to one set of an 8-way cache evict each other while 98% of the cache holds something else (@sec-vipt-strides). Because those self-conflicts shift sharply with the matrix stride, the best tile size for a blocked matrix product changes with the matrix dimension, so no fixed fraction of the cache suits every loop @lam-1991.#footnote[Lam, Rothberg, and Wolf analyzed this tile-size sensitivity in their classic cache-blocking study @lam-1991.] Take about half of the level as a first trial, then time larger and smaller tiles on the core that will run the code @bakhvalov-2024.

Leave plain copies out of the tiling. A loop that passes `memcpy` 6 KiB at a time hides from the library that 64 MiB is on the way, so the call never reaches the length at which `REP MOVSB` or streaming stores would avoid reading the destination @intel-opt. In the model, those reads stretch a 64 MiB copy from 2.24 to 3.36 ms (@sec-write-ownership). Make one call with the full length, using `memcpy` when the buffers are separate and `memmove` when they may overlap.

== Record layout: compact, split, and columnar <sec-play-layout>

The five fields of `struct quote` hold 23 bytes of data, yet each quote occupies 40 (@lst-quote-compact). A field has to start at a multiple of its own alignment, so the compiler skips 7 bytes after `live` and 6 after `venue`, then adds 4 at the end so that the next array element starts on an 8-byte boundary @sysv-abi. Eight quotes in an aligned array therefore span five cache lines. Declaring the fields from the largest alignment to the smallest gives `struct compact`, which wastes a single byte and fits the same eight records in three lines, so a full scan reads 40% less data with no change to the loop.

#figure(
  mf-code(
    ```c
    struct quote {        // offset
        uint8_t  live;    //  0, then 7 unused
        uint64_t time;    //  8
        uint16_t venue;   // 16, then 6 unused
        double   price;   // 24
        uint32_t key;     // 32, then 4 unused
    };

    struct compact {
        uint64_t time;    //  0
        double   price;   //  8
        uint32_t key;     // 16
        uint16_t venue;   // 20
        uint8_t  live;    // 22, then 1 unused
    };
    _Static_assert(sizeof(struct compact) == 24,
                   "layout changed");
    ```,
  ),
  kind: raw,
  caption: [The same five fields take 40 bytes in the first order and 24 in the second.],
) <lst-quote-compact>

A C compiler may not make this change itself, because the standard gives structure members increasing addresses in the order of their declaration @c11-n1570. Go keeps declared field order too, whereas Rust reorders fields in ordinary structs automatically unless you add `#[repr(C)]`. Separately compiled code, file formats, and foreign-function callers rely on fixed offsets, so leave a layout alone once it hits disk or a network and name every field in initializers before reordering. A static assertion catches the next field that brings padding back. On Linux, `pahole -C quote` prints each hole directly from a binary's debug information @pahole-man (@sec-layout-heap-gpu).

Reordering removes only padding, and a record can also be full of fields that the loop has no use for. In the 128-byte `struct record` of @lst-hot-cold, `price` lies on the first line while `key` and `flags` lie on the second. A scan that needs those 16 bytes loads both lines, eight for every four records. Moving the three fields into `struct hot` puts four records on one line, and scanning a million of them reads 16 MB where it used to read 128 MB. The poor placement of `key` accounts for a factor of two: with all three fields on the first line, the old scan would have read 64 MB.

#figure(
  mf-code(
    ```c
    struct record {           // 128 bytes
        double   price;       // line 0
        char     name[56];
        uint32_t key, flags;  // line 1
        char     audit[56];
    };

    struct hot {              // 16 bytes
        double   price;
        uint32_t key, flags;
    };

    struct cold {             // 112 bytes
        char name[56], audit[56];
    };
    ```,
  ),
  kind: raw,
  caption: [Splitting `record` puts the scanned fields in one array and the rest in another, both indexed by the same position.],
) <lst-hot-cold>

The cold fields keep the same index in a second array, so anything that sorts or deletes in one array has to do the same in the other. A loop that reads both still moves 128 MB and now follows two streams. The split therefore pays only while most scans leave the cold array alone.

Carried to its end, splitting gives every field an array of its own, called a structure of arrays (SoA), in contrast to the usual array of structures (AoS). @fig-record-layouts shows what a loop over prices alone receives with its first cache line: one price from `quote`, three from `compact`, four from `hot`, and eight from a column. Consecutive prices also load straight into a vector register, which the loops of @sec-restrict-mut depend on.

#figure(
  mf-canvas(240pt, 150pt)[
    // One byte is 3.75pt, so one 64-byte line spans 240pt and an 8-byte word 30pt.
    #let word(i, y, label, sub: none, neutral: false, accent: false) = mf-at(
      i * 30pt, y,
      mf-node(30pt, 21pt, text(weight: if accent { "bold" } else { "regular" }, label), sub: sub, neutral: neutral, accent: accent, font-size: 7.2pt),
    )
    #let title(y, name, used) = {
      mf-at(0pt, y, text(size: 7.6pt, name))
      mf-at(120pt, y, box(width: 120pt, align(right, text(size: 7.6pt, fill: mf-accent, used))))
    }

    #title(0pt)[*quote*, 40 bytes][8 of 64 bytes used]
    #word(0, 10pt, [live], sub: [7 pad], neutral: true)
    #word(1, 10pt, [time])
    #word(2, 10pt, [venue], sub: [6 pad], neutral: true)
    #word(3, 10pt, [price], accent: true)
    #word(4, 10pt, [key], sub: [4 pad], neutral: true)
    #word(5, 10pt, [live], sub: [7 pad], neutral: true)
    #word(6, 10pt, [time])
    #word(7, 10pt, [venue], sub: [6 pad], neutral: true)

    #title(39pt)[*compact*, 24 bytes][24 of 64 bytes used]
    #for i in range(8) {
      let k = calc.rem(i, 3)
      if k == 0 { word(i, 49pt, [time]) } else if k == 1 { word(i, 49pt, [price], accent: true) } else {
        word(i, 49pt, [others], sub: [1 pad], neutral: true)
      }
    }

    #title(78pt)[*hot*, 16 bytes][32 of 64 bytes used]
    #for i in range(8) {
      if calc.even(i) { word(i, 88pt, [price], accent: true) } else { word(i, 88pt, [key], sub: [flags]) }
    }

    #title(117pt)[*price column*, 8 bytes][64 of 64 bytes used]
    #for i in range(8) { word(i, 127pt, [price], accent: true) }
  ],
  kind: image,
  caption: [The first 64-byte line of an aligned array in four layouts, for a loop that reads only prices (accented).],
) <fig-record-layouts>

Columns lose when a random lookup wants the whole record, because each field then costs a separate line on a separate page. A compromise, the array of structures of arrays, groups eight records into a block that holds eight prices on one line and the matching eight keys and flags on the next, so vector loads still find eight prices side by side while a lookup touches two lines of one page. Let the loop that runs most often decide: fields that it reads together belong together, and fields that it skips belong elsewhere @bakhvalov-2024.

== Allocation, reuse, and arenas <sec-play-allocation>

An 8-byte graph edge takes 32 bytes when `malloc` allocates it alone. On 64-bit Linux, glibc 2.39 adds an 8-byte header, rounds the total up to a multiple of 16, and never returns a chunk smaller than 32 bytes @glibc-malloc-239. Eight edges that would share one line in an array spread over at least 256 bytes, and the program needs another 8 bytes per edge for the pointer that finds it.

The call itself is usually quick, since glibc keeps freed chunks of common sizes in a cache owned by each thread and hands the most recent one back without a lock. TCMalloc arranges its layers differently, with a front-end cache per CPU (or per thread), then a transfer cache, central free lists, and a page heap @tcmalloc-design. In both, freed memory normally stays inside the process for reuse and does not return to the operating system at once. Threads pay when one allocates a message and another frees it. The chunk then enters the second thread's cache, and both the payload's line and the allocator's own records have to cross between cores.

An arena avoids the header, the rounding, and the handoff by taking slots in order from one array that a single thread owns. In @lst-edge-arena, `reserve_edge` returns a 32-bit index, or `NO_EDGE` when the arena is full, and the caller has to test for that value before using the index. An index takes half the space of a pointer and stays valid if the array is copied to a larger one. Setting `used` to zero frees every edge at once, which is safe only after the last use of every index handed out in that round, because an old index would otherwise name a new edge without any warning.

#figure(
  mf-code(
    ```c
    #define NO_EDGE UINT32_MAX

    struct edge { uint32_t to, weight; };
    struct arena {
        struct edge *base;
        uint32_t used, cap;
    };

    uint32_t reserve_edge(struct arena *a)
    {
        return a->used < a->cap ? a->used++
                                : NO_EDGE;
    }
    ```,
  ),
  kind: raw,
  caption: [`reserve_edge` hands out the slots of one array in order and returns an index.],
) <lst-edge-arena>

Scratch space deserves the same treatment. In @lst-prepare, `prepare` fills a buffer that its caller keeps, so a worker that visits a million vertices allocates only when a vertex has more edges than any before it. The function allocates the replacement before it frees the old buffer and checks the multiplication for overflow, which leaves the buffer usable after a failed call.

#figure(
  mf-code(
    ```c
    struct idx_buf { uint32_t *idx; size_t cap; };
    bool prepare(struct idx_buf *b,
                 const struct edge *e, size_t n)
    {
        if (n > b->cap) {
            if (n > SIZE_MAX / sizeof *b->idx)
                return false;
            uint32_t *p = malloc(n * sizeof *p);
            if (!p) return false;  // b unchanged
            free(b->idx);
            b->idx = p;
            b->cap = n;
        }
        for (size_t i = 0; i < n; i++)
            b->idx[i] = e[i].to;
        return true;
    }
    ```,
  ),
  kind: raw,
  caption: [`prepare` copies the targets of `n` edges into a buffer that survives from call to call.],
) <lst-prepare>

#figure(
  {
    set text(size: 8.2pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (102pt, 36pt, 52pt, 50pt),
      align: (left, right, right, right),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Layout], [Bytes per edge], [Lines for 8 edges], [Longest load chain]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Linked list, one `malloc` per node], [32], [4 to 8], [8],
      [Pointer array, one `malloc` per edge], [40], [5 to 9], [2],
      [Index array into an arena], [12], [2 to 9], [2],
      [Contiguous array], [8], [1], [1],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Cost of visiting eight 8-byte edges with aligned arrays and glibc's 32-byte chunks. Ranges run from adjacent to scattered edges.],
) <tab-node-layouts>

The last column of @tab-node-layouts matters more than the bytes. An idiomatic heap of small linked objects throws away more than 90% of the memory bandwidth you paid for before it does any arithmetic, so flatten the hot path into arrays and indices. For cold data the calculation is short. One chain of dependent loads completes a 64-byte line every 75 ns, or #box[0.85 GB/s], which leaves 98.6% of the #box[60 GB/s] idle, and even seven chains walked side by side would leave 90.0% idle. Waste inside each line is a separate loss: a loop that needs 8 bytes of every line uses 12.5% of what does arrive. On a Host A performance core walking 256 MiB, the median rose from #box[0.56 GB/s] with one chain to #box[8.64 GB/s] with 16 and #box[15.78 GB/s] with 32 (@plt-mlp-chains). An array gives the core that overlap for free, because every address is known before the first load returns.

The claim stops holding for a graph that fits in cache, where no load waits for DRAM, and it weakens for nodes allocated in the order they are traversed, which a prefetcher can follow. Under a garbage collector the case for indices is stronger, since the collector skips an array without pointers @go-gc-guide (@sec-gc-scan).

== Choosing pages, files, and placement <sec-play-placement>

Suppose a service restarts with an empty 4 GiB heap and begins taking requests. At the 2 µs per fault assumed in @sec-folios-faults, backing that heap with 4 KiB pages costs 1,048,576 faults, or 2.1 s of kernel time. If the program does not pay it before opening its port, the first requests pay it in installments: one that touches 500 fresh pages takes 1 ms longer than the same request an hour later.

@lst-prefault moves that cost to startup, and the order of its steps matters. Set the thread's CPU affinity and NUMA policy first, because the kernel chooses a page's node when it backs the page, and changing the policy later does not by itself move pages that already exist @linux-numa. Then map the range, advise, and write. Since Linux 5.14, `MADV_POPULATE_WRITE` backs a whole range in one call and reports failure, although part of the range may be populated by the time it does @man-pages. The fallback loop therefore starts again from the beginning, which is harmless while nothing else uses the memory. Run the function on each worker for the part that the worker will use, so that first touch puts the pages on its own node (@sec-numa-cxl).

#figure(
  mf-code(
    ```c
    // Call after setting affinity and policy.
    void *map_ready(size_t len)
    {
        char *p = mmap(NULL, len,
            PROT_READ | PROT_WRITE,
            MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED)
            return NULL;
        madvise(p, len, MADV_HUGEPAGE);  // a hint
        if (madvise(p, len,
                    MADV_POPULATE_WRITE) != 0) {
            size_t page = sysconf(_SC_PAGESIZE);
            for (size_t i = 0; i < len; i += page)
                ((volatile char *)p)[i] = 0;
        }
        return p;
    }
    ```,
  ),
  kind: raw,
  caption: [Mapping, advising, and writing a heap before the first request on Linux 5.14 or later, with a fallback for older kernels.],
) <lst-prefault>

Prefaulting does not lock the pages in place. Reclaim can still swap them out, migration can move them, and a `fork` makes the next write to each page copy it, so a latency-sensitive process should watch its fault count after startup as well.

Ask for huge pages with `MADV_HUGEPAGE` only on heaps that are dense and live long. The call is a request, which the kernel honors when its policy allows and it can find contiguous memory, and on a sparse heap a single live byte can then hold 2 MiB @linux-thp. Leave the default in place elsewhere until a profile shows time going to TLB misses.

Files raise a similar choice, and @tab-file-access lists the four usual paths. The first question is whether the data stays in RAM. A mapped file needs no system call and no copy while it does, yet its throughput collapses once the kernel has to evict pages from under many threads @crotty-2022 (@sec-mmap-collapse). The second question is how many reads a thread can keep in flight. One blocking `pread` at a time completes 10,000 reads/s at 100 µs each, whereas the reference drive needs 90 outstanding to reach 900,000 (@sec-io-uring). Durability is a separate contract on every path: bytes are safe from a power failure only after `fsync` or an equivalent call succeeds @man-pages.

#figure(
  {
    set text(size: 8.4pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (104pt, 112pt, 92pt, 92pt, 104pt),
      align: (left, left, left, left, left),
      stroke: none,
      inset: (x: 4pt, y: 3.2pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Path], [Choose it for], [Reads in flight], [Who evicts], [A failed read appears as]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Buffered `pread`], [scans, appends, and modest random reads], [one per thread, plus kernel read-ahead], [kernel page cache], [a return value],
      [`mmap`], [read-mostly files that stay in RAM], [one fault per thread, plus read-ahead], [kernel, with TLB shootdowns], [`SIGBUS` at the load],
      [`O_DIRECT` with `pread`], [a program with its own cache and enough threads], [one per thread], [the program], [a return value],
      [`io_uring` with `O_DIRECT` and registered buffers], [large random workloads at high queue depth], [hundreds per thread], [the program], [a status in the completion entry],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Four ways to read a file on Linux, by residency, concurrency, and error handling. None of them makes a write durable without `fsync` or an equivalent.],
) <tab-file-access>

Affinity, first touch, and prefaulting belong in the first version of a service, because they determine where data lands and cost a few lines. Huge-page advice and registered buffers can wait for a profile, since adding either one later changes a few calls and no data.

== Case 1: a dense matrix product in five stages <sec-case-gemm>

Multiplying two 2,048 × 2,048 matrices of doubles takes 2 × 2,048#super[3], or 17.18 billion, floating-point operations. We assume a 4 GHz core that starts two 256-bit fused multiply-adds per cycle, four doubles each. That is 16 operations per cycle, or #box[64 GFLOP/s], and the arithmetic takes at least 268 ms. Memory ought not to matter. The three matrices hold 96 MiB in all, and reading all three plus writing C moves 128 MiB, or 134.2 MB, which takes 2.2 ms at #box[60 GB/s]. The five stages below move the loop toward the arithmetic limit, and `benchmarks/b16_gemm_stages.c` times each of them on your own CPU.#footnote[In `b16_gemm_stages.c`, `b16_columns` keeps a local `sum` and writes `C` once per element, whereas `b16_rows` and `b16_blocked` zero `C` first and accumulate in place so every stage computes the same product $C = A B$.]

Stage 0 is `columns` (@lst-columns-rows), which computes one output element at a time by walking down a column of B. Successive reads land on different lines, and 2,047 other lines pass before the first is wanted again, so all 2#super[33] reads miss in L1. At 64 bytes each, B alone brings 512 GiB into L1 to multiply matrices of 32 MiB. The count applies to scalar code. GCC 13.3 at #box[`-O3 -mavx2`] uses the `restrict` qualifiers to compute four output columns side by side, which cuts it toward 128 GiB. L2 or L3 may serve some of these fills, so they are not DRAM traffic, and the fills for A and C are extra.

#figure(
  mf-code(
    ```c
    enum { N = 2048 };
    typedef double (*restrict matrix)[N];
    void columns(matrix a, matrix b, matrix c)
    {
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                for (int k = 0; k < N; k++)
                    c[i][j] += a[i][k] * b[k][j];
    }

    void rows(matrix a, matrix b, matrix c)
    {
        for (int i = 0; i < N; i++)
            for (int k = 0; k < N; k++)
                for (int j = 0; j < N; j++)
                    c[i][j] += a[i][k] * b[k][j];
    }
    ```,
  ),
  kind: raw,
  caption: [Stages 0 and 1 differ only in the order of the two inner loops.],
) <lst-columns-rows>

Stage 1 swaps the two inner loops. In `rows`, B and C both advance along rows, every line of B supplies eight doubles, and the fills for B drop to 64 GiB. The remaining cost is lost reuse: each output row reads all 32 MiB of B, which has left L1 by the time the next output row begins.

Stage 2 restores the reuse by working on tiles of 32 × 32 doubles, 8 KiB each (@lst-blocked). Three tiles take 24 KiB, less than a 32 KiB L1, and one tile of B serves 32 output rows before the loop drops it. On paper, the fills for B fall to #box[64#super[3] × 8 KiB], or 2 GiB.

The hardware does not deliver that number. Rows of 2,048 doubles start 256 lines apart, and 256 is a multiple of the 64 sets, so all 32 rows of a tile begin in the same set. The 128 lines of the tile then compete for four sets, 32 lines for 8 ways. With least-recently-used replacement, every line of B's tile is gone before the next output row asks for it, and the fills climb back to the 64 GiB of `rows`. The larger L1 on Host A's performance cores offers no escape, because 256 lines is also a multiple of its 256 sets (@sec-vipt-strides).

#figure(
  mf-code(
    ```c
    enum { T = 32, PAD = 32 };
    typedef double padded_row[N + PAD];

    void blocked(padded_row *restrict a,
                 padded_row *restrict b,
                 padded_row *restrict c)
    {
      for (int ii = 0; ii < N; ii += T)
       for (int kk = 0; kk < N; kk += T)
        for (int jj = 0; jj < N; jj += T)
          for (int i = ii; i < ii + T; i++)
            for (int k = kk; k < kk + T; k++) {
              double x = a[i][k];
              for (int j = jj; j < jj + T; j++)
                c[i][j] += x * b[k][j];
            }
    }
    ```,
  ),
  kind: raw,
  caption: [Stages 2 and 3 run the same loops over 32 × 32 tiles. `PAD` is 0 in Stage 2 and 32 in Stage 3.],
) <lst-blocked>

Stage 3 adds 32 unused doubles to each row, which makes the stride 260 lines. Each row now starts four sets after the previous one, so the 32 rows of a tile start in 16 different sets, and their four-line segments put exactly two lines in each of the 64 sets. Three tiles need at most six of the eight ways. The padding costs 512 KiB per matrix, 1.6% of its size, and it makes the 2 GiB prediction hold for B. A simpler loop on Host A shows how much such conflicts can cost: summing a 2,048 × 2,048 matrix by columns fell from 2.87 to 1.00 ns per access with 64 bytes of padding per row, and to 0.93 ns with 256 bytes.

The padded loop still loads and stores C at every step, and each row of a tile lies on its own 4 KiB page. Three tiles touch 96 pages, more than the 64 entries of the model's L1 data TLB. Goto and van de Geijn treated the sizes for cache and for registers as separate decisions, and BLIS built its library around the same separation @goto-2008 @blis-2015. A #box[32 × 32] tile of C holds 1,024 doubles, whereas the sixteen AVX2 registers hold 64. Stage 4 therefore keeps a much smaller tile of C in registers, 4 × 4 in our program, and feeds it from a 64 × 256 block of A and a 256 × 256 block of B that it has first copied into contiguous panels (@fig-three-tiles).

#figure(
  mf-canvas(240pt, 134pt)[
    #let matrix(x, name) = {
      mf-at(x, 0pt, box(width: 56pt, align(center, text(size: 8pt, weight: "bold", name))))
      mf-at(x, 11pt, rect(width: 56pt, height: 48pt, fill: mf-bg-white, stroke: mf-stroke-w + mf-stroke))
    }
    #let tile(x, y, w, h) = mf-at(x, y, rect(width: w, height: h, fill: mf-bg-neutral, stroke: mf-stroke-w + mf-stroke))
    #let note(x, y, w, body, ink: mf-muted) = mf-at(x, y, box(width: w, align(center, text(size: 6.8pt, fill: ink, body))))

    #matrix(4pt, [A])
    #matrix(92pt, [B])
    #matrix(180pt, [C])

    // Blocks taken from A and B
    #tile(14pt, 29pt, 36pt, 14pt)
    #note(14pt, 32.5pt, 36pt, [64 × 256])
    #tile(102pt, 19pt, 36pt, 32pt)
    #note(102pt, 31.5pt, 36pt, [256 × 256])

    // The register tile's position in C
    #tile(190pt, 29pt, 36pt, 14pt)
    #mf-at(205pt, 33pt, rect(width: 6pt, height: 6pt, fill: mf-accent-fill, stroke: 0.9pt + mf-accent))

    // Packing
    #mf-ortho(32pt, 59pt, 32pt, 84pt)
    #mf-ortho(120pt, 59pt, 120pt, 84pt)
    #mf-at(35pt, 67pt, text(size: 6.8pt, fill: mf-muted)[pack])
    #mf-at(123pt, 67pt, text(size: 6.8pt, fill: mf-muted)[pack])

    // Packed panels and the register tile
    #mf-at(0pt, 84pt, mf-node(68pt, 24pt, [A panel], sub: [4 rows, 8 KiB], neutral: true))
    #mf-at(86pt, 84pt, mf-node(68pt, 24pt, [B panel], sub: [4 columns, 8 KiB], neutral: true))
    #mf-at(176pt, 84pt, mf-node(64pt, 24pt, [4 × 4 of C], sub: [in registers], accent: true))
    #mf-ortho(154pt, 96pt, 176pt, 96pt)
    #mf-ortho(34pt, 108pt, 34pt, 122pt, arrow: false)
    #mf-ortho(34pt, 122pt, 208pt, 108pt)
    #mf-at(44pt, 125pt, box(width: 154pt, align(center, text(size: 6.8pt, fill: mf-muted)[256 steps of k between loading and storing C])))

    #mf-ortho(208pt, 84pt, 208pt, 39pt, accent: true, arrow: "both")
  ],
  kind: image,
  caption: [Stage 4 packs blocks of A and B into contiguous panels and keeps a 4 × 4 tile of C (accented) in registers for 256 steps.],
) <fig-three-tiles>

Packing copies elements into the order in which the kernel will read them, so a panel has no stride. An 8 KiB panel fills each of the 64 sets evenly and spans two or three pages. The copy pays for itself through reuse: B is packed once, 32 MiB in all, and its panels then pass through L1 32 times, about 1 GiB of fills. A's packed block is larger than L1 and streams from L2.

#figure(
  mf-code(
    ```asm
    ; Apple clang 21.0.0 -O3 (arm64)
    LBB3_28:
      ldp     q16, q17, [x16], #32   ; B panel
      ldp     q18, q19, [x11], #32   ; A panel
      fmla.2d v0, v16, v18[0]        ; row 0
      fmla.2d v1, v17, v18[0]
      fmla.2d v2, v16, v18[1]        ; row 1
      fmla.2d v3, v17, v18[1]
      fmla.2d v6, v16, v19[0]        ; row 2
      fmla.2d v7, v17, v19[0]
      fmla.2d v4, v16, v19[1]        ; row 3
      fmla.2d v5, v17, v19[1]
      subs    x14, x14, #1
      b.ne    LBB3_28
    ```,
  ),
  kind: raw,
  caption: [The inner loop of `b16_microkernel_4x4`, compiled natively on Host A, never touches C in memory.],
) <lst-microkernel-asm>

In @lst-microkernel-asm, two `ldp` instructions load four doubles from each panel, and eight `fmla` instructions update the 4 × 4 tile in `v0` through `v7`. That is 32 floating-point operations per step, and C moves between memory and registers only before and after the loop. The register tile has a budget of its own, set by Little's Law. If a multiply-add takes four cycles and two can start in each, eight have to be in flight on independent registers. On ARM64 NEON, the 4 × 4 tile spans eight 128-bit registers, whereas on x86-64 AVX2 it occupies only four 256-bit registers and would reach half of #box[64 GFLOP/s] at best without a wider tile.

#figure(
  {
    let rows = csv("../../artifacts/host_a/b16-gemm-stages.summary.csv").slice(1)
    let val(v, m) = {
      let hit = rows.find(r => r.at(3) == v and r.at(6) == m)
      float(hit.at(9))
    }
    let fmt-gemm(v) = {
      let ms = calc.round(val(v, "time_ms"))
      let gf = calc.round(val(v, "throughput"), digits: 2)
      [#str(ms) ms \ (#str(gf) GFLOP/s)]
    }
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.40em)
    table(
      columns: (94pt, 96pt, 92pt, 122pt, 100pt),
      align: (left, left, right, left, left),
      stroke: none,
      inset: (x: 3.5pt, y: 3.0pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Stage], [Model L1 fills (B)], [Host A P-core], [What limits it], [Next stage change]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [0. `columns`], [512 GiB (scalar)], fmt-gemm("columns"), [one double used per line fetched], [swap inner loops],
      [1. `rows`], [64 GiB], fmt-gemm("rows"), [B leaves L1 between output rows], [32 × 32 tiles],
      [2. `blocked`, plain], [2 GiB by size; 64 GiB with conflicts], fmt-gemm("blocked"), [32 lines compete for 8 ways], [pad rows by 32 doubles],
      [3. `blocked`, padded], [2 GiB], fmt-gemm("padded"), [C loaded and stored per tile; 96 pages], [pack panels, register-tile C],
      [4. Packed 4 × 4], [about 1 GiB], fmt-gemm("packed-simd"), [FMA latency and issue width], [compare with BLAS],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Model L1 fills for operand B and live Host A P-core medians (`n = 11`, `benchmarks/b16_gemm_stages.c`) for a 2,048 × 2,048 double product.],
) <tab-gemm-stages>

Stage 1 does what the model promised on Host A (@tab-gemm-stages). Swapping the two inner loops cuts median runtime 14.9 times, from 17,140 ms at #box[1.00 GFLOP/s] down to 1,151 ms at #box[14.93 GFLOP/s].

At Stage 2, paper and machine part company (@tab-gemm-stages). Turning on unpadded 32 × 32 tiles makes the code 1.60 times slower on Host A, at 1,845 ms. Padding each row by 32 doubles wins back a factor of 1.43, to 1,292 ms, matching the conflict predicted for the 256 sets of Host A's 128 KiB L1 data cache. Yet the padded loop still trails plain `rows` by 12%. Host A's 16 MiB L2 cannot explain that gap on its own because B is 32 MiB, and `rows` reloads and stores `C` on every pass as well. Our leading suspect is inner-loop length: `rows` streams 2,048 contiguous doubles per sweep, whereas tiled `padded` stops and restarts every 32 doubles, adding loop overhead and breaking long hardware-prefetch runs. We did not isolate that factor with hardware counters.

Stage 4 settles the matter in `b16-gemm-stages` (@tab-gemm-stages). Packing panels and holding a 4 × 4 tile of `C` in NEON registers drops Host A runtime to 609 ms and #box[28.21 GFLOP/s], 28.1 times faster than Stage 0 and 1.89 times faster than Stage 1.#footnote[Measured across 11 separate P-core processes per stage on Host A at 3.79–4.07 GHz (`artifacts/host_a/b16-gemm-stages.summary.csv`); Stage 0 (`columns`) has wider spread (`16,950–18,681 ms` IQR) because `b16` runs no separate warmup pass on the 17-second baseline.] Had we stopped at Stage 2, we would have shipped a slowdown with an excellent explanation.

Before shipping a kernel of your own, time it against OpenBLAS, BLIS, or Apple's Accelerate. Their kernels are tuned per processor, so a library that solves your problem is almost always the better choice. The stages in @tab-gemm-stages remain useful for the loops that no library covers, where a wrong loop order or a power-of-two stride costs just as much.

== Case 2: from a mutex to a single-producer ring <sec-case-spsc>

The one-slot channel of @sec-acquire-release passes a `double` in a `struct slot_msg`, next to a flag that says whether the slot is full. To let a producer run ahead of its consumer, make an array of such slots and guard it with a mutex. That is Stage 0, and every message then costs two lock operations on each side. The lock's line, the positions, and the slot all travel between the cores, and a thread that finds the lock taken may go to sleep in the kernel.

With one producer and one consumer, the lock is unnecessary. In Stage 1, only the producer advances `head` and only the consumer advances `tail`. Both are 64-bit counters that never decrease, so `head - tail` is the number of waiting messages, the low bits select a slot, and the flag in each slot can go. The producer writes the payload and then stores `head` with release ordering, which pairs with the consumer's acquire load, and `tail` carries the same guarantee back @c11-n1570. Portable code should also check `atomic_is_lock_free` on the counter type, because C11 lets an implementation build an atomic out of a hidden lock.

If the two counters are neighbors in memory, the lock is gone and the contention is still there. Each push writes `head` on the line where each pop writes `tail`. When the two sides alternate, that line crosses between the cores twice per message, and at the model's 80 to 280 cycles per crossing the ring is limited to between 7 and 25 million messages per second, however small the payload.

Stage 2 gives each counter its own 128-byte block. On Host A, two threads incrementing separate counters ran 3.7 times as fast once the spacing grew from 32 to 64 bytes, and four threads with counters 128 bytes apart completed 12.5 times as many increments as four threads sharing one (@sec-false-sharing). We use 128 bytes because Apple's L2 and fabric keep lines of that size coherent and because x86-64 prefetchers fetch 64-byte lines in pairs. Padding removes only the accidental sharing, though. Every push still reads `tail` to check for space, every pop still reads `head`, and each of those reads pulls over a line that the other core has just written.

Both counters have to be shared for the ring to work, so how can reading them less often be correct? The answer is that they only increase. An old copy of `tail` can make the ring look fuller than it is but never emptier, so a producer that sees space in the old copy really has it. In the same way, an old copy of `head` can only understate how many messages are ready. Lee, Bu, and Chandranmenon's MCRingBuffer uses this property @lee-mcring-2009, and Stage 3 follows it: each side keeps a private copy of the other's counter and reloads the shared one only when the copy says that the ring is full or empty (@lst-spsc-ring, @lst-spsc-push, @lst-spsc-pop). The acquire load now happens only on a refresh, and it still covers every slot that the refreshed copy admits.

#figure(
  mf-code(
    ```c
    enum { CAP = 4096, MASK = CAP - 1 };

    struct ring {
        _Alignas(128) _Atomic uint64_t head;
        uint64_t cached_tail;  // producer only
        _Alignas(128) _Atomic uint64_t tail;
        uint64_t cached_head;  // consumer only
        _Alignas(128) double sum[CAP];
    };
    ```,
  ),
  kind: raw,
  caption: [The Stage 3 ring keeps each private copy in the block of the thread that owns it.],
) <lst-spsc-ring>

#figure(
  mf-code(
    ```c
    bool offer(struct ring *r, double sum)
    {
        uint64_t h = atomic_load_explicit(
            &r->head, memory_order_relaxed);
        if (h - r->cached_tail == CAP) {
            r->cached_tail = atomic_load_explicit(
                &r->tail, memory_order_acquire);
            if (h - r->cached_tail == CAP)
                return false;  // really full
        }
        r->sum[h & MASK] = sum;
        atomic_store_explicit(&r->head,
            h + 1, memory_order_release);
        return true;
    }
    ```,
  ),
  kind: raw,
  caption: [`offer` grown into a ring push that reads the consumer's counter only when its private copy shows no space.],
) <lst-spsc-push>

#figure(
  mf-code(
    ```c
    bool take(struct ring *r, double *out)
    {
        uint64_t t = atomic_load_explicit(
            &r->tail, memory_order_relaxed);
        if (t == r->cached_head) {
            r->cached_head = atomic_load_explicit(
                &r->head, memory_order_acquire);
            if (t == r->cached_head)
                return false;  // really empty
        }
        *out = r->sum[t & MASK];
        atomic_store_explicit(&r->tail,
            t + 1, memory_order_release);
        return true;
    }
    ```,
  ),
  kind: raw,
  caption: [`take` mirrors `offer` and reads the producer's counter only when its private copy shows nothing ready.],
) <lst-spsc-pop>

The position of the private copies matters as much as their existence. `cached_tail` sits beside `head`, in a block that the producer writes anyway (@fig-spsc-ring). Beside `tail` it would undo Stage 2, because every push would again read a line that the consumer writes on every pop.

#figure(
  mf-canvas(240pt, 132pt)[
    #let side(x, title) = {
      mf-at(x, 0pt, box(width: 84pt, align(center, text(size: 7.8pt, weight: "bold", title))))
      mf-at(x, 11pt, rect(width: 84pt, height: 54pt, fill: mf-bg-white, stroke: mf-stroke-w + mf-stroke))
    }
    #let cell(x, y, name, sub, neutral: false) = mf-at(x + 5pt, y, mf-node(
      74pt, 20pt, text(font: mf-mono, size: 6.6pt, name), sub: sub, neutral: neutral, font-size: 7.6pt,
    ))
    #let gap(y, body) = mf-at(84pt, y, box(width: 72pt, align(center, text(size: 6.8pt, fill: mf-accent, body))))

    // The consumer sits on the left because it reads the oldest slots.
    #side(0pt, [Consumer block, 128 B])
    #side(156pt, [Producer block, 128 B])
    #cell(0pt, 15pt, "cached_head", [private], neutral: true)
    #cell(0pt, 41pt, "tail", [atomic])
    #cell(156pt, 15pt, "head", [atomic])
    #cell(156pt, 41pt, "cached_tail", [private], neutral: true)

    // Cross-core refreshes
    #mf-ortho(161pt, 25pt, 79pt, 25pt, accent: true)
    #mf-ortho(79pt, 51pt, 161pt, 51pt, accent: true)
    #gap(15pt)[only if empty]
    #gap(41pt)[only if full]

    // Ring slots: 2 to 5 are ready
    #for i in range(8) {
      let ready = i >= 2 and i <= 5
      mf-at(i * 30pt, 92pt, mf-node(30pt, 18pt, text(weight: "regular", if ready { [ready] } else { [free] }), neutral: ready, font-size: 7.2pt))
    }
    #mf-ortho(75pt, 92pt, 75pt, 65pt)
    #mf-ortho(195pt, 65pt, 195pt, 92pt)
    #mf-at(29pt, 74pt, box(width: 43pt, align(right, text(size: 6.8pt, fill: mf-muted)[take])))
    #mf-at(198pt, 74pt, text(size: 6.8pt, fill: mf-muted)[offer])
    #mf-at(60pt, 112pt, box(width: 30pt, align(center, text(size: 6.8pt)[tail])))
    #mf-at(180pt, 112pt, box(width: 30pt, align(center, text(size: 6.8pt)[head])))
    #mf-at(0pt, 123pt, box(width: 240pt, align(center, text(size: 6.8pt, fill: mf-muted)[Eight of the 4,096 slots. Positions increase to the right.])))
  ],
  kind: image,
  caption: [The Stage 3 ring. A counter's line crosses between the cores (accented) only when a private copy shows an empty or full ring.],
) <fig-spsc-ring>

How often the refresh happens depends on the traffic. One reload can reveal up to 4,096 free slots, but a consumer that keeps catching up finds the ring empty and reloads for nearly every message, and Stage 3 then behaves like Stage 2.

Stage 4 publishes in batches. The producer writes _b_ messages before it stores `head`, and the consumer reads up to _b_ before it stores `tail`, so each message costs 1/_b_ of a release store on either side. The delay grows in exchange. At a million messages per second, the first message of a batch of 64 waits 63 µs for the other 63, and a producer that goes idle or shuts down has to flush a partial batch, an edge case that continuous-stream benchmarks set aside. Combining cached indices with batching lifted ring throughput by 4.9 times between cores sharing an L2 cache and 2.5 times across separate L2 caches over a plain unbatched ring @lee-mcring-2009.#footnote[Measured by Lee, Bu, and Chandranmenon on a 2.66 GHz Xeon 5355 with a 2,000-slot MCRingBuffer, 64-byte messages, and batches of 50 @lee-mcring-2009.]

FastForward removes the shared counters altogether @giacomoni-ff-2008. It marks a vacant slot in the payload itself, much as the flag in `slot_msg` did, and keeps the two threads some distance apart in the ring so that they do not work on the same line. McKenney's per-thread counters make the same trade as Stage 4, giving up an exact shared value at every instant in return for fewer transfers @mckenney-perfbook.

#figure(
  {
    let rows = csv("../../artifacts/host_a/b17-spsc-stages.summary.csv").slice(1)
    let val(v, m) = {
      let hit = rows.find(r => r.at(3) == v and r.at(6) == m)
      float(hit.at(9))
    }
    let fmt-spsc(v) = {
      let mps = calc.round(val(v, "throughput"), digits: 1)
      let ns = calc.round(val(v, "latency"), digits: 2)
      [#str(mps) Mmsg/s \ (#str(ns) ns/msg)]
    }
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.40em)
    table(
      columns: (88pt, 40pt, 46pt, 78pt, 102pt, 150pt),
      align: (left, right, right, right, right, left),
      stroke: none,
      inset: (x, y) => (left: if x == 5 { 10pt } else { 3.5pt }, right: 3.5pt, y: 3.0pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Stage], [Locks], [Rel. stores], [Peer reads], [Host A P-core], [What limits it]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [0. Mutex], [4], [0], [2, locked], fmt-spsc("mutex"), [suspected unfair-lock bursts; sleeps on stall],
      [1. Adjacent], [0], [2], [2], fmt-spsc("shared-line"), [one line that both sides write],
      [2. 128 B pad], [0], [2], [2], fmt-spsc("padded-128"), [per-item release and peer read],
      [3. Shadow copy], [0], [2], [2/4,096 to 2], fmt-spsc("cached-cursor"), [refreshes when nearly full or empty],
      [4. Batch 64], [0], [2/64], [2/64 or less], fmt-spsc("batched-64"), [payload lines and batch delay],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Model synchronization counts per message and live Host A P-core medians (`n = 11`, `benchmarks/b17_spsc_stages.c`, 4,096-slot ring of 8-byte items; 2M messages for `mutex`, 16M for lock-free stages; `ns/msg` is inverse throughput).],
) <tab-spsc-stages>

The mutex won. On Host A, the plain `pthread_mutex_t` ring moved 59.4 million messages per second, while all three unbatched lock-free rings in Stages 1 through 3 managed only 24.4 to 28.7 million (@tab-spsc-stages). Dividing elapsed time by message count gives an inverse throughput of 16.8 ns per item for the mutex against 40.9 down to 34.8 ns for the unbatched lock-free variants. Removing the lock made the queue more than twice as slow.

Our leading hypothesis is accidental batching under macOS's unfair `pthread_mutex_t`. Once the producer unlocks and loops straight back, the same core can reacquire the hot lock line in L1 and fill a burst of slots before the consumer takes a turn, amortizing cross-core transfers without asking for batching. Recording consecutive producer and consumer run lengths would test that hypothesis; our timing sweep does not. Unbatched lock-free Stages 1 through 3 instead issue a release store (`stlr`) on every 8-byte message, and when the consumer stays caught up, Stage 3 still refreshes across cores frequently.

Stage 4 makes batching explicit, publishing 64 items per release store. Throughput jumps to 1,539 million messages per second, or 0.65 ns per message in inverse throughput, beating the mutex by 25.9 times and naive lock-free by 63 times.#footnote[Measured across 11 P-core processes per stage on Host A (`artifacts/host_a/b17-spsc-stages.summary.csv`, `batched-64` IQR `1,424–1,640 Mmsg/s`); 16M batched messages complete in 8–12 ms with 5.8% odd/even run spread, so read the headline rate alongside its quartile range.] On Linux, `perf c2c` shows which line the cores are fighting over (@sec-which-line); its counts are samples of loads that hit a modified line in another cache, ranking the lines without recording every transfer.

== Case 3: a lookup from tree to flat table <sec-case-lookups>

A red-black tree of a million 64-bit keys is about 20 levels deep, and deeper when it is poorly balanced. Each level loads a node whose address came from the level above, so if every node comes from DRAM, finding 8 bytes takes #box[20 × 75 ns], or 1,500 ns. That is Stage 0 at its worst. With 64 bytes per node, the top 15 levels fit in the model's 2 MiB L2, and the top 19 would fit in its 32 MiB L3 if the tree had that cache to itself. A benchmark that does nothing but lookups therefore reports far less than 1,500 ns, whereas a service whose other work keeps evicting the tree moves toward it.

Stage 1 puts more keys behind each miss. In our benchmark's 256-byte B-tree node, 15 keys of 8 bytes (120 bytes), 16 child indices of 32 bits (64 bytes), 15 32-bit values (60 bytes), and 12 bytes of header and padding fill four cache lines exactly; full 64-bit child pointers would push the same node past 256 bytes. Five completely full levels hold 16#super[5] − 1 = 1,048,575 keys, so a lookup across a million keys takes five dependent steps, or about 375 ns when the four adjacent lines of each node arrive together. Bayer and McCreight guarantee only that non-root nodes stay at least half full @bayer-1972. At that minimum of seven keys and eight children per non-root node, a million keys can reach seven levels, though not eight, since an eighth requires at least 4,194,303 keys.

A sorted array that never changes can do without nodes. The Eytzinger layout stores the implicit binary tree level by level, so the children of element _i_ sit at $2 i$ and $2 i + 1$, and its eight descendants three levels down are neighbors that fit one line. One prefetch then covers every path that the next three comparisons can take @khuong-morin-2017 @slotin-hpc.

Stage 2 gives up order. A Swiss table keeps one control byte per slot in an array separate from the slots, and splits a 64-bit hash into 57 bits that choose where to start and a 7-bit tag stored in the control byte @abseil-swiss. One vector comparison checks the tags of a whole group (@fig-swiss-group, @lst-group-probe). A match only nominates a slot, because unrelated keys share a 7-bit tag one time in 128, so the lookup still compares the full key. An empty byte in the group ends an unsuccessful search, and a deleted slot may leave a special marker behind so that searches passing through it continue. Otherwise the search moves on to further groups in triangular steps, and the table grows at a load of about 7/8 to keep such searches short. The group width depends on the build: release 20250127.1 of Abseil compares 16 bytes with SSE2 and 8 bytes on ARM64 and in portable code @abseil-raw-2025.

#figure(
  mf-canvas(240pt, 112pt)[
    #let tags = ([1c], [73], [E], [05], [6b], [2a], [40], [E], [19], [7e], [33], [D], [58], [E], [0f], [61])
    #let hit = 5
    #let small(x, y, w, body, ink: mf-muted, side: center) = mf-at(x, y, box(width: w, align(side, text(size: 6.8pt, fill: ink, body))))

    #small(0pt, 0pt, 240pt, side: left)[Control bytes of one group (E is empty, D is deleted)]
    #for (i, t) in tags.enumerate() {
      mf-at(i * 15pt, 11pt, mf-node(15pt, 17pt, text(font: mf-mono, size: 6.6pt, weight: "regular", t), neutral: i != hit, accent: i == hit))
    }

    #small(0pt, 35pt, 240pt, side: left)[Result of comparing all 16 with the tag `2a`]
    #for i in range(16) {
      mf-at(i * 15pt, 46pt, mf-node(15pt, 17pt, text(font: mf-mono, size: 6.6pt, weight: "regular", if i == hit { [1] } else { [0] }), accent: i == hit))
    }

    #mf-ortho(82.5pt, 63pt, 82.5pt, 84pt, accent: true)
    #mf-at(37.5pt, 84pt, mf-node(90pt, 24pt, [Slot 5], sub: [compare the full key], accent: true))
    #mf-at(138pt, 87pt, box(width: 102pt, text(size: 6.8pt, fill: mf-muted)[The other 15 slots \ are never loaded.]))
  ],
  kind: image,
  caption: [One vector comparison of 16 control bytes finds the only slot whose tag matches (accented), and the lookup loads that slot alone.],
) <fig-swiss-group>

A successful lookup usually touches one control line and one slot line, about 150 ns when both are cold. A pointer-based red-black tree such as `std::map` is therefore the wrong default container. Use a flat hash table for lookups and a B-tree when you need order. Each step gives something up (@tab-lookup-stages). A flat table has no sorted order, and growing it moves every element, which invalidates pointers and iterators, whereas a B-tree keeps the order but moves keys when a node splits. The node-based tree remains the right choice when other code holds references or iterators that have to survive inserts.

Stage 3 leaves the table as it is and changes its interface. The two misses of one lookup are still serial, but nothing ties one lookup to the next, so a function that receives 16 keys can overlap their misses, the memory-level parallelism that Chou, Fahs, and Abraham describe @chou-mlp-2004. In @lst-batch-lookup, one loop hashes every key and requests its control line, a second matches the tags and requests the candidate slots, and a third compares keys. If each phase overlaps perfectly, two 75 ns phases serve 16 lookups, or 9.4 ns each. No single lookup finishes in less than 150 ns, so batching raises throughput and leaves latency where it was. Host A supports the premise: 16 random chains delivered 15.4 times the bandwidth of one, and 32 chains 28.1 times (@sec-littles-law).

#figure(
  mf-code(
    ```c
    // Bit i is set when ctrl[i] == tag (SSE2)
    static uint32_t match(const uint8_t *ctrl,
                          uint8_t tag)
    {
        __m128i g = _mm_loadu_si128(
            (const __m128i *)ctrl);
        __m128i t = _mm_set1_epi8((char)tag);
        return (uint32_t)_mm_movemask_epi8(
            _mm_cmpeq_epi8(g, t));
    }
    ```,
  ),
  kind: raw,
  caption: [One SSE2 comparison produces a 16-bit mask of the slots whose tag matches.],
) <lst-group-probe>

#figure(
  mf-code(
    ```c
    // batch16: three loops over 16 keys
    for (int i = 0; i < 16; i++) {
        h[i] = hash(key[i]);
        pos[i] = (h[i] >> 7) & mask;
        __builtin_prefetch(ctrl + pos[i]);
    }
    for (int i = 0; i < 16; i++) {
        m[i] = match(ctrl + pos[i], TAG(h[i]));
        if (m[i])
            __builtin_prefetch(slots + ((pos[i] +
                __builtin_ctz(m[i])) & mask));
    }
    for (int i = 0; i < 16; i++)
        out[i] = finish(key[i], pos[i], m[i]);
    ```,
  ),
  kind: raw,
  caption: [A batch of 16 lookups in three phases. `finish` compares keys and handles the rare second candidate or second group.],
) <lst-batch-lookup>

The program in `benchmarks/b18_lookup_stages.c` uses a compact linear-probing Swiss-style table (advancing by 16-slot groups rather than Abseil's triangular probe sequence) and a two-wave batch that prefetches each control line and first slot line together, saving a phase at the cost of a wasted slot prefetch whenever the matching key sits later in the group. NEON has no counterpart to `_mm_movemask_epi8`, so the ARM64 version in the same file builds its 16-bit mask with `vaddv_u8` over weighted comparison lanes.

The same lookahead works inside a single loop. `gather` sums `x[idx[i]]`, and a prefetch of `x[idx[i + d]]` starts the miss _d_ iterations early. With 300 cycles per miss and 12 cycles of work per element, 25 is a reasonable first value for _d_. A shorter distance delivers the line late, a longer one lets it be evicted before use, and the hint has to stop _d_ elements before the end of `idx` or it reads past the array. A core already overlaps the loads that its reorder window can see, so measure the loop without hints before keeping them.

#figure(
  {
    let rows = csv("../../artifacts/host_a/b18-lookup-stages.summary.csv").slice(1)
    let lat(v, k) = {
      let hit = rows.find(r => r.at(3) == v and r.at(5) == str(k) and r.at(6) == "latency")
      calc.round(float(hit.at(9)), digits: 2)
    }
    let fmt-lat(v) = [#str(lat(v, 1048576)) / #str(lat(v, 2097152)) ns]
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.40em)
    table(
      columns: (88pt, 58pt, 74pt, 106pt, 88pt, 90pt),
      align: (left, right, right, right, left, left),
      stroke: none,
      inset: (x, y) => (left: if x == 4 { 10pt } else { 3.5pt }, right: 3.5pt, y: 3.0pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Stage], [Model misses], [Model cold time], [Host A inv. throughput \ (1M / 2M keys)], [What it keeps], [What it gives up]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [0. Red-black tree], [20], [1,500 ns], fmt-lat("rb-tree"), [order, stable nodes], [one key per miss],
      [1. B-tree, 15 keys], [5 to 7], [375–525 ns], fmt-lat("btree-16"), [order, range scans], [stable addresses],
      [2. Swiss table], [2], [150 ns], fmt-lat("swiss-simd"), [exact lookups], [order, stability],
      [3. Batch of 16], [32 in 2 waves], [9.4 ns avg], fmt-lat("swiss-batch16"), [same table], [one-key interface],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Cold-DRAM model cost (1M keys, 75 ns per miss) alongside live Host A P-core inverse throughput medians (`ns/lookup`, `n = 11`, `benchmarks/b18_lookup_stages.c`). Warm caches shrink tree penalties until the structure spills past Host A's 16 MiB L2.],
) <tab-lookup-stages>

Read the Host A column in @tab-lookup-stages as inverse throughput, or elapsed time divided by lookup count. Because the benchmark reads independent keys from an array, the core can overlap one lookup with the next, so no single cold lookup finishes in 9 ns.

At one million keys on Host A (@tab-lookup-stages), the B-tree takes 60.7 ns, 2.35 times faster than the red-black tree at 142.7 ns. At two million keys it climbs to 179.8 ns and almost loses its lead over the red-black tree at 191.3 ns. Doubling the key count did more than double the tree. Because five full levels of a 15-key, 16-child B-tree hold 1,048,575 keys, our top-down builder packs nodes to an average of 15.0 keys at one million keys, totaling 17.1 MiB that barely straddles Host A's 16 MiB L2, then spills into a sixth level averaging 7.9 keys per node at two million keys and 65.1 MiB, four times the L2.

The flat Swiss table runs in 9.05 ns at one million keys and 11.36 ns at two million on Host A, 16.8 times faster than the red-black tree (@tab-lookup-stages). Software-prefetch batching (`swiss-batch16`) ought to push further, yet it loses by 6.6% at both larger sizes: 9.65 against 9.05 ns, and 12.12 against 11.36 ns. The leading suspect is that M3 Pro's wide out-of-order window already overlaps misses across adjacent array queries, leaving the prefetch instructions and stack-array bookkeeping as pure overhead.#footnote[Across 16K, 65K, and 262K keys inside L2, `swiss-batch16` edged ahead (`1.97`, `2.48`, `2.93 ns`) of `swiss-simd` (`2.14`, `2.62`, `3.13 ns`), while `btree-16` dipped from `39.6 ns` at 16K keys to `25.0 ns` at 65K, possibly because full 15-key nodes made its inner binary-search branches more regular (`artifacts/host_a/b18-lookup-stages.summary.csv`).]

== Case 4: a GPU pipeline that never waits twice <sec-case-gpu-pipeline>

A pipeline sends batches of 64 million 4-byte floats, 256 MB each, to a GPU, where one kernel scales every value and a second clips it to a limit. The results stay on the device. In the reference model, a batch takes 4.00 ms to cross the link. The two kernels read and write 1.024 GB of HBM between them, including a temporary array that only they use, and need 341 µs. Run one after another, that is Stage 0: 4.341 ms per batch.

The kernels are the part a programmer can see, so merging them is a tempting first step. In a fused kernel the scaled value stays in a register until it is clipped, and both transfers of the temporary disappear (@fig-fusion). HBM traffic halves to 512 MB and kernel time to 171 µs, yet the batch finishes in 4.171 ms, only 3.93% sooner, and the gain would shrink to 2.05% if the results also had to return over the link in series.

#figure(
  mf-canvas(240pt, 150pt)[
    #let title(y, name, traffic) = {
      mf-at(0pt, y, text(size: 7.8pt, weight: "bold", name))
      mf-at(100pt, y, box(width: 140pt, align(right, text(size: 7.4pt, fill: mf-muted, traffic))))
    }
    #let size(x, y, ink: mf-muted) = mf-at(x, y, text(size: 6.8pt, fill: ink)[256 MB])

    // Two kernels
    #title(0pt)[Two kernels][1,024 MB of HBM traffic]
    #mf-at(36pt, 12pt, mf-node(68pt, 18pt, [Scale]))
    #mf-at(136pt, 12pt, mf-node(68pt, 18pt, [Clip]))
    #mf-at(0pt, 50pt, mf-node(66pt, 18pt, [HBM input], neutral: true))
    #mf-at(84pt, 50pt, mf-node(72pt, 18pt, [HBM temporary], neutral: true))
    #mf-at(174pt, 50pt, mf-node(66pt, 18pt, [HBM output], neutral: true))
    #mf-ortho(51pt, 50pt, 51pt, 30pt)
    #mf-ortho(94pt, 30pt, 94pt, 50pt, accent: true)
    #mf-ortho(146pt, 50pt, 146pt, 30pt, accent: true)
    #mf-ortho(189pt, 30pt, 189pt, 50pt)
    #size(54pt, 36pt)
    #mf-at(97pt, 36pt, box(width: 46pt, align(center, text(size: 6.8pt, fill: mf-accent)[2 × 256 MB])))
    #size(192pt, 36pt)

    // One fused kernel
    #title(82pt)[One fused kernel][512 MB of HBM traffic]
    #mf-at(36pt, 94pt, mf-node(168pt, 18pt, [Scale and clip in registers]))
    #mf-at(0pt, 132pt, mf-node(66pt, 18pt, [HBM input], neutral: true))
    #mf-at(174pt, 132pt, mf-node(66pt, 18pt, [HBM output], neutral: true))
    #mf-ortho(51pt, 132pt, 51pt, 112pt)
    #mf-ortho(189pt, 112pt, 189pt, 132pt)
    #size(54pt, 118pt)
    #size(192pt, 118pt)
  ],
  kind: image,
  caption: [Fusing two kernels removes the write and the read of their temporary array (accented), half of the HBM traffic.],
) <fig-fusion>

A timeline of the original run shows why, before anyone rewrites a kernel. Nsight Systems records when each copy and each kernel starts and ends @nvidia-nsight, and here the kernels occupy only 8% of the interval while the GPU waits for its input the rest of the time (@sec-layout-heap-gpu). The first repair therefore belongs on the host side, which is why it is Stage 1 in @tab-pipeline-stages and fusion is Stage 2.

Stage 1 allocates two input buffers in pinned host memory and issues the work through two streams, so that batch #box[_i_ + 1] crosses the link while batch _i_ is being computed @nvidia-cuda. An event recorded after each copy tells the host when it may refill that buffer. Refilling earlier would overwrite bytes that the device is still reading, because an asynchronous copy call returns before the copy completes. In steady state a batch then finishes every 4.00 ms with either version of the kernels, since both hide behind the transfer. Overlapping an outbound copy as well takes a device with two copy engines. The model is generous to Stage 0, because it charges the full link rate for pageable memory, which the driver in practice first copies through a pinned buffer of its own @nvidia-cuda-bpg.

Once the transfers overlap, fusion saves nothing here until the link stops setting the pace, for instance because the batch stays on the device for many passes (@sec-host-links-uma). It then pays in full, up to the point where the merged kernel needs so many registers that fewer warps fit (@sec-warps-occupancy).

#figure(
  {
    set text(size: 8.4pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (192pt, 78pt, 78pt, 78pt, 78pt),
      align: (left, right, right, right, right),
      stroke: none,
      inset: (x: 4pt, y: 3.2pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Stage], [HBM traffic], [Kernel time], [Inbound copy], [Time per batch]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [0. Two kernels, serial], [1,024 MB], [341.3 µs], [4.00 ms], [4.341 ms],
      [1. Two kernels, overlapped pinned copies], [1,024 MB], [341.3 µs], [4.00 ms], [4.000 ms],
      [2. Fused kernel, serial], [512 MB], [170.7 µs], [4.00 ms], [4.171 ms],
      [2. Fused kernel, overlapped], [512 MB], [170.7 µs], [4.00 ms], [4.000 ms],
      [3. Fused and transposed on chip, overlapped], [512 MB], [170.7 µs], [4.00 ms], [4.000 ms],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Model time and traffic for a 256 MB batch at #box[3 TB/s] of HBM and #box[64 GB/s] of PCIe bandwidth. Every row moves 256 MB over PCIe, and overlapped rows give the steady-state interval.],
) <tab-pipeline-stages>

Stage 3 changes the output. Suppose the next kernel wants the 8,000 × 8,000 batch transposed. Storing each element straight to its transposed address scatters the 32 stores of a warp over 32 sectors, so before any merging in L2 the 256 MB of output could cost 2.05 GB of HBM writes. The kernel in @lst-fused-transpose collects a 32 × 32 tile in shared memory row by row, waits at `__syncthreads()` until the whole tile is there, and then reads it column by column, so that both its loads and its stores in HBM are contiguous. The 33rd column of `tmp` is never used. With 32 words per row, a warp reading a column would hit one bank 32 times, and the spare word moves each row's element to a different bank (@sec-sectors-scratchpad).

#figure(
  mf-code(
    ```cpp
    // 32 x 32 threads per block, n % 32 == 0
    __global__ void fused_transpose(
        const float *in, float *out,
        int n, float gain, float limit)
    {
        __shared__ float tmp[32][33];
        int x = threadIdx.x, y = threadIdx.y;
        int col = blockIdx.x * 32;
        int row = blockIdx.y * 32;

        float v = in[(row + y) * n + col + x];
        tmp[y][x] = fminf(v * gain, limit);
        __syncthreads();
        out[(col + y) * n + row + x] = tmp[x][y];
    }
    ```,
  ),
  kind: raw,
  caption: [The fused kernel stages each 32 × 32 tile through shared memory, with one unused column to spread the banks.],
) <lst-fused-transpose>

Harris measured the two effects separately in 2013 by transposing 1,024 × 1,024 floats in 32 × 8 blocks, with ECC enabled @harris-transpose-2013. On a Tesla K20c, the direct version moved #box[55.3 GB/s], staging through shared memory raised that to #box[97.6 GB/s], and the spare column brought it to #box[144.3 GB/s]. The older Tesla M2050 went from 18.8 to 51.3 to #box[99.5 GB/s]. Those cards are long out of date, so expect the order of the gains to carry over and not their size.

None of these stages brings the kernel near the arithmetic limit of the device. Scaling and clipping perform two FP32 operations for every 8 bytes, or 0.25 per byte, far below even a scalar FP32 ridge and orders of magnitude below the 200-operation tensor-core ridge of our reference GPU @williams-2009. Neural-network layers can climb that far only because every request in a batch multiplies the same weights, so one HBM read serves them all. Input, output, and intermediate results still count against the ratio, which is why a 4,096 × 4,096 layer of 16-bit weights needs a batch of about 222 to reach the measured ridge on an A100 @austin-2025 (@sec-roofline).

The model finished this chapter with a mixed record, which is the best argument for measuring. It called the loop swap in Case 1 and the payoff from batching in Case 2. It missed the tiled matrix product that ran slower than the loop it replaced, the lock-free rings that lost to a mutex, and the prefetch batch that cost 6.6%. In Case 4 it priced the fused kernel accurately, and the saving still disappeared once host transfers overlapped. Use arithmetic to decide what to try first, and write down which bottleneck you expect to vanish. Then time the whole operation and check hardware counters to confirm whether the wait moved; if the machine disagrees, you have a concrete question to take into the profiler in @sec-is-it-memory.
