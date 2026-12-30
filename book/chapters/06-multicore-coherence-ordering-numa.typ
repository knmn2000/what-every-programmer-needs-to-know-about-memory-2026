#import "../memfig.typ": *

#let _b6-rows = csv("../../artifacts/host_a/b6-line-pingpong.summary.csv").slice(1)
#let _b6-series(variant) = (
  _b6-rows
    .filter(r => r.at(2) == "pcore" and r.at(3) == variant and r.at(6) == "ns_per_op")
    .map(r => (int(r.at(5)), 1000.0 / float(r.at(9))))
    .sorted(key: p => p.at(0))
)

= Multicore Coherence, Memory Ordering, and NUMA

Every chapter up to this point followed one core reading and writing its own cache hierarchy. Adding cores turns private caches into replicated state: once two cores share a writable cache line, hardware must keep their copies consistent, hide write latency behind store buffers, and move data across clusters and processor sockets.

== Coherence states, directories, and modified-line handoffs <sec-coherence-directory>

A cache line sitting in a neighbor core's private L2 cache is millimeters away on the same silicon die, yet reading that modified line costs 80 to 280 cycles in our reference model, far slower than a local L3 hit. That latency comes from how hardware tracks exclusive ownership across dozens of private caches.

Cache coherence operates at cache-line granularity and enforces one simple invariant: at any moment, a line has either one writer with exclusive permission or any number of simultaneous readers, never both @nagarajan-2020. Trace our running 64-byte line at physical address `0x123456A80`, containing `0x123456A9C` at offset 28, across Core A and Core B under the classic MESI state machine (@fig-mesi-states, @tab-line-states):

1. Both cores start with the line _Invalid_ (`I`). Core A reads `0x123456A9C`; because no other core holds the line, Core A loads it from memory in _Exclusive_ (`E`), clean and sole owner.
2. Core A writes to offset 28. Because it already holds `E`, Core A silently upgrades to _Modified_ (`M`) without notifying the interconnect; main memory is now stale.
3. Core B reads `0x123456A9C`. Under strict MESI, Core A must supply the current bytes, write the dirty line back to the backing cache or DRAM so it becomes clean, and downgrade to _Shared_ (`S`), while Core B also enters `S`.
4. Core B now writes to offset 28. Holding only `S`, Core B requests ownership, forcing Core A to invalidate its copy (`I`) before Core B upgrades to `M`.

#figure(
  mf-canvas(240pt, 146pt)[
    // Four state boxes in a 2x2 grid (each 78pt x 26pt)
    // Top row y = 4..30; Bottom row y = 96..122
    // Left col x = 4..82 (cx=43); Right col x = 158..236 (cx=197)
    #mf-at(4pt, 4pt, mf-node(78pt, 26pt, [I · Invalid], sub: [no valid copy], neutral: true, font-size: 7.2pt))
    #mf-at(158pt, 4pt, mf-node(78pt, 26pt, [E · Exclusive], sub: [sole clean copy], font-size: 7.2pt))
    #mf-at(4pt, 96pt, mf-node(78pt, 26pt, [S · Shared], sub: [clean, read-only], font-size: 7.2pt))
    #mf-at(158pt, 96pt, mf-node(78pt, 26pt, [M · Modified], sub: [sole dirty copy], accent: true, font-size: 7.2pt))

    // 1. I -> E (top): local read (alone)
    #mf-ortho(82pt, 17pt, 158pt, 17pt, arrow: true)
    #mf-at(84pt, 3pt, box(width: 72pt, align(center, text(size: 6.3pt, fill: mf-stroke)[read (alone)])))

    // 2. E -> M (right outer x=212): local write (silent)
    #mf-ortho(212pt, 30pt, 212pt, 96pt, arrow: true)
    #mf-at(162pt, 54pt, box(width: 48pt, align(right, text(size: 6.3pt, fill: mf-stroke)[write \ (silent)])))

    // 3. I -> S (left inner x=56): local read (shared)
    #mf-ortho(56pt, 30pt, 56pt, 96pt, arrow: true)
    #mf-at(60pt, 54pt, box(width: 48pt, align(left, text(size: 6.3pt, fill: mf-stroke)[read \ (shared)])))

    // 4. S -> I (left outer x=24, ACCENT): peer write / invalidate
    #mf-ortho(24pt, 96pt, 24pt, 30pt, arrow: true, accent: true)
    #mf-at(0pt, 46pt, box(width: 22pt, align(center, text(size: 6.1pt, fill: mf-accent)[peer \ write])))

    // 5. S -> M (upper bottom lane y=103): local write (inval peers)
    #mf-ortho(82pt, 103pt, 158pt, 103pt, arrow: true)
    #mf-at(84pt, 89pt, box(width: 72pt, align(center, text(size: 6.2pt, fill: mf-stroke)[write (inval peers)])))

    // 6. M -> S (lower bottom lane y=115, ACCENT): peer read (supply)
    #mf-ortho(158pt, 115pt, 82pt, 115pt, arrow: true, accent: true)
    #mf-at(84pt, 119pt, box(width: 72pt, align(center, text(size: 6.2pt, weight: "bold", fill: mf-accent)[peer read (supply)])))

    // Legend at bottom
    #mf-at(0pt, 134pt, box(width: 240pt, align(center, text(size: 6.3pt, fill: mf-muted)[Black: local core action · Red: peer snoop request (peer read also downgrades E → S)])))
  ],
  kind: image,
  caption: [Core MESI cache-line transitions for one core: black arrows mark local reads and writes, while accented arrows mark remote snoops that downgrade a modified line to shared or invalidate a shared copy @nagarajan-2020.],
) <fig-mesi-states>

#figure(
  {
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto),
      align: (left, left, left),
      stroke: none,
      inset: (x: 3.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([State], [Access], [Copy & responder role]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [`M` (Modified)], [Read / Write], [Sole dirty copy; must supply misses],
      [`O` (Owned)], [Read only], [Dirty owner; shares with `S` readers],
      [`E` (Exclusive)], [Read / Write], [Sole clean copy; silent upgrade to `M`],
      [`S` (Shared)], [Read only], [Clean shared copy; invalidates to write],
      [`I` (Invalid)], [None], [Absent or unusable; miss on access],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Core cache-coherence states in MESI and MOESI protocols; Intel QPI adds optional `F` (Forward) for clean responders @intel-qpi, and AMD's MOESDIF model adds `D` (dirty-exclusive) @amd-apm2 @nagarajan-2020.],
) <tab-line-states>

Production protocols extend MESI to avoid redundant memory traffic on read-sharing. Adding an _Owned_ (`O`) state, forming MOESI, lets Core A keep dirty ownership and supply Core B directly in `S` without immediately writing back to DRAM @nagarajan-2020.#footnote[Intel's QuickPath Interconnect defined an optional _Forward_ (`F`) state (MESIF) designating one clean sharer to answer future read misses so multiple shared copies do not race to reply @intel-qpi. AMD's architecture manual expanded its documented protocol family from MOESI to MOESDIF in revision 3.42, adding a dirty-exclusive `D` state and `F` while explicitly permitting implementations to support subsets @amd-apm2.]

Broadcast snooping works on a four-core desktop, yet flooding every private tag array on every miss on a 64- or 128-core server would saturate both the interconnect and each core's tag bandwidth. High-core-count processors with non-inclusive last-level caches track private-cache residency in distributed directories or snoop filters instead, such as the Caching and Home Agents in Intel Xeon Scalable processors @intel-xeon-cha. Because a non-inclusive L3 miss does not prove a line is absent from private L2 caches (@sec-non-inclusive-l3), reading a modified line held by a peer becomes a three-hop transaction (@fig-directory-handoff): the requester asks the home directory slice, the home forwards the probe to the dirty owner, and the owner transfers the line straight out of its private L2.

#figure(
  mf-canvas(504pt, 128pt)[
    // Three main nodes across width
    #mf-at(6pt, 14pt, mf-node(126pt, 30pt, [Core B (Requester)], sub: [read miss on 0x123456A80], font-size: 7.2pt))
    #mf-at(188pt, 14pt, mf-node(128pt, 30pt, [Home L3 / Directory], sub: [tracks owner: Core A], neutral: true, font-size: 7.2pt))
    #mf-at(372pt, 14pt, mf-node(126pt, 30pt, [Core A (Owner, M)], sub: [dirty copy in private L2], accent: true, font-size: 7.2pt))

    // Hop 1: Core B -> Directory
    #mf-ortho(132pt, 29pt, 188pt, 29pt, arrow: true)
    #mf-at(134pt, 13pt, box(width: 52pt, align(center, text(size: 6.4pt, fill: mf-muted)[1\. Read req])))

    // Hop 2: Directory -> Core A
    #mf-ortho(316pt, 29pt, 372pt, 29pt, arrow: true)
    #mf-at(318pt, 13pt, box(width: 52pt, align(center, text(size: 6.4pt, fill: mf-muted)[2\. Forward])))

    // Hop 3: Core A L2 -> Core B direct data handoff (accented bottom path)
    #mf-ortho(435pt, 44pt, 435pt, 84pt, arrow: false, accent: true)
    #mf-ortho(435pt, 84pt, 69pt, 84pt, arrow: false, accent: true)
    #mf-ortho(69pt, 84pt, 69pt, 44pt, arrow: true, accent: true)
    #mf-at(146pt, 68pt, box(width: 212pt, fill: mf-bg-white, outset: (x: 2pt, y: 1pt), align(center, text(size: 6.8pt, weight: "bold", fill: mf-accent)[3\. Dirty line handoff from Core A's L2 (80–280 cyc model)])))

    #mf-at(0pt, 106pt, box(width: 504pt, align(center, text(size: 6.4pt, fill: mf-muted)[Three interconnect hops replace one local L3 hit whenever another core holds the line modified])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Three-hop directory handoff for a modified cache line in a non-inclusive hierarchy: the miss queries the home directory, forwards to the owner's private L2, and transfers the dirty line directly to the requester (accented) @nagarajan-2020 @intel-xeon-cha.],
) <fig-directory-handoff>

Published server measurements show how steeply handoff latency scales with physical distance (@tab-handoff-matrix). On a Xeon 5500 server, L2-miss latency rose from 42 cycles for an exclusive L3 hit to 63 cycles for a shared L3 hit, 73 cycles when modified in another core's cache, and 100 to 150 cycles from a remote socket's L3 @intel-opt. On a modern two-socket server, a flag-exchange half-round-trip takes 16.5 ns between sibling hardware threads sharing an L1 and L2, climbs to 61.5 ns between distinct cores on the same socket, and reaches 150 ns across sockets @intel-handoff-2024.#footnote[Flag-exchange latencies measured on a two-socket 112-core Intel Xeon CPU Max 9480 (224 hardware threads) by Morgan, Painter, and Stewart @intel-handoff-2024.] Cluster boundaries matter on client silicon too: shared-buffer throughput drops whenever reader and writer cross from one shared L2 cluster to separate clusters or dies @wrenger-m1-2024.#footnote[Measured on Apple M1 Ultra by Wrenger et al. @wrenger-m1-2024.]

#figure(
  {
    set text(size: 7.9pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto),
      align: (left, right, left),
      stroke: none,
      inset: (x: 3.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Placement], [Cost], [Source]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [L3 excl. / shared], [42 / 63 cyc], [Xeon 5500 @intel-opt],
      [Modified, peer core], [73 cyc], [Xeon 5500 @intel-opt],
      [Sibling HT], [16.5 ns], [Xeon Max 9480 @intel-handoff-2024],
      [Same-socket peer], [61.5 ns], [Xeon Max 9480 @intel-handoff-2024],
      [Cross-socket peer], [150 ns], [Xeon Max 9480 @intel-handoff-2024],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Published core-to-core handoff latencies across sibling threads, same-socket cores, and dual-socket links (flag-exchange numbers report half-round-trips including synchronization) @intel-opt @intel-handoff-2024.],
) <tab-handoff-matrix>

== False sharing and contended atomics <sec-false-sharing>

In our reference model at 4 GHz, one core executing an uncontended atomic increment at 20 cycles completes 200 million updates per second. Put 32 threads onto that single shared atomic counter at 240 cycles per cross-core ownership transfer, and total throughput across all 32 cores combined collapses twelvefold to 16.7 million updates per second.

Lock-free code still waits in line for the cache line. Removing a mutex replaces a software lock queue with a hardware coherence queue, because every atomic read-modify-write must acquire exclusive ownership of the line in `M` before retiring, serializing updates in the object's modification order @mckenney-perfbook @bakhvalov-2024. Host A demonstrates that collapse directly on Apple M3 Pro P-cores (`b6-line-pingpong`, @plt-atomic-scaling): one thread completes 572 million atomic increments per second at 1.75 ns per operation; two threads contending on the same counter drop aggregate throughput in half to 290 million per second at 3.45 ns; and four threads fall to 164 million per second at 6.11 ns, 3.5 times slower than one thread running alone. Giving each thread its own 128-byte-padded counter (`sharded-128`) reverses the curve completely, scaling linearly to 1,116 million per second at two threads and 2,047 million per second at four threads, 12.5 times faster than the shared atomic.

#figure(
  mf-plot(
    (
      (label: [sharded-128], points: _b6-series("sharded-128"), label-at: 1, label-pos: "left"),
      (label: [shared atomic], points: _b6-series("shared-atomic"), accent: true, label-at: 2, label-pos: "above"),
    ),
    x-label: [Active P-core threads on Host A],
    y-label: [Aggregate Mops/s],
    width: 240pt,
    height: 122pt,
    x-range: (0.8, 4.3),
    y-range: (0, 2300),
    x-ticks: (1, 2, 4),
    y-ticks: (0, 500, 1000, 1500, 2000),
  ),
  kind: image,
  caption: [Measured on Host A (Apple M3 Pro P-cores, 11-run medians, `b6-line-pingpong`): aggregate atomic increments per second collapse as threads contend on one shared line (accented), while 128-byte-sharded per-thread counters scale 12.5× higher at 4 threads.],
) <plt-atomic-scaling>

When many cores update a shared metric or counter, split it into per-thread slots (`struct slot`) and sum across slots only on read, or accumulate locally and flush every $B$ events @mckenney-perfbook. Readers trade exact instantaneous consistency (seeing up to $B - 1$ unpublished updates per worker under batching) for eliminating cross-core invalidation traffic on the hot path. Do not apply plain batching to a reference count that governs object destruction: freeing an object safely requires exact zero detection or a deferred-reclamation protocol so no worker can dereference a freed slot while another holds an unpublished increment.

Even when threads write completely separate variables, placing those variables inside the same coherence block triggers identical ping-pong traffic, a hazard called _false sharing_ (@lst-packed-padded, @fig-packed-padded). In `struct packed`, counters `a` and `b` sit at offsets 0 and 8, sharing the same 64-byte cache line. Every time Core 0 increments `a`, it steals exclusive ownership of the line and invalidates Core 1's copy of `b`, forcing Core 1 to stall on a coherence miss before incrementing `b`.

#figure(
  mf-code(```c
  struct packed {
    _Atomic uint64_t a; /* offset 0  */
    _Atomic uint64_t b; /* offset 8  */
  };

  struct padded {
    _Alignas(128) _Atomic uint64_t a; /* 0   */
    _Alignas(128) _Atomic uint64_t b; /* 128 */
  };
  ```),
  kind: raw,
  caption: [Two independent counters sharing one cache line (`struct packed`) versus padded onto separate 128-byte blocks (`struct padded`).],
) <lst-packed-padded>

#figure(
  mf-canvas(240pt, 86pt)[
    // Top: struct packed (same 64 B line)
    #mf-at(0pt, 0pt, text(size: 7.2pt, weight: "bold")[struct packed: offsets 0 and 8 share one 64 B line])
    #mf-at(4pt, 12pt, rect(width: 24pt, height: 18pt, fill: mf-accent-fill, stroke: 0.7pt + mf-accent, align(center + horizon, text(size: 7pt, weight: "bold", fill: mf-accent)[a])))
    #mf-at(28pt, 12pt, rect(width: 24pt, height: 18pt, fill: mf-accent-fill, stroke: 0.7pt + mf-accent, align(center + horizon, text(size: 7pt, weight: "bold", fill: mf-accent)[b])))
    #mf-at(52pt, 12pt, rect(width: 64pt, height: 18pt, fill: mf-bg-neutral, stroke: 0.55pt + mf-stroke, align(center + horizon, text(size: 6.4pt, fill: mf-muted)[rest of 64 B line])))
    #mf-at(122pt, 15pt, text(size: 6.5pt, fill: mf-accent)[both cores steal same line])

    // Bottom: struct padded (offsets 0 and 128)
    #mf-at(0pt, 42pt, text(size: 7.2pt, weight: "bold")[struct padded: `_Alignas(128)` separates two full 128 B granules])
    #mf-at(4pt, 54pt, rect(width: 24pt, height: 18pt, fill: mf-bg-white, stroke: 0.65pt + mf-stroke, align(center + horizon, text(size: 7pt, weight: "bold")[a])))
    #mf-at(28pt, 54pt, rect(width: 90pt, height: 18pt, fill: mf-bg-neutral, stroke: 0.55pt + mf-stroke, align(center + horizon, text(size: 6.4pt, fill: mf-muted)[120 B padding (8..127)])))
    #mf-at(120pt, 54pt, rect(width: 24pt, height: 18pt, fill: mf-bg-white, stroke: 0.65pt + mf-stroke, align(center + horizon, text(size: 7pt, weight: "bold")[b])))
    #mf-at(144pt, 54pt, rect(width: 90pt, height: 18pt, fill: mf-bg-neutral, stroke: 0.55pt + mf-stroke, align(center + horizon, text(size: 6.4pt, fill: mf-muted)[120 B padding (136..255)])))
    #mf-at(0pt, 75pt, box(width: 240pt, align(center, text(size: 6.3pt, fill: mf-muted)[Clears 64 B L1d lines, 128 B L2/fabric lines, and x86-64 128 B spatial prefetch pairs])))
  ],
  kind: image,
  caption: [False sharing in `struct packed` (accented) versus isolated 128-byte slots in `struct padded` (two full 128-byte blocks at offsets 0 and 128).],
) <fig-packed-padded>

Measuring counter spacing on Host A produces an unexpected boundary (@plt-false-sharing). Inside Apple M3 Pro's 5-core performance cluster, where all five cores share one 16 MiB L2 cache, two threads incrementing separate counters collide severely at 8 bytes (`6.83 ns/op`, 146 million/s per thread) and at 32 bytes, where latency sits at 6.67 ns/op and 150 million/s. Right at 64 bytes, throughput jumps 3.8-fold to 558 million/s at 1.793 ns/op, and stays completely flat at 128 bytes and 256 bytes at 1.795 ns/op. Within that single shared-L2 cluster, coherence tracks the 64-byte L1 data cache line confirmed by `b3` (@sec-vipt-strides), not the 128-byte system value.

#figure(
  mf-plot(
    (
      (label: [Host A P-core], points: _b6-series("false-sharing"), accent: true, label-at: 4, label-pos: "below"),
    ),
    x-label: [Counter spacing (bytes, log scale)],
    y-label: [Per-thread Mops/s],
    knees: (
      (x: 64, label: [64 B L1d]),
      (x: 128, label: [128 B L2]),
    ),
    width: 240pt,
    height: 122pt,
    x-log: true,
    x-range: (6, 320),
    y-range: (0, 650),
    x-ticks: ((8, [8]), (32, [32]), (64, [64]), (128, [128]), (256, [256])),
    y-ticks: (0, 200, 400, 600),
  ),
  kind: image,
  caption: [Measured on Host A (Apple M3 Pro P-cores, 11-run medians, `b6-line-pingpong`): per-thread atomic increment throughput jumps 3.8× once two independent counters cross the 64-byte L1d line boundary inside the shared P-core L2 cluster.],
) <plt-false-sharing>

Why should portable code still choose `_Alignas(128)` rather than `_Alignas(64)` as its default for write-hot, per-thread data? Three hardware layers beyond one shared-L2 cluster operate at 128 bytes: Apple Silicon builds 128-byte L2 cache lines @apple-m1-cache-2022 and reports `hw.cachelinesize = 128` for cross-cluster and fabric transfers @wrenger-m1-2024; Intel's x86-64 L2 spatial prefetcher attempts to complete 128-byte-aligned pairs of 64-byte lines, which can pull an adjacent thread's writable line away @intel-opt-v2; and production concurrency libraries such as Rust's `crossbeam` pad cache-isolated structs to 128 bytes on both x86-64 and ARM64 for that portability @crossbeam-cachepadded. Pad write-hot per-thread slots to 128 bytes (64 worker slots cost only 8 KiB), verify the allocation itself is 128-byte aligned (`aligned_alloc`), and avoid padding millions of read-mostly heap objects where wasting 120 bytes per record destroys cache capacity.

== Store buffers and memory ordering <sec-store-buffers>

Start with two zeroed atomic integers, `x` and `y`, on separate cache lines. Thread 0 writes `x = 1` and reads `y` into `r0`, while Thread 1 writes `y = 1` and reads `x` into `r1` (@lst-litmus). Try interleaving those four instructions in any order: whichever store lands first forces the other thread's load to see `1`, making `r0 == 0 && r1 == 0` look logically impossible. Run it on x86-64 or ARM64, and that impossible result occurs thousands of times per second.

#figure(
  mf-code(```c
  /* Initially x = 0, y = 0 (separate lines) */
  /* Thread 0 */
  atomic_store_explicit(&x, 1, order_s);
  r0 = atomic_load_explicit(&y, order_l);

  /* Thread 1 */
  atomic_store_explicit(&y, 1, order_s);
  r1 = atomic_load_explicit(&x, order_l);
  ```),
  kind: raw,
  caption: [The store-buffering (`SB`) litmus test: C11 permits `r0 == 0 && r1 == 0` under `relaxed` and `acq`/`rel` orderings and forbids it under `seq_cst` @c11-n1570 @sewell-tso-2010.],
) <lst-litmus>

That outcome comes straight from the hardware _store buffer_ (@fig-store-buffer). When a core executes a store to a cache line it does not currently own exclusively, waiting 300 cycles for an ownership read before retiring subsequent instructions would cripple single-thread throughput. Instead, each core appends completed stores into a private store buffer and moves immediately to the next instruction @intel-sdm @sewell-tso-2010 @mckenney-perfbook.#footnote[On x86-TSO, the store buffer drains strictly in FIFO order; on ARM64, independent buffered stores may also become visible out of program order.] A later load to the _same_ address forwards its value directly from the core's own store buffer so single-thread semantics never break, while a later load to a _different_ address reads the cache before the buffered store becomes visible to other cores. On both threads, `x = 1` sits in Core 0's store buffer while Core 0 reads `y == 0`, and `y = 1` sits in Core 1's store buffer while Core 1 reads `x == 0`.

#figure(
  mf-canvas(240pt, 128pt)[
    // Two cores on top
    #mf-at(4pt, 2pt, mf-node(102pt, 24pt, [Core 0], sub: [store x=1; load r0=y], font-size: 7pt))
    #mf-at(134pt, 2pt, mf-node(102pt, 24pt, [Core 1], sub: [store y=1; load r1=x], font-size: 7pt))

    // Store buffers (accented, shifted outward so center bypass lanes stay completely clear)
    #mf-ortho(42pt, 26pt, 42pt, 44pt, arrow: true, accent: true)
    #mf-ortho(198pt, 26pt, 198pt, 44pt, arrow: true, accent: true)
    #mf-at(4pt, 44pt, mf-node(78pt, 22pt, [Store buffer 0], sub: [x = 1 pending], accent: true, font-size: 6.8pt))
    #mf-at(158pt, 44pt, mf-node(78pt, 22pt, [Store buffer 1], sub: [y = 1 pending], accent: true, font-size: 6.8pt))

    // Bypass load arrows passing cleanly around the store buffers into Core 0 & Core 1
    #mf-ortho(98pt, 86pt, 98pt, 26pt, arrow: true)
    #mf-ortho(142pt, 86pt, 142pt, 26pt, arrow: true)
    #mf-at(66pt, 69pt, box(width: 28pt, align(right, text(size: 6.0pt, fill: mf-muted)[y → 0])))
    #mf-at(146pt, 69pt, box(width: 28pt, align(left, text(size: 6.0pt, fill: mf-muted)[x → 0])))
    #mf-at(102pt, 46pt, box(width: 36pt, align(center, text(size: 6.1pt, style: "italic", fill: mf-muted)[loads bypass])))

    // Coherent caches / memory at bottom
    #mf-at(20pt, 86pt, mf-node(200pt, 24pt, [Coherent Cache Hierarchy & RAM], sub: [still holds x = 0, y = 0 while buffers drain], neutral: true, font-size: 7pt))

    #mf-at(0pt, 116pt, box(width: 240pt, align(center, text(size: 6.4pt, fill: mf-muted)[Each core reads 0 before the peer's buffered store becomes visible])))
  ],
  kind: image,
  caption: [Store-buffer bypass causing `r0 == 0 && r1 == 0`: each core queues its write in its private store buffer (accented) while its subsequent load to a different address bypasses to read `0` from the coherent caches @sewell-tso-2010.],
) <fig-store-buffer>

Forcing every ordinary load and store to drain the store buffer before moving on would forfeit the write-latency hiding modern pipelines rely on. Architectures instead define weaker _memory consistency models_ that differ sharply between x86-64 and ARM64.

On x86-64, the _Total Store Order_ (x86-TSO) model keeps ordinary loads in order and keeps ordinary stores in order, permitting only a later load to bypass an earlier store to a different address @sewell-tso-2010 @intel-sdm. ARM64 goes further: beyond buffering stores, an ARM64 core may let two independent loads, or two independent stores, complete out of program order unless constrained by dependencies, barriers, or acquire/release instructions @arm-arm @pulte-arm-2018. Suppose a producer writes `msg.len = 64` and then `ready = 1` with plain non-atomic variables. In C that is already a data race and undefined behavior on every platform, yet x86-64 hardware drains those two stores in order and often masks the bug on x86 CI runners for years, whereas an ARM64 laptop or cloud server can make `ready = 1` visible before `msg.len = 64` lands so the consumer sees the raised flag and reads an uninitialized length.#footnote[Formally, Armv8 specifies an _other-multi-copy atomic_ memory model: a core can forward from its own store buffer early, whereas once a write becomes visible to any external core, all external cores observe it in a consistent order @pulte-arm-2018.]

Host A reproduces both Store-Buffering (`SB`) and Message-Passing (`MP`) live in `b13-store-buffer-litmus` (@tab-litmus). In each round `r` of `MP`, Thread 0 writes `payload = r` and then `flag = r`, while Thread 1 samples `flag` once and `payload` once; the coordinator counts every round where Thread 1 observed `flag == r` alongside an older `payload`. Across 11 runs of 500,000 rounds each on Apple M3 Pro P-cores, `mp-relaxed` recorded a median of 4,516 stale payloads per run, whereas release/acquire (`mp-acq-rel`) recorded zero across all 5.5 million rounds.

The bigger surprise is `sb-acq-rel`: it _still_ observed `r0 == 0 && r1 == 0` at a median of 1,606 times per run. Release and acquire are not magic global fences. A release store to `x` followed by an acquire load of `y` creates no synchronization edge when the acquire fails to observe the peer's release. Only `sb-seq-cst` closed the store-buffer loophole, logging zero reorderings across all 11 runs. Treat the table as an observed-versus-zero demonstration rather than ranking nonzero rates, and remember that zero observations in a finite run reflect the language guarantee rather than proving it by testing alone.#footnote[The summary CSV (`artifacts/host_a/b13-store-buffer-litmus.summary.csv`) reports medians and quartiles across 11 runs; min/max bounds in @tab-litmus come from the Host A runner log of the same sweep.]

#figure(
  {
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto, auto),
      align: (left, left, right, right),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Litmus test], [C11 ordering], [Median / 500k], [Min–Max]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Store buffer (`SB`)], [`relaxed`], [757], [67–5,361],
      [Store buffer (`SB`)], [`acq` / `rel`], [1,606], [616–43,357],
      [Store buffer (`SB`)], [`seq_cst`], [0], [0–0],
      [Message pass (`MP`)], [`relaxed`], [4,516], [518–8,511],
      [Message pass (`MP`)], [`acq` / `rel`], [0], [0–0],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Measured on Host A (Apple M3 Pro P-cores, 11 runs of 500,000 rounds each, `b13-store-buffer-litmus`): weak outcomes appear live on ARM64 under `relaxed` `MP` and `acq`/`rel` `SB`, vanishing under `acq`/`rel` `MP` and `seq_cst` `SB`.],
) <tab-litmus>

Using `volatile` to synchronize threads in C or C++ is an outright bug. In C11, `volatile` forces the compiler to emit each access to that object, which suits memory-mapped hardware registers and `volatile sig_atomic_t` signal handlers, yet provides no atomicity, no hardware fence, and no ordering against surrounding ordinary loads and stores, which compilers may freely move across a `volatile` access @c11-n1570.#footnote[Java's `volatile` is a distinct language construct with defined release/acquire-style visibility guarantees; C and C++ `volatile` carry none.] Concurrent conflicting reads and writes without C11 atomics form a data race and undefined behavior; x86-TSO merely hides the bug until a compiler pass or an ARM64 build exposes it.

== C11 acquire and release, down to the instructions <sec-acquire-release>

The single-slot handoff in @lst-offer-take passes `double sum` behind an `_Atomic bool full` flag in `offer` and `take`, which @sec-case-spsc later scales into a full ring buffer. That same C11 source compiles to ordinary `mov` instructions on x86-64 and to dedicated ordering instructions on ARM64 (@lst-offer-asm-x86, @lst-offer-asm-arm).

#figure(
  mf-code(```c
  struct slot_msg {
    double sum;
    _Atomic bool full;
  };
  bool offer(struct slot_msg *s, double v) {
    if (atomic_load_explicit(
          &s->full, memory_order_acquire))
      return false;
    s->sum = v;
    atomic_store_explicit(
      &s->full, true, memory_order_release);
    return true;
  }
  ```),
  kind: raw,
  caption: [One-slot C11 release/acquire handoff (`offer`): the consumer's matching `take` acquire-loads `full`, reads `sum`, and release-stores `false` @c11-n1570.],
) <lst-offer-take>

In C11, synchronization works in pairs @c11-n1570. When the producer writes ordinary payload bytes (`s->sum = v`) and then stores `true` to `s->full` with `memory_order_release`, and the consumer loads `s->full` with `memory_order_acquire` and observes `true`, C11 guarantees that every write before the release happens-before every read after the acquire. The same contract carries directly across modern languages: Rust spells it `Ordering::Release` and `Ordering::Acquire` on `std::sync::atomic`, C\# offers `Volatile.Write` and `Volatile.Read`, and Go's `sync/atomic` operations enforce stronger sequentially consistent ordering by default.

#figure(
  mf-code(```asm
  ; x86-64 (Clang 18.1.3 -O3 -std=c11, Intel)
  offer:
    movzx  eax, BYTE PTR [rdi+8] ; acquire
    test   al, al
    jne    .Lfull
    movsd  QWORD PTR [rdi], xmm0 ; payload
    mov    BYTE PTR [rdi+8], 1   ; release
    mov    eax, 1
    ret
  ```),
  kind: raw,
  caption: [Compiled x86-64 output for `offer` (Intel syntax): x86-TSO satisfies both `acquire` and `release` with ordinary `mov` instructions while still preventing compiler reordering @sewell-tso-2010 @c11-mappings.],
) <lst-offer-asm-x86>

#figure(
  mf-code(```asm
  ; ARM64 (Host A Apple Clang 21.0.0 -O3)
  _offer:
    add    x8, x0, #8
    ldaprb w8, [x8]          ; acquire (RCpc)
    tbnz   w8, #0, LBB0_2
    str    d0, [x0], #8      ; store payload
    mov    w9, #1
    stlrb  w9, [x0]          ; release store
  LBB0_2:
    eor    w0, w8, #0x1
    ret
  ```),
  kind: raw,
  caption: [Native Apple Clang 21.0.0 output on Host A for `offer`: `ldaprb` (`FEAT_LRCPC`) implements acquire load and `stlrb` implements release store (with `-mcpu=apple-m3`, `ldaprb` folds into `ldapurb`) @arm-arm @arm-rcpc-codegen.],
) <lst-offer-asm-arm>

Even though x86-64 needs no hardware fence for acquire or release, using C11 atomic operations remains mandatory on x86-64: without them, the compiler itself may reorder payload stores past the flag store or hoist flag loads out of a polling loop, and C11 leaves any unsynchronized race undefined @c11-n1570.

Where `memory_order_seq_cst` (the C11 default for bare atomic operators) diverges from acquire/release depends on the architecture @c11-mappings:
- On _x86-64_, a release store compiles to a plain `mov`, whereas a `seq_cst` store requires a locked exchange (`xchg`) or `mov` plus `mfence` to drain the store buffer.
- On _ARM64_, both release and `seq_cst` stores emit `stlr`; the difference moves to the load. On baseline Armv8.0, both acquire and `seq_cst` loads emit `ldar`. On Armv8.3 and later cores supporting `FEAT_LRCPC`, an acquire load uses Load-AcquirePC (`ldapr`), relaxing ordering relative to earlier independent `stlr` stores, while `seq_cst` loads keep `ldar` @arm-arm @arm-rcpc-codegen.#footnote[On Host A, Apple Clang 21.0.0 emits `ldaprb` by default and folds the offset into `ldapurb` under `-mcpu=apple-m3` @arm-rcpc-codegen.] That instruction split is why `sb-acq-rel` reordered on Host A in @tab-litmus while `sb-seq-cst` never did.

Write `memory_order_release` and `memory_order_acquire` by name whenever one thread publishes data to another: bare atomic operators hide which store pairs with which load and pay extra `seq_cst` ordering overhead (`xchg` on x86-64, `ldar` on Armv8.3+). Reserve `memory_order_relaxed` for independent counters that order no other memory, and keep default `seq_cst` whenever correctness depends on a single global order across multiple atomics or you cannot point straight to the matching release and acquire lines.

== NUMA placement and CXL tiers <sec-numa-cxl>

Two server sockets scan the same 256 GiB array in 0.30 s or in 0.69 s in our server reference model. The scan loop never changes; only which thread initialized the array before the scan differs.

In our two-socket server model, each socket provides #box[460.8 GB/s] of local DRAM bandwidth behind a #box[200 GB/s] bidirectional inter-socket link, and 256 GiB converts to 274.88 GB. When each socket holds its own half locally, aggregate local bandwidth reaches #box[921.6 GB/s] and the scan finishes in $274.88 / 921.6 = 0.30$ s. Under Linux's default local-preferred allocation policy, however, anonymous pages are placed on the NUMA node of the thread that first writes them @linux-numa. If the main thread on Socket 0 clears the entire 256 GiB array before launching workers, every page lands on Socket 0: Socket 0's local channels alone cannot serve 274.88 GB faster than $274.88 / 460.8 = 0.60$ s, and Socket 1's half (137.44 GB) funneling over the #box[200 GB/s] inter-socket link sets the lower bound at $137.44 / 200 = 0.69$ s.

On a multi-socket server, a single-threaded initialization loop is a NUMA bug. Initialize large buffers in parallel with the same worker threads and partition that will compute on them (@lst-first-touch), assuming local allocation policy and stable thread placement. For shared read-only tables read evenly by all sockets, bind the memory range with `mbind(2)` using `MPOL_INTERLEAVE`, or set the initializing thread's default allocation policy with `set_mempolicy(2)` before touching pages @man-pages @linux-numa. Linux's automatic NUMA balancing can detect misplaced pages by periodically unmapping them to sample faults and migrating hot pages later, yet only after the service pays both remote-access stalls and sampling fault overhead @linux-numa-balancing.

#figure(
  mf-code(```c
  /* Run on each worker thread pinned to node */
  size_t lo = (tid * n) / nthreads;
  size_t hi = ((tid + 1) * n) / nthreads;
  for (size_t i = lo; i < hi; i++)
    buf[i] = 0.0; /* binds to local node */
  ```),
  kind: raw,
  caption: [Parallel first-touch initialization matching the worker partition binds each thread's slice to its local NUMA node under Linux's default local policy @linux-numa.],
) <lst-first-touch>

Hybrid desktop and laptop CPUs introduce an asymmetric partitioning trap even inside one socket. An Intel Core i7-14700K pairs 8 performance cores with private 2 MiB L2 caches alongside 12 efficiency cores grouped in clusters sharing 4 MiB of L2 across four cores @intel-14700k. Splitting work into equal static chunks, one per core, leaves fast P-cores idling at the join barrier while waiting on slower E-cores, and tiles sized for a P-core's 2 MiB L2 overflow an E-core's 1 MiB nominal share. In an OpenMP experiment across two P-cores and two E-cores, pinning four equal static chunks took 864 ms, whereas dynamic scheduling with 128 small chunks dropped run time to 517 ms before overly fine 1,024-chunk scheduling overhead crept back to 560 ms @bakhvalov-2024.#footnote[Measured by Bakhvalov on an Intel Core i7-1260P with two P-cores, two E-cores, and SMT disabled @bakhvalov-2024.] Use dynamic queues or work stealing with smaller tiles on hybrid CPUs, while keeping static partitions on uniform multi-socket servers to preserve NUMA locality.

Emerging Compute Express Link (CXL) Type 3 memory expanders extend the NUMA hierarchy one step further, attaching PCIe-based DRAM capacity that Linux exposes as a CPU-less distant NUMA node @cxl-spec. Published sweeps across four directly attached CXL 1.1 Type 3 expanders place local CXL latency at 214 to 394 ns and bandwidth at 18 to 52 GB/s, compared against 111 to 114 ns and 218 to 246 GB/s for local server DDR5 (@tab-numa-cxl) @liu-cxl-2024.#footnote[Intel Memory Latency Checker measurements across four directly attached CXL 1.1 expanders by Liu et al. @liu-cxl-2024.] Crossing an inter-socket link to reach a remote CXL expander stretched latency as high as 621 ns. Treat CXL as a cold capacity tier rather than a substitute for local DIMMs (@sec-pooled-stacked).

#figure(
  {
    set text(size: 8.0pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto),
      align: (left, right, right),
      stroke: none,
      inset: (x: 3.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Memory tier (published MLC)], [Latency], [Bandwidth]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Emerald Rapids local DRAM], [111 ns], [246 GB/s],
      [Emerald Rapids remote DRAM], [193 ns], [120 GB/s],
      [CXL 1.1 expander (same socket)], [214–394 ns], [18–52 GB/s],
      [CXL 1.1 expander (remote socket)], [333–621 ns], [13–14 GB/s],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Published Intel Memory Latency Checker averages comparing local/remote server DRAM against four directly attached CXL 1.1 Type 3 memory expanders @liu-cxl-2024.],
) <tab-numa-cxl>

Every multicore transfer in this chapter assumed that the shared pages already sat backed in RAM. The moment a process allocates gigabytes of fresh virtual memory or reads files larger than physical RAM, the operating system kernel and storage stack step onto the critical path, where @sec-folios-faults traces page faults, mapped-file collapse, and asynchronous I/O.
