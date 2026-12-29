#import "../template.typ": (
  ink, heading-blue, rule-black, rule-muted, mp-cpu, mp-cache,
  mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-red,
  mp-block, mp-harrow, mp-varrow, mp-head,
)

= Multicore Coherence, Memory Ordering, and NUMA

Two cores each hold a copy of the same cache line. A counter in that line reads 7. Core 0 stores 8. What stops Core 1 from reading 7 out of its own L1 indefinitely?

== Keeping caches coherent across cores

Before Core 0 can change the line, it must obtain permission to write. The hardware invalidates Core 1's copy and waits for confirmation. Once Core 0 has permission, it can write the line repeatedly without sending another message. The next time Core 1 reads the counter, it must fetch a valid copy.

The rule applies to a whole line. Either one core may write it and no other core has a valid private copy, or any number of cores may read it and none may write. This _cache coherence_ protocol makes all cores agree on the order of writes to each location.

=== Four states for a cache line

Each private cache keeps the permissions for a line alongside its tag. One common protocol takes its name, _MESI_, from the initials of four states. A _Modified_ line is the only valid private copy and is dirty. An _Exclusive_ line is the only valid private copy and is clean. A _Shared_ line permits reads and may have copies in other caches. An _Invalid_ line cannot satisfy a load.

#figure(
  align(center)[
    #box(width: 240pt, height: 173pt)[
      #set text(font: "Libertinus Serif", size: 7.2pt, fill: ink)
      #set par(leading: 0.32em, justify: false)
      #let loc = heading-blue
      #let rem = mp-red
      #let bw = 52pt
      #let bh = 25pt
      #let by = 30pt
      #let iy = 122pt
      #let cm = 40pt
      #let cs = 120pt
      #let ce = 200pt
      #let dash = (paint: rem, thickness: 0.9pt, dash: (3pt, 2pt))
      #let lbl(x, y, w, a, col, body) = place(top + left, dx: x, dy: y, box(width: w, align(a, text(size: 7pt, fill: col, body))))

      // States
      #place(top + left, dx: cm - bw / 2, dy: by, mp-block(bw, bh, mp-cpu, [Modified], sub: [only copy, dirty], font-size: 7.6pt))
      #place(top + left, dx: cs - bw / 2, dy: by, mp-block(bw, bh, mp-pastel-blue, [Shared], sub: [read only], font-size: 7.6pt))
      #place(top + left, dx: ce - bw / 2, dy: by, mp-block(bw, bh, mp-pastel-green, [Exclusive], sub: [only copy, clean], font-size: 7.6pt))
      #place(top + left, dx: cm - bw / 2, dy: iy, mp-block(ce - cm + bw, 25pt, rgb("#e5e7eb"), [Invalid], sub: [no usable copy in this cache], font-size: 7.6pt))

      // E -> M over the top: silent local write
      #place(top + left, dx: ce, dy: 17pt, line(end: (0pt, by - 17pt), stroke: 0.9pt + loc))
      #place(top + left, dx: cm, dy: 17pt, line(end: (ce - cm, 0pt), stroke: 0.9pt + loc))
      #mp-varrow(cm, 17pt, by, both: false, col: loc, stroke-w: 0.9pt)
      #lbl(cm, 5.5pt, ce - cm, center, loc)[write without a message]

      // S -> M upgrade, M -> S remote read
      #mp-harrow(cs - bw / 2, by + 9pt, cm + bw / 2 + 2pt, both: false, col: loc, stroke-w: 0.9pt)
      #lbl(cm + bw / 2 - 4pt, by - 11pt, cs - cm - bw + 8pt, center, loc)[write\ upgrade]
      #place(top + left, dx: cm + bw / 2 + 2pt, dy: by + 19pt, line(end: (cs - cm - bw - 5pt, 0pt), stroke: dash))
      #mp-head(cs - bw / 2, by + 19pt, "right", col: rem)
      #lbl(cm + bw / 2 - 4pt, by + 21pt, cs - cm - bw + 8pt, center, rem)[read]

      // E -> S remote read
      #place(top + left, dx: cs + bw / 2 + 5pt, dy: by + 19pt, line(end: (ce - cs - bw - 5pt, 0pt), stroke: dash))
      #mp-head(cs + bw / 2 + 2pt, by + 19pt, "left", col: rem)
      #lbl(cs + bw / 2 - 4pt, by + 21pt, ce - cs - bw + 8pt, center, rem)[read]

      // Upward arrows acquire a copy. A remote writer invalidates it.
      #for (c, body) in (
        (cm, [ownership\ request]),
        (cs, [read with\ other\ holders]),
        (ce, [read as\ the sole\ holder]),
      ) {
        mp-varrow(c - 5pt, iy, by + bh + 2pt, both: false, col: loc, stroke-w: 0.9pt)
        lbl(c - 40pt, 65pt, 32pt, right, loc, body)
        place(top + left, dx: c + 5pt, dy: by + bh + 2pt, line(end: (0pt, iy - by - bh - 5pt), stroke: dash))
        mp-head(c + 5pt, iy, "down", col: rem)
        lbl(c + 8pt, 95pt, 32pt, left, rem)[ownership\ request]
      }

      // Legend
      #mp-harrow(12pt, 163pt, 34pt, both: false, col: loc, stroke-w: 0.9pt)
      #lbl(38pt, 159.5pt, 90pt, left, ink)[request by this core]
      #place(top + left, dx: 122pt, dy: 163pt, line(end: (19pt, 0pt), stroke: dash))
      #mp-head(144pt, 163pt, "right", col: rem)
      #lbl(148pt, 159.5pt, 92pt, left, ink)[request by another core]
    ]
  ],
  kind: image,
  caption: [MESI transitions for one line in a private cache. Eviction takes any valid copy to Invalid.],
) <fig-mesi>

Figure 5.1 traces the MESI states in one cache. Suppose the counter lies at physical address `0x123456A9C` and neither core has its line yet. Core 0 reads the counter and receives the line in the Exclusive state. It can change 7 to 8 without consulting another cache. The store changes the state to Modified.

Now Core 1 reads the counter. The next level still holds 7, so Core 0 must supply the line containing 8. In MESI it also updates the next level. Both cores now have Shared copies.

If Core 1 now wants to write, it already has the data. It sends an ownership request to _upgrade_ its permission. Core 0 marks its copy Invalid and acknowledges the request. Core 1 can now mark the line Modified without transferring any data. After the store, Core 1 must write the dirty line back if it evicts it.

Processors can add states to MESI to avoid needless write-backs or DRAM reads while keeping the same rule of one writer or many readers.

=== Finding the other copies

If a 64-core processor broadcast every ownership request to every other core, each request would force 63 caches to check their tags. A _directory_ alongside the L3 records which cores might hold each line. If only two cores have shared the line, the directory can send the writer's request to just the other core.

The directory may still list a core that discarded a clean line without giving notice. Sending that core an extra request costs time. Missing a core that still holds the line would let it keep reading stale data.

=== Coherence misses

When Core 0 next reads the counter, it misses because Core 1 invalidated its copy. This fourth kind of miss, a _coherence miss_, persists however large the cache is.

A non-inclusive L3 may lack the line entirely. Even if L3 holds a copy, the core with the Modified line has newer data. The directory directs the request to that core. On the same die such a handoff can take 80 to 280 cycles, compared with 45 to 80 for an L3 hit. A handoff between sockets can take longer than a local DRAM access.

== True sharing, false sharing, and atomic contention

=== Two counters on one line

Suppose two threads on separate cores each count their own events. Only the first thread accesses `counter_a`, and only the second accesses `counter_b`. In the following C declarations each counter occupies eight bytes.

#block(breakable: false)[
```c
#include <stdint.h>

struct packed {
  uint64_t counter_a;              // offset 0
  uint64_t counter_b;              // offset 8
};

struct padded {
  _Alignas(64) uint64_t counter_a; // offset 0
  _Alignas(64) uint64_t counter_b; // offset 64
};
```
]

Place `packed` on a 64-byte boundary. Both counters now occupy the same line, at offsets 0 and 8. When Core 0 writes `counter_a`, it needs the entire line in the Modified state. The next store to `counter_b` by Core 1 takes ownership back. The cores can exchange the line on every alternating store without ever accessing the same bytes. This is _false sharing_.

#figure(
  align(center)[
    #box(width: 240pt, height: 216pt)[
      #set text(font: "Libertinus Serif", size: 7.2pt, fill: ink)
      #set par(leading: 0.32em, justify: false)
      #let cw = 26pt // width of one 8-byte cell
      #let lx = 16pt
      #let cells(x, y, n, w, marks) = for i in range(n) {
        let m = marks.at(str(i), default: none)
        place(top + left, dx: x + i * w, dy: y, rect(width: w, height: 17pt, fill: if m == none { white } else { m.at(0) }, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, if m == none { [] } else { text(weight: "bold", size: 7.4pt, m.at(1)) })))
      }

      // (a) packed
      #place(top + left, dx: 0pt, dy: 0pt, text(size: 8pt, style: "italic")[Packed counters share one line.])
      #place(top + left, dx: 4pt, dy: 14pt, mp-block(80pt, 25pt, mp-cpu, [Core 0], sub: [increments a], font-size: 8pt))
      #place(top + left, dx: 156pt, dy: 14pt, mp-block(80pt, 25pt, mp-cpu, [Core 1], sub: [increments b], font-size: 8pt))
      #mp-harrow(87pt, 21pt, 154pt, both: false, col: mp-red, stroke-w: 0.9pt)
      #mp-harrow(156pt, 33pt, 88pt, both: false, col: mp-red, stroke-w: 0.9pt)
      #place(top + left, dx: 84pt, dy: 24pt, box(width: 72pt, align(center, text(size: 7pt, fill: mp-red)[ownership bounces])))
      #cells(lx, 67pt, 8, cw, ("0": (mp-pastel-tan, [a]), "1": (mp-pastel-blue, [b])))
      #place(top + left, dx: lx, dy: 67pt, rect(width: 8 * cw, height: 17pt, stroke: 1.1pt + mp-red))
      #mp-varrow(lx + cw / 2, 41pt, 67pt, both: false)
      #place(top + left, dx: 196pt, dy: 41pt, line(end: (0pt, 14pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: lx + 1.5 * cw, dy: 55pt, line(end: (196pt - lx - 1.5 * cw, 0pt), stroke: 0.8pt + rule-black))
      #mp-varrow(lx + 1.5 * cw, 55pt, 67pt, both: false)
      #for (i, t) in ((0, [0]), (1, [8]), (2, [16]), (8, [64])) {
        place(top + left, dx: lx + i * cw - 10pt, dy: 87pt, box(width: 20pt, align(center, text(size: 6.8pt, t))))
      }
      #place(top + left, dx: lx + 3 * cw, dy: 87pt, box(width: 4 * cw, align(center, text(size: 6.8pt)[byte offset in a 64-byte line])))

      #place(top + left, dx: 0pt, dy: 105pt, line(length: 240pt, stroke: (paint: rule-muted, thickness: 0.5pt, dash: "dashed")))

      // (b) padded
      #place(top + left, dx: 0pt, dy: 112pt, text(size: 8pt, style: "italic")[Padded counters each occupy a separate line.])
      #for (x, name, sub, col, l) in (
        (4pt, [Core 0], [increments a], mp-pastel-tan, [a]),
        (128pt, [Core 1], [increments b], mp-pastel-blue, [b]),
      ) {
        place(top + left, dx: x + 14pt, dy: 126pt, mp-block(80pt, 25pt, mp-cpu, name, sub: sub, font-size: 8pt))
        cells(x, 172pt, 8, 13.5pt, ("0": (col, l)))
        place(top + left, dx: x, dy: 172pt, rect(width: 108pt, height: 17pt, stroke: 1.1pt + heading-blue))
        place(top + left, dx: x + 54pt, dy: 153pt, line(end: (0pt, 8pt), stroke: 0.8pt + rule-black))
        place(top + left, dx: x + 6.75pt, dy: 161pt, line(end: (47.25pt, 0pt), stroke: 0.8pt + rule-black))
        mp-varrow(x + 6.75pt, 161pt, 172pt, both: false)
        place(top + left, dx: x + 14pt, dy: 192pt, box(width: 80pt, align(center, text(size: 6.8pt, fill: heading-blue)[stays Modified])))
      }
      #place(top + left, dx: 0pt, dy: 192pt, text(size: 6.8pt)[0])
      #place(top + left, dx: 108pt, dy: 192pt, box(width: 24pt, align(center, text(size: 7.2pt)[64])))
      #place(top + left, dx: 218pt, dy: 192pt, box(width: 22pt, align(right, text(size: 6.8pt)[128])))
      #place(top + left, dx: 0pt, dy: 205pt, box(width: 240pt, align(center, text(size: 7pt)[Each cell represents eight bytes.])))
    ]
  ],
  kind: image,
  caption: [Moving the second counter from byte 8 to byte 64 stops the transfers between writers.],
) <fig-false-sharing>

In `padded`, `_Alignas(64)` puts each counter at the start of its own line, as Figure 5.2 shows. Each core can keep its line Modified in L1. The structure grows from 16 bytes to 128, and a later scan of the counters must fetch a line per value. Reserve padding for fields that cause repeated transfers.

A single writer can cause false sharing too. Put a frequently updated statistics counter beside a configuration flag that all cores read. Each update invalidates any copies the readers have fetched. Their next reads miss even though the flag never changed. Moving the counter to a separate line lets the readers keep their copies of the flag across updates.

=== Two threads updating the same counter

If both threads count events in the same variable, padding cannot separate their writes. This is _true sharing_. It also poses a correctness problem. At the machine level, an ordinary increment consists of a load, an addition and a store. If both cores load 7 before either stores, both can store 8. The program has lost one increment even though the cores agree on the order of the stores.

An _atomic read-modify-write_ makes the entire update indivisible. Two atomic increments take the count from 7 to 8 and then to 9.

=== The cost of contention

Suppose one core can complete an atomic addition every 20 cycles on a line it owns in L1. At 4 GHz that is 5 ns per addition. Now let 32 cores increment the same counter. If 240 cycles elapse between successive completions, including the transfer of ownership, the interval is 60 ns. The rates are

$ R_"one core" &= 1 / (5 "ns") = "200 million/s" \ R_"32 cores" &= 1 / (60 "ns") approx "16.7 million/s." $

The combined rate of all 32 cores is one twelfth of the rate of one core working alone. If a core completes several additions before handing the line over, those additions share the cost of the transfer.

A _compare-and-swap_ compares the current value with an expected value and replaces it only if they match. The comparison and replacement form one atomic operation. To increment 7, a thread asks to replace 7 with 8. If another thread has already raised the count to 8, the comparison fails. The thread must try again, this time asking to replace 8 with 9. Under contention a loop can spend several attempts on one increment. An atomic add avoids this software retry loop.

For statistics that can lag behind the events, each thread can count locally and add its subtotal to the shared counter once per 1,000 events. This cuts the number of shared updates by a factor of 1,000. If the total matters only after the threads finish, each can report its count once.

== Store buffers and memory ordering

MESI orders writes to one location. A program that writes a message and then sets a flag needs an additional guarantee about the order in which another core sees two different locations.

=== Why stores wait in a buffer

A store can wait hundreds of cycles for write permission. The core records the address and data in a private queue, the _store buffer_, and continues executing. When the line arrives with write permission, the core can drain the store into L1.

If the same thread stores 1 to `x` and immediately reads `x`, it must get the new value in the absence of another writer. The core can supply the bytes from the newest matching buffered store. This is _store forwarding_. Other cores cannot read that buffer.

=== How both loads can read zero

In Figure 5.3, `x` and `y` start at zero on separate lines. Each core has Shared copies of both lines. Core 0 stores 1 to `x` and then reads `y` into `r0`. Core 1 stores 1 to `y` and then reads `x` into `r1`. The figure shows machine operations. In C11 the test uses _relaxed_ atomic accesses, which keep each access indivisible without ordering accesses to the other variable.

#figure(
  align(center)[
    #box(width: 240pt, height: 149pt)[
      #set text(font: "Libertinus Serif", size: 7.2pt, fill: ink)
      #set par(leading: 0.32em, justify: false)
      #let dash = (paint: mp-red, thickness: 0.85pt, dash: (3pt, 2pt))
      #for (x, core, st, ld, left-cell, right-cell) in (
        (0pt, [Core 0], [x = 1], [r0 = y], [x = 0], [y = 0]),
        (128pt, [Core 1], [y = 1], [r1 = x], [y = 0], [x = 0]),
      ) {
        // Program on the core
        place(top + left, dx: x, dy: 0pt, mp-block(110pt, 14pt, mp-cpu, core, font-size: 8pt, shadow: false))
        place(top + left, dx: x, dy: 14pt, rect(width: 55pt, height: 17pt, fill: mp-pastel-tan, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon)[#text(font: "DejaVu Sans Mono", size: 6.6pt, st)]))
        place(top + left, dx: x + 55pt, dy: 14pt, rect(width: 55pt, height: 17pt, fill: mp-pastel-tan, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon)[#text(font: "DejaVu Sans Mono", size: 6.6pt, ld)]))

        // Each store waits in the buffer while the other load reads L1.
        mp-varrow(x + 27.5pt, 31pt, 49pt, both: false)
        place(top + left, dx: x + 1pt, dy: 49pt, mp-block(53pt, 25pt, mp-cache, [Store buffer], sub: st, font-size: 7.7pt, shadow: false))
        mp-varrow(x + 82.5pt, 112pt, 31pt, both: false, col: heading-blue, stroke-w: 0.9pt)
        place(top + left, dx: x + 86pt, dy: 54pt, text(size: 7.4pt, fill: heading-blue)[reads\ 0])
        place(top + left, dx: x + 27.5pt, dy: 74pt, line(end: (0pt, 35pt), stroke: dash))
        mp-head(x + 27.5pt, 112pt, "down", col: mp-red)
        place(top + left, dx: x + 32pt, dy: 84pt, text(size: 7.4pt, fill: mp-red)[writes later])
        for (dx, val) in ((0pt, left-cell), (55pt, right-cell)) {
          place(top + left, dx: x + dx, dy: 112pt, rect(width: 55pt, height: 16pt, fill: mp-pastel-blue, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, text(font: "DejaVu Sans Mono", size: 7pt, val))))
        }
        place(top + left, dx: x, dy: 128pt, mp-block(110pt, 16pt, mp-cache, [L1 before either store], font-size: 7.6pt, shadow: false))
      }
    ]
  ],
  kind: image,
  caption: [Both loads can read 0 while both stores wait in their cores' store buffers.],
) <fig-store-buffer>

Try arranging the four operations in a single sequence that respects each core's program order. The last operation must be a load. Both stores precede it, so at least one load must return 1.

Yet on x86-64 and ARM64 both loads can return 0. Each store waits in its own buffer while the following load reads the other variable from L1. Both loads can finish before either store becomes visible to the other core. Both cores agree that `x` changed from 0 to 1 and that `y` did too.

=== What x86-64 and ARM64 guarantee

For ordinary accesses to cached memory, x86-64 keeps stores in order with other stores and loads in order with other loads. A load may pass an earlier store to a different address, as in the two-zero test. ARM64 also allows independent stores to different addresses to become visible out of order, and independent loads to complete out of order.

Consider the message again. The producer stores the length and then sets `ready`. The consumer waits for `ready` and then reads the length. With ordinary machine loads and stores in that order, x86-64 preserves both pairs. On ARM64 the consumer can see the new flag and the old length.

=== Synchronizing in C11

Use a mutex to protect shared state. Only one thread at a time can hold the mutex. Locking it performs an _acquire_, and unlocking it performs a _release_. A thread that takes the same mutex after the writer releases it sees the writer's changes. Most code that uses a mutex needs no explicit atomic operations on the protected data.

C11 calls two accesses to the same memory location _conflicting_ if at least one writes. A _data race_ occurs when two threads make conflicting accesses, at least one access is non-atomic, and neither happens before the other. The program then has undefined behavior. Using the same mutex for both accesses establishes the required order. Declaring a variable `volatile` does not.

For one-way publication, the producer can use a release store to an atomic flag and the consumer can use an acquire load. In this C11 example, `ready` has type `atomic_int` from `<stdatomic.h>` and starts at zero. The producer publishes the message once and leaves it unchanged afterward.

#block(breakable: false)[
```c
#include <stdatomic.h>

// producer
msg.length = 40;
atomic_store_explicit(&ready, 1,
                      memory_order_release);

// consumer
while (!atomic_load_explicit(
    &ready, memory_order_acquire)) {
  /* wait */
}
use(msg.length);
```
]

When the acquire load reads the 1 written by the release store, the write to `msg.length` happens before the consumer reads it. Making both flag operations relaxed would leave those two non-atomic accesses to `msg.length` unordered, a data race. An independent event counter that publishes no other data can use relaxed atomic additions.

Ordinary x86-64 loads and stores already provide the hardware ordering for this acquire and release. ARM64 requires explicit ordering instructions. Code that omits synchronization can pass every test on an x86-64 laptop and fail silently on an ARM64 server. On either machine the compiler can also reorder plain accesses when the program has a data race.

The two-zero test has no such handoff when both loads read the initial values. Release stores and acquire loads alone still permit that outcome in C11. When all threads must agree on one order for the atomic operations, use _sequentially consistent_ atomics, the C11 default. If all four operations use that ordering, the last load must see 1. A sequence of such operations can still interleave with another thread's work. Protect the whole sequence with a mutex if it must be indivisible.

== Memory placement on a server

Move a thread to another socket and leave its pages in place. A load that misses in every cache may now have to cross the link between sockets to reach DRAM. This dependence on the location of the core and the memory is _non-uniform memory access_ (NUMA).

Table 5.1 separates the wait for one line from the rate at which many requests can complete together. It includes memory attached over _Compute Express Link_ (CXL), which the processor can access with ordinary loads and stores.

#figure(
  {
    set text(size: 8pt)
    table(
      columns: (1fr, auto, auto, auto),
      inset: (x: 3.6pt, y: 3pt),
      align: (left, right, right, right),
      table.header(
        [*Source*], [*ns*], [*Cycles*], [*GB/s*],
      ),
      table.cell(colspan: 4, align: left)[Cache hits, peak read rate per core],
      [Local L1], [1–1.3], [4–5], [256–512],
      [Local L3], [11–20], [45–80], [20–120],
      table.cell(colspan: 4, align: left)[Dirty line handoff, latency for one line],
      [Same die], [20–70], [80–280], [],
      [Other chiplet], [80–150], [320–600], [],
      [Other socket], [150–250], [600–1,000], [],
      table.cell(colspan: 4, align: left)[DRAM, peak rate per socket or link direction],
      [Local, per socket], [75–120], [300–480], [300–600],
      [Remote, per direction], [140–220], [560–880], [100–250],
      table.cell(colspan: 4, align: left)[Expansion memory, measured rate per device],
      [CXL expander], [180–350], [720–1,400], [18–52],
    )
  },
  caption: [Latency and bandwidth ranges across server designs. Cycle counts use a 4 GHz clock.],
) <tab-numa-latency>

Following a chain of pointers exposes the latency of each remote access. Scanning an array with many threads can exhaust the bandwidth of the link.

=== Nodes within a socket

Linux groups cores and memory by distance into NUMA nodes. A single socket with twelve memory channels can appear as one node or as four nodes with three channels each. In the first case, the hardware can spread traffic across all twelve channels. In the second, an allocation confined to one node can use just its three nearby channels.

Linux reports the nodes and their relative distances through `numactl --hardware`. A local distance of 10 and a remote distance of 21 express the firmware's estimate of the relative costs. To predict elapsed time, use measured latencies and bandwidths for the paths the program uses.

=== A two-socket scan and first touch

On a two-socket server, let each socket form one NUMA node. Threads on each node scan half of a 256 GiB array. The twelve memory channels per socket deliver 38.4 GB/s apiece, for a peak of 460.8 GB/s per socket. The link carries 200 GB/s in each direction. With each half on its reader's node, both sockets serve 128 GiB in parallel. At peak rates the lower bound on scan time is

$ T_"split" >= (128 "GiB") / (460.8 "GB/s") approx 0.30 "s." $

If every page resides on node 0, that socket's channels must supply all 256 GiB. Half of it must also cross the link to node 1. These transfers can overlap, so the slower one sets the lower bound.

$ T_"channels" &>= (256 "GiB") / (460.8 "GB/s") approx 0.60 "s" \ T_"link" &>= (128 "GiB") / (200 "GB/s") approx 0.69 "s." $

Even at peak rates the scan takes at least 0.69 s because of the link. Now give both placements the same sustained channel efficiency, 65 to 85 percent of peak. The split placement needs 0.35 to 0.46 s of DRAM service. Putting all pages on node 0 doubles that time to 0.70 to 0.92 s, even if the link sustains 200 GB/s.

A single initialization loop can cause the second placement. By default, Linux tries to allocate a fresh anonymous page on the NUMA node of the core that first writes it. If one thread fills the array on node 0 before the others start, that thread chooses the placement for both halves. Under this _first-touch_ policy, each worker should initialize the range it will scan.

The scheduler can later move a worker without moving its pages. A program can bind workers to their nodes, or Linux can migrate pages toward the threads that use them through automatic NUMA balancing. When local memory runs short, the kernel may allocate on another node.

=== Memory over CXL

A CXL expander has its own DRAM and memory controller. Linux can expose it as a NUMA node with memory and no cores. Keeping frequently accessed data local leaves the extra capacity for data the program visits less often.

Access to CXL memory can take 180 to 350 ns. At 200 ns, a load takes twice as long as a 100 ns read from local server DRAM. A 10 µs flash read takes 50 times as long as that 200 ns load. In tests of four CXL 1.1 expanders, #link("https://arxiv.org/abs/2409.14317")[Liu and colleagues] measured 18 to 52 GB/s per device, a fraction of the bandwidth of a socket's local channels.

The first write to a newly allocated page without a frame raises a page fault. What does the kernel do next, and why can it take a microsecond or as long as the drive needs to answer?
