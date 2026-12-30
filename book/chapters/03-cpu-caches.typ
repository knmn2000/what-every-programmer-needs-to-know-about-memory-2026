#import "../memfig.typ": *

#let _load-rows(rows, core, metric, variant: none) = {
  rows
    .slice(1)
    .filter(r => r.at(2) == core and r.at(6) == metric and (variant == none or r.at(3) == variant))
    .map(r => (
      variant: r.at(3),
      x: float(r.at(5)),
      median: float(r.at(9)),
      q1: float(r.at(10)),
      q3: float(r.at(11)),
    ))
    .sorted(key: r => r.x)
}

#let _b1-p = _load-rows(csv("../../artifacts/host_a/b1-latency-staircase.summary.csv"), "pcore", "load_latency")
#let _b2-step = _load-rows(csv("../../artifacts/host_a/b2-mlp-chains.summary.csv"), "pcore", "chain_step")
#let _b1-256m = _b1-p.find(r => int(r.x) == 268435456).median
#let _b3-csv = csv("../../artifacts/host_a/b3-set-conflicts.summary.csv")
#let _b3-16-all = _load-rows(_b3-csv, "pcore", "access_time", variant: "lines-16")
#let _b3-32-all = _load-rows(_b3-csv, "pcore", "access_time", variant: "lines-32")
#let _is-pow2(n) = (64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768).contains(int(n))
#let _b3-16-p2 = _b3-16-all.filter(r => _is-pow2(r.x))
#let _b3-32-p2 = _b3-32-all.filter(r => _is-pow2(r.x))
#let _b3-32-pad = _b3-32-all.filter(r => (4160, 8256, 16448).contains(int(r.x)))
#let _b4-csv = csv("../../artifacts/host_a/b4-copy-bandwidth.summary.csv")
#let _b4(v) = _load-rows(_b4-csv, "pcore", "copy_bandwidth", variant: v)

= CPU Caches

On Host A, a load served by the first-level (L1) cache takes about one nanosecond, whereas a load that has to fetch data from DRAM takes more than a hundred.

== Locality, the cache hierarchy, and hybrid cores <sec-cache-hierarchy>

Suppose a thread repeatedly reads 1.5~MiB of data. In our reference model, that working set fits inside the private 2~MiB second-level (L2) cache of a performance core (P-core). If the operating system moves the thread to an efficiency core, it shares a 4~MiB L2 with three other cores (@fig-hybrid-topology). When all four run the same code on separate data, they need 6~MiB between them and evict lines before reusing them. Sharing reduces bandwidth as well as capacity: on an Intel Core i7-1260P, one efficiency core sustained #box[100 GB/s] from its cluster's 2~MB L2, whereas all four together reached #box[175 GB/s], roughly #box[44 GB/s] each @bakhvalov-2024. On Host A, five P-cores share 16~MiB of L2 and six efficiency cores share 4~MiB. On both processors, the cache capacity and bandwidth available to a thread depend on which core runs it and what else shares that cache.

#figure(
  mf-canvas(240pt, 128pt)[
    // Left side: two P-cores with private L2 caches
    #mf-at(0pt, 0pt, mf-node(50pt, 24pt, [P-core 0], sub: [L1i, L1d]))
    #mf-at(56pt, 0pt, mf-node(50pt, 24pt, [P-core 1], sub: [L1i, L1d]))
    #mf-at(0pt, 38pt, mf-node(50pt, 24pt, [Private L2], sub: [2 MiB]))
    #mf-at(56pt, 38pt, mf-node(50pt, 24pt, [Private L2], sub: [2 MiB]))

    // Right side: four E-cores sharing one L2 (accented)
    #mf-at(124pt, 0pt, rect(
      width: 116pt,
      height: 24pt,
      inset: 0pt,
      fill: mf-bg-white,
      stroke: mf-stroke-w + mf-stroke,
    )[
      #for i in range(4) {
        if i > 0 {
          place(top + left, dx: i * 29pt, dy: 0pt, line(end: (0pt, 24pt), stroke: mf-stroke-w + mf-stroke))
        }
        place(top + left, dx: i * 29pt, dy: 0pt, box(width: 29pt, height: 24pt, align(center + horizon)[
          #set par(leading: 0.3em, justify: false)
          #text(size: 7.4pt, weight: "bold", fill: mf-stroke)[E#i]
          #linebreak()
          #text(size: 6.4pt, fill: mf-muted)[L1]
        ]))
      }
    ])
    #mf-at(124pt, 38pt, mf-node(116pt, 24pt, [Shared E-cluster L2], sub: [4 MiB across 4 cores], accent: true))

    // Connectors: cores to L2
    #mf-ortho(25pt, 24pt, 25pt, 38pt, arrow: "both")
    #mf-ortho(81pt, 24pt, 81pt, 38pt, arrow: "both")
    #for i in range(4) {
      let cx = 124pt + i * 29pt + 14.5pt
      mf-ortho(cx, 24pt, cx, 38pt, arrow: "both", accent: true)
    }

    // Shared L3 across bottom
    #mf-at(0pt, 88pt, mf-node(240pt, 26pt, [Shared L3], sub: [non-inclusive slices; shared by P-cores and E-cores], neutral: true))

    // Interconnect bus label and connectors: L2 to L3
    #mf-ortho(25pt, 62pt, 25pt, 88pt, arrow: "both")
    #mf-ortho(81pt, 62pt, 81pt, 88pt, arrow: "both")
    #mf-ortho(182pt, 62pt, 182pt, 88pt, arrow: "both")
    #mf-at(103pt, 71pt, box(fill: white, inset: (x: 2pt, y: 0.5pt), text(size: 6.8pt, style: "italic", fill: mf-muted)[interconnect]))

    // Bottom DRAM note
    #mf-at(0pt, 118pt, box(width: 240pt, align(center, text(size: 6.8pt, fill: mf-muted)[to memory controller and DRAM])))
  ],
  kind: image,
  caption: [In the reference model, each P-core has a private L2 while four efficiency cores share one L2, and both groups use the same third-level (L3) cache.],
) <fig-hybrid-topology>

A loop that sums 4-byte integers illustrates the two forms of data reuse that caches exploit.

#block(breakable: false, mf-code[
```c
long sum = 0;
for (size_t i = 0; i < n; i++) {
    sum += a[i];  // 4-byte int
}
```
])

In the reference model, the first load misses every cache and waits 300 cycles for DRAM. Because the cache transfers a 64-byte line holding 16 elements, the next 15 loads hit in L1 at 4 cycles each, giving an average memory access time (AMAT) of #box($(300 + 15 times 4) \/ 16 = 22.5$) cycles per element when counted in sequence. Accessing nearby addresses in quick succession is spatial locality, and returning to the same addresses soon is temporal locality: if the loop sums the array again while its lines remain in L1, every element takes 4 cycles.

Hardware fills the cache automatically. A program with the machine to itself can achieve predictable latency by copying data explicitly into a scratchpad, a small fast memory managed by software. A library such as a sorter, however, cannot know how much fast memory the next machine contains or how much its caller already occupies. With a cache, the same binary stays correct at any capacity, and only its speed changes.

Building a single large L1 to absorb the 1.5~MiB working set looks appealing until you look at the physics of SRAM. Reading an SRAM array requires driving a wire across a row and sensing the wires running down its columns. A larger array has longer wires with more capacitance, raising the latency and energy of every access, including loads that a small L1 would serve in 4 cycles. The reference model's 2~MiB L2 takes 14 to 17 cycles. An L1 of that size would face similar wire delay, so designers place a small array next to the core and back it with larger, slower levels.

In @plt-latency-staircase, a benchmark follows a single randomized cycle of pointers through successively larger buffers so that each load supplies the address of the next and no shorter cycle traps the walk inside a smaller cache @slotin-hpc. Latency stays nearly constant across sizes that fit within a given cache, then climbs once only part of the buffer fits and a growing share of loads has to fetch from the next slower level.

#figure(
  mf-plot(
    (
      (
        label: [Host A P-core],
        points: _b1-p.map(r => (r.x / 1024.0, r.median)),
        accent: true,
        label-at: 25,
        label-pos: "below",
      ),
    ),
    x-label: [Working-set size (log scale)],
    y-label: [Latency (ns, log scale)],
    x-log: true,
    y-log: true,
    width: 504pt,
    height: 158pt,
    x-range: (3.2, 650000.0),
    y-range: (0.8, 160.0),
    x-ticks: (
      (4, [4 KiB]),
      (32, [32 KiB]),
      (128, [128 KiB]),
      (1024, [1 MiB]),
      (16384, [16 MiB]),
      (131072, [128 MiB]),
      (524288, [512 MiB]),
    ),
    y-ticks: (
      (1, [1]),
      (2, [2]),
      (5, [5]),
      (10, [10]),
      (20, [20]),
      (50, [50]),
      (100, [100]),
    ),
    knees: (
      (x: 128, label: [L1 data, 128 KiB]),
      (x: 16384, label: [L2 16 MiB]),
    ),
  ),
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Random pointer chase on a Host A P-core with nodes spaced 128 bytes apart (median of 11 runs). The interquartile range is 21--47% of the median from 8 to 32 MiB and at most 15% elsewhere.],
) <plt-latency-staircase>

On Host A, the first plateau sits near 1.05~ns, about 4.2 cycles, and ends at the 128~KiB L1 data cache. L2 latency is 5.75~ns at 512~KiB and 6.41~ns at 2~MiB, but rises well before the nominal 16~MiB limit, reaching 11.5~ns at 8~MiB, 31.3~ns at 12~MiB and 67.2~ns at 16~MiB. Address translation may account for part of that rise (@sec-tlb-reach), though set conflicts, shared occupancy, and replacement behavior can produce a similar climb without translation pressure. On the same Core i7-1260P with huge pages enabled, latency began rising at 15~MB of an 18~MB L3 @bakhvalov-2024. Either way, leave several mebibytes of margin when sizing a working set for this L2. From 24~MiB up, loads take 101 to 113~ns, with no separate step between L2 and DRAM (@tab-cache-levels).

#figure(
  {
    set text(size: 8.6pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (58pt, 91pt, 91pt),
      align: (left, left, left),
      stroke: none,
      inset: (x: 4pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([], [Reference model], [Host A (M3 Pro)]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [P-core L1 data], [32 or 48 KiB \ 4--5 cycles], [128 KiB \ 1.05 ns],
      [P-core L2], [2 MiB per core \ 14--17 cycles], [16 MiB per 5 cores \ 5.75--6.41 ns],
      [E-core L2], [4 MiB per 4 cores], [4 MiB per 6 cores \ varies with QoS clock],
      [L3], [32 MiB shared \ 45--80 cycles], [none reported],
      [DRAM], [300 cycles (75 ns)], [101--113 ns],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Reference-model values alongside cache capacities reported by Host A and latencies measured on a P-core.],
) <tab-cache-levels>

Size a hot working set well below its share of the smallest L2 on which it may run. That share depends on the running system: with simultaneous multithreading, two hardware threads on one core also share its L1 and L2, though Host A reports one thread per core. Processor manuals describe a core microarchitecture @intel-opt @amd-sog-zen4, whereas only the running machine reports how many cores share each cache, so probe the topology at run time as @app-testbeds does.

Exceeding cache capacity slows a program without producing an error at any specific instruction, so benchmark with the working-set size and concurrent workload expected in production rather than on an idle machine with small inputs. Data read once and discarded need no space for temporal reuse, since spatial locality already amortizes each line fetch. Capacity is also only an upper bound: an address restricts a line to a small subset of slots, so a working set smaller than the cache can still miss.

== From an address to a set <sec-address-to-set>

The 32 KiB cache from @sec-cache-hierarchy holds 512 lines of 64 bytes each. Searching them sequentially cannot finish in the 4 to 5 cycles allowed for an L1 hit, and comparing all 512 in parallel would require 512 comparators drawing power on every load. Instead, the address selects one row of storage, called a set, and the cache searches only the slots in that set, called ways.

In an 8-way L1 data cache, each set holds 8 × 64 bytes, so 32 KiB / (8 × 64 B) gives 64 sets. With 48 KiB and 12 ways, 48 KiB / (12 × 64 B) is also 64. The extra capacity adds ways to each set rather than adding sets, so an address that selects set 42 in the 32 KiB cache selects set 42 in the 48 KiB cache as well.

Because both the line size and the set count are powers of two, a fixed group of address bits selects the set. For the 4-byte load in @fig-address-slice, the 48-bit physical address is `0x123456A9C`.

- Bits 5 to 0 are the line offset. `0x123456A9C` mod 64 is 28, so the load reads bytes 28 through 31 of the line starting at `0x123456A80`.
- Bits 11 to 6 are the set index. $floor(#raw("0x123456A9C") thin \/ thin 64) mod 64$ is 42.
- Bits 47 to 12 are the tag. $floor(#raw("0x123456A9C") thin \/ thin 4096)$ is `0x123456`. One line in every 4 KiB of memory maps to set 42, and the tag records which one a way holds.

#figure(
  mf-canvas(504pt, 178pt)[
    #let gx = 56pt
    #let cw = 36pt
    // Top: 48-bit physical address bytefield (x = 92..468pt, width = 376pt)
    // Tag [47..12] = 196pt (92..288), Set [11..6] = 90pt (288..378), Offset [5..0] = 90pt (378..468)
    #mf-at(92pt, 0pt, mf-bytefield(
      (
        (name: [Tag], hi: 47, lo: 12, value: [0x123456]),
        (name: [Set index], hi: 11, lo: 6, value: [42], accent: true),
        (name: [Offset], hi: 5, lo: 0, value: [28], neutral: true),
      ),
      total-width: 376pt,
      row-height: 22pt,
      min-width: 90pt,
    ))

    // Wire 1 (Tag): from bottom of Tag (x=190, y=41) left along y=46 to far-left rail x=10,
    // straight down to comparator input bus at y=139, touching Way 0 and feeding all 8 comparators.
    #mf-ortho(190pt, 41pt, 190pt, 46pt, arrow: false)
    #mf-ortho(190pt, 46pt, 10pt, 46pt, arrow: false)
    #mf-ortho(10pt, 46pt, 10pt, 139pt, arrow: false)
    #mf-ortho(10pt, 139pt, 62pt, 139pt, arrow: true)
    #for w in range(7) {
      let lx = gx + w * cw + 30pt
      place(top + left, line(start: (lx, 139pt), end: (lx + 12pt, 139pt), stroke: 0.5pt + mf-stroke))
    }
    #mf-at(0pt, 72pt, box(width: 9pt, height: 54pt, align(center + horizon, rotate(-90deg, reflow: true, text(size: 6.4pt, fill: mf-muted)[tag 0x123456]))))

    // Wire 2 (Set index, ACCENT): from bottom of Set index (x=333, y=41) -> right to x=394 -> Set Decoder
    #mf-ortho(333pt, 41pt, 333pt, 46pt, arrow: false, accent: true)
    #mf-ortho(333pt, 46pt, 394pt, 46pt, arrow: false, accent: true)
    #mf-ortho(394pt, 46pt, 394pt, 73pt, arrow: true, accent: true)

    // Wire 3 (Offset): from bottom of Offset (x=423, y=41) -> right to x=474 -> Byte Mux
    #mf-ortho(423pt, 41pt, 423pt, 46pt, arrow: false)
    #mf-ortho(423pt, 46pt, 474pt, 46pt, arrow: false)
    #mf-ortho(474pt, 46pt, 474pt, 128pt, arrow: true)

    // 2D Set x Way Cache Array: x = 56..344pt (8 ways x 36pt = 288pt), row labels x = 18..54pt
    // Way column headers
    #for w in range(8) {
      mf-at(gx + w * cw, 50pt, box(width: cw, height: 10pt, align(center + horizon, text(size: 6.5pt, weight: "bold", fill: mf-muted)[Way #w])))
    }

    // Row helper: y, label, active (accent), ellipsis
    #let row-y = (61pt, 73pt, 83pt, 100pt, 110pt)
    // Set 0 (y = 61..73, h = 12)
    #mf-at(16pt, 61pt, box(width: 37pt, height: 12pt, align(right + horizon, text(size: 6.6pt, fill: mf-muted)[Set 0])))
    #for w in range(8) {
      mf-at(gx + w * cw, 61pt, rect(width: cw, height: 12pt, inset: 0pt, fill: mf-bg-white, stroke: 0.5pt + mf-grid, align(center + horizon, text(size: 6pt, fill: mf-muted)[tag | 64 B])))
    }
    // Ellipsis (y = 73..83, h = 10)
    #mf-at(16pt, 73pt, box(width: 37pt, height: 10pt, align(right + horizon, text(size: 6.5pt, fill: mf-muted)[...])))
    #mf-at(gx, 73pt, box(width: 288pt, height: 10pt, align(center + horizon, text(size: 6.5pt, fill: mf-muted)[sets 1 through 41])))

    // ACCENTED ROW: Set 42 (y = 83..99, h = 16)
    #mf-at(16pt, 83pt, box(width: 37pt, height: 16pt, align(right + horizon, text(size: 6.9pt, weight: "bold", fill: mf-accent)[Set 42])))
    #for w in range(8) {
      let hit = w == 3
      mf-at(gx + w * cw, 83pt, rect(
        width: cw,
        height: 16pt,
        inset: 0pt,
        fill: if hit { mf-accent-fill } else { mf-bg-neutral },
        stroke: (if hit { 0.9pt } else { 0.6pt }) + mf-accent,
        align(center + horizon)[
          #if hit {
            text(font: mf-mono, size: 5.5pt, weight: "bold", fill: mf-accent)[0x123456]
            linebreak()
            text(size: 5.5pt, fill: mf-accent)[hit (64 B)]
          } else {
            text(size: 5.8pt, fill: mf-stroke)[tag | 64 B]
          }
        ],
      ))
    }

    // Ellipsis (y = 99..109, h = 10)
    #mf-at(16pt, 99pt, box(width: 37pt, height: 10pt, align(right + horizon, text(size: 6.5pt, fill: mf-muted)[...])))
    #mf-at(gx, 99pt, box(width: 288pt, height: 10pt, align(center + horizon, text(size: 6.5pt, fill: mf-muted)[sets 43 through 62])))

    // Set 63 (y = 109..121, h = 12)
    #mf-at(16pt, 109pt, box(width: 37pt, height: 12pt, align(right + horizon, text(size: 6.6pt, fill: mf-muted)[Set 63])))
    #for w in range(8) {
      mf-at(gx + w * cw, 109pt, rect(width: cw, height: 12pt, inset: 0pt, fill: mf-bg-white, stroke: 0.5pt + mf-grid, align(center + horizon, text(size: 6pt, fill: mf-muted)[tag | 64 B])))
    }

    // Outer frame around the 2D cache array
    #mf-at(gx, 61pt, rect(width: 288pt, height: 60pt, fill: none, stroke: mf-stroke-w + mf-stroke))

    // Set Decoder box on the right of the array (x = 360..428, y = 73..109)
    #mf-at(360pt, 73pt, mf-node(68pt, 36pt, [Set Decoder], sub: [1 of 64 rows], accent: true, font-size: 7.2pt))
    #mf-ortho(360pt, 91pt, 344pt, 91pt, arrow: true, accent: true)

    // Parallel Tag Comparators row below the array (y = 131..147)
    #for w in range(8) {
      let cx = gx + w * cw + 18pt
      let hit = w == 3
      mf-ortho(cx, 121pt, cx, 131pt, arrow: true, accent: hit)
      mf-at(gx + w * cw + 6pt, 131pt, rect(
        width: 24pt,
        height: 16pt,
        inset: 0pt,
        fill: if hit { mf-accent-fill } else { mf-bg-white },
        stroke: (if hit { 0.8pt } else { 0.55pt }) + (if hit { mf-accent } else { mf-stroke }),
        align(center + horizon, text(size: 6.4pt, weight: if hit { "bold" } else { "regular" }, fill: if hit { mf-accent } else { mf-stroke })[=?]),
      ))
    }
    #mf-at(10pt, 150pt, box(width: 44pt, align(right, text(size: 6.3pt, fill: mf-muted)[8 parallel \ compares])))

    // Collector bus from comparators into Way Mux (x = 360..428, y = 128..154)
    #for w in range(8) {
      let cx = gx + w * cw + 18pt
      let hit = w == 3
      place(top + left, line(start: (cx, 147pt), end: (cx, 159pt), stroke: (if hit { 0.8pt } else { 0.5pt }) + (if hit { mf-accent } else { mf-stroke })))
    }
    #place(top + left, line(start: (gx + 18pt, 159pt), end: (394pt, 159pt), stroke: 0.6pt + mf-stroke))
    #place(top + left, line(start: (gx + 3 * cw + 18pt, 159pt), end: (394pt, 159pt), stroke: 0.9pt + mf-accent))
    #mf-ortho(394pt, 159pt, 394pt, 154pt, arrow: true, accent: true)
    #mf-at(gx + 3 * cw - 4pt, 162pt, box(width: 96pt, align(center, text(size: 6.4pt, weight: "bold", fill: mf-accent)[Way 3 matches (hit)])))

    // Way Mux -> Byte Mux -> CPU word
    #mf-at(360pt, 128pt, mf-node(68pt, 26pt, [Way Mux], sub: [selects 64 B], font-size: 7.2pt))
    #mf-ortho(428pt, 141pt, 444pt, 141pt, arrow: true, accent: true)
    #mf-at(444pt, 128pt, mf-node(60pt, 26pt, [Byte Mux], sub: [bytes 28–31], neutral: true, font-size: 7.2pt))
    #mf-ortho(474pt, 154pt, 474pt, 167pt, arrow: true, accent: true)
    #mf-at(432pt, 168pt, box(width: 72pt, align(center, text(size: 6.5pt, weight: "bold", fill: mf-stroke)[4-byte load])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Set-associative lookup in a 32 KiB, 8-way L1 data cache for physical address `0x123456A9C`: the set decoder activates all eight ways of row 42, eight comparators check their tags in parallel against `0x123456`, the way multiplexer forwards the matching 64-byte line, and the byte multiplexer extracts bytes 28--31.],
) <fig-address-slice>

The set decoder activates row 42 alone, reading 8 tags and 8 valid bits together, or 12 of each in the 48 KiB cache. Each way has a comparator that checks its tag against `0x123456`. At most one valid way matches. A selection circuit called a way multiplexer routes the data from that way, and the offset extracts bytes 28 through 31. If no valid tag matches, the load misses and the cache requests line `0x123456A80` from L2.

The least expensive lookup uses a single comparator: a direct-mapped 32 KiB cache has 512 sets of one way each. Two lines with the same index cannot reside in the cache at once, however, so a loop alternating between them evicts one on every access once the first line has been loaded.

At the other extreme, a fully associative cache has one set of 512 ways, so any line can occupy any slot and placement conflicts vanish. Supporting that lookup in parallel requires 512 comparators, and because there is no set index, those six bits join the tag and widen every comparison from 36 bits to 42. The address must also reach every slot over wires long enough to increase hit latency, while every load spends the energy of 512 comparisons to find at most one match.

In a set-associative cache, 8 or 12 lines can share an index, and every lookup requires 8 or 12 tag comparisons and a wider multiplexer even when fewer ways would have sufficed. Conflicts remain possible: once all eight ways of set 42 are occupied, a ninth line mapping to set 42 evicts one of them regardless of how many other sets are empty.

A replacement policy chooses which occupied way to evict. Exact least-recently-used (LRU) replacement picks the way untouched longest, which needs enough metadata per set to track all $W!$ recency orders, at least 16 bits per set for 8 ways @bakhvalov-2024 @slotin-hpc. Real L1 caches typically approximate LRU with binary-tree pseudo-LRU, keeping $W - 1$ direction bits per set (7 bits for 8 ways) and updating the bits along the accessed path.

Because the set count is fixed in hardware, at 64 sets on x86 L1 data caches and 256 sets on Host A's performance cores, any loop whose address stride skips over the set-index bits forces all of its data into a tiny fraction of those rows.

== Set conflicts and power-of-two strides <sec-vipt-strides>

Consider a 512-column matrix of doubles in which a loop repeatedly sums the first nine entries of one column. Each row spans 4,096 bytes, so those nine values lie on nine separate cache lines, 576 bytes in total, under 2% of a 32 KiB L1 data cache. In an 8-way cache with least-recently-used replacement, the loop produces the right sum, yet all nine loads miss on every pass, including the thousandth.

The bit layout from @fig-address-slice explains the thrashing immediately. Moving down one row adds 4,096 bytes (`0x1000`), which increments bit 12 and leaves bits 0 through 11 unchanged. In a 64-set cache with 64-byte lines, bits 11 through 6 are the entire set index. Every single row in that column therefore lands in the same set, say set 42. The first eight entries fill all eight ways of set 42; the ninth entry evicts row 0; and on the next pass row 0 evicts row 1, so every load misses on pass 1,000 while 63 of the 64 sets sit untouched.

Before writing the general formula, picture a miniature cache with just four sets: 0, 1, 2, and 3. A stride of 1 line visits all four. Doubling the stride to 2 lines bounces between sets 0 and 2, leaving half the cache empty, and doubling again to 4 lines traps every load in set 0 so usable capacity shrinks to a single set. A stride of 3 lines visits 0, 3, 2, and 1, reaching every set because 3 and 4 share no common factor.

In general, a stride of $d$ cache lines across $S$ sets visits only $S \/ gcd(S, d)$ sets and can keep at most $W S \/ gcd(S, d)$ lines resident, so for a power-of-two set count any odd line stride reaches every set @slotin-hpc. In our 512-column matrix, a 4 KiB stride equals 64 lines, so $64 \/ gcd(64, 64) = 1$ set absorbs the entire column: nine lines overflow 8 ways and thirteen overflow 12, causing exact LRU (and often tree pseudo-LRU on regular cycles) to thrash. A 256-set, 8-way cache spreads the same 4 KiB stride across $256 \/ gcd(256, 64) = 4$ sets because bits 12 and 13 increment on every row; 33 lines divide 9, 8, 8, and 8 and overflow one set, whereas at a 16 KiB stride nine lines again collapse into a single set. Changing matrix dimensions can trigger sudden conflict misses in tiled code whose tile size worked smoothly for a slightly different width @lam-1991.

Why do 4 KiB-page x86 cores stop at 64 L1 sets while 16 KiB-page ARM64 cores jump to 256 sets? The answer comes from running cache lookup in parallel with virtual-address translation, which we trace in @sec-parallel-translation. For cache tiling, the immediate lesson is practical: stop hard-coding 32 KiB as a universal tile size. Query the L1 size of the core running your code, because one processor can pair two geometries: Host A provides 128 KiB on performance cores and 64 KiB on efficiency cores.

The same conflict shows up sharply on x86 and ARM64 alike. Transposing square matrices of 4-byte floats on a Core i7-1260P ran more than ten times slower at the worst power-of-two widths, with a 256 × 256 matrix triggering 17 times as many L1 replacements as a 255 × 255 one @bakhvalov-2024. Host A's performance cores have a 128 KiB L1 data cache and 256 sets. In @plt-set-conflicts, a 32-line loop stays near 1.04 ns per access through a 4 KiB stride and rises to 4.96 ns at 8 KiB, where only two sets remain. Sixteen lines fit at 8 KiB and spill at 16 KiB, reaching 4.42 ns. Both knees match 256 sets of 8 ways. Adding 64 bytes to each large stride keeps the 32-line loop between 1.03 and 1.05 ns.

#figure(
  mf-plot(
    (
      (
        label: [32 lines, power-of-two],
        points: _b3-32-p2.map(r => (r.x, r.median)),
        accent: true,
        label-at: 7,
        label-pos: "left",
      ),
      (
        label: [16 lines, power-of-two],
        points: _b3-16-p2.map(r => (r.x, r.median)),
        label-at: 9,
        label-pos: "below",
      ),
      (
        label: [32 lines, +64 B pad],
        points: _b3-32-pad.map(r => (r.x, r.median)),
        dash: "dashed",
        label-at: 1,
        label-pos: "below",
      ),
    ),
    x-label: [Stride in bytes (log scale)],
    y-label: [Access time (ns)],
    x-log: true,
    width: 504pt,
    height: 158pt,
    x-range: (52.0, 42000.0),
    y-range: (0.0, 6.2),
    x-ticks: (
      (64, [64]),
      (256, [256]),
      (1024, [1 KiB]),
      (4096, [4 KiB]),
      (8192, [8 KiB]),
      (16384, [16 KiB]),
      (32768, [32 KiB]),
    ),
    y-ticks: ((0, [0]), (1, [1]), (2, [2]), (3, [3]), (4, [4]), (5, [5]), (6, [6])),
    knees: (
      (x: 8192, label: [2 sets]),
      (x: 16384, label: [1 set]),
    ),
  ),
  kind: image,
  scope: "parent",
  placement: top,
  caption: [On a Host A P-core (median of 11 runs), 32 lines exceed 2 sets at an 8 KiB stride and 16 lines exceed 1 set at 16 KiB, whereas the 32-line loop with 64 B padding stays between 1.03 and 1.05 ns.],
) <plt-set-conflicts>

On Host A, `sysctl hw.cachelinesize` reports 128 bytes, which would leave only 128 sets if L1 data lines were 128 bytes wide. To test whether bit 6 selects the set, we placed sixteen lines on separate 16 KiB pages and moved eight from page offset 0 to page offset 64. With 128-byte lines, offsets 0 and 64 would map to the same set and the loop would still overflow its 8 ways. Latency fell from 4.42 to 1.03 ns. That result proves bit 6 participates in L1d set indexing on Host A, matching a 64-byte L1 data line even though macOS advertises a 128-byte system cache-line granule for L2 and cross-core padding.#footnote[This matches the published Apple M1 performance-core L1 data geometry of 128 KiB, 256 sets, 8 ways, and 64-byte lines @apple-m1-cache-2022.] That geometry also explains why @plt-latency-staircase still shows its L1 knee at 128 KiB despite spacing nodes 128 bytes apart. Keeping bit 6 at zero restricts the walk to 128 of the 256 sets, so a 128 KiB span touches 1,024 nodes (64 KiB of distinct L1 lines) and fills all 8 ways of every visited set.

In @lst-column-walk, adding 32 spare doubles extends each row from 4,096 to 4,352 bytes, or 68 lines, so successive rows start four sets apart. The column traversal now uses 16 sets, allowing an 8-way, 64-set cache to hold 128 of its rows instead of 8. One spare line per row would visit all 64 sets, whereas four spare lines suit a 32 × 32 tile because each row of the tile spans four lines and places two lines in every set. On the same Host A P-core, summing a 2,048 × 2,048 matrix by columns took 2.87 ns per access. Padding each row by 64 bytes cut that to 1.00 ns, 2.9 times as fast, and 256 bytes of padding used 1.6% more memory for 0.93 ns, within the run-to-run spread of the 64-byte case.

#figure(
  mf-code(
    ```c
    enum { N = 512, PAD = 32 };
    typedef double padded_row[N + PAD];

    // Inner loop of columns(). The matrix b is
    // a padded_row *, and k walks down column j.
    double sum = 0;
    for (int k = 0; k < N; k++)
        sum += a[i][k] * b[k][j];
    c[i][j] = sum;
    ```
  ),
  kind: raw,
  caption: [In `columns`, 32 spare doubles per row change the stride of `b[k][j]` from 4,096 to 4,352 bytes.],
) <lst-column-walk>

In large matrices, pad power-of-two row strides by a few cache lines while keeping the logical dimensions unchanged. Shrinking the matrix does not help if its rows still map to the same set, because row-order loops or hashed outer caches conceal the conflict until a column pass runs. Even one extra column shifts every row's set index off the power-of-two boundary. Benchmark both round and nearby non-round widths, then follow how padded rows behave inside `blocked` in @sec-case-gemm and how `perf mem` attributes misses back to specific load instructions and data addresses in @sec-which-line.

== Ownership reads, write-back, and streaming stores <sec-write-ownership>

Copying 64 MiB from a cold source buffer to a cold destination buffer reads 67.1 MB and writes 67.1 MB, or 134.2 MB in total. On a processor with ordinary write-allocate caches, the same copy transfers up to 201.3 MB over the memory channels because destination store misses trigger an extra 67.1 MB of reads from DRAM before eventual write-back.

A write-through cache updates its own copy and forwards every store to the next level. That policy is simple, but incrementing one counter a million times generates a million writes down the hierarchy. Large CPU caches use write-back instead: a store updates the cached copy and sets a dirty bit marking DRAM as stale, so the line is written back only once, when it is eventually evicted.

Because the cache must hold an evicted dirty line until the memory channels can accept it, it places the victim in a small write-back buffer while fetching the replacement line. Suppose one loop fills a large array and the next loop only reads a different array. Each line fetched by the second loop can evict a dirty line left by the first, and once the write-back buffer fills, the read-only loop waits behind writes that appear nowhere in its own source code. A timer around the fill loop alone then undercounts its true cost because it stops while dirty lines still sit in cache, and a profiler can attribute the resulting stalls to the read-only loop that follows.

The extra read traffic comes from store misses. An 8-byte store supplies only one eighth of a 64-byte line, and because the cache tracks whole lines, it needs the other 56 bytes before holding the modified line. The core therefore issues a read for ownership, which fetches the line and invalidates any copy held by another core; bringing the line into cache on a store miss is write allocation. The core can keep executing instructions while a store waits for its line (@sec-store-buffers). In a bulk copy, the fetched destination bytes are useless because later stores overwrite them all, yet unless the microarchitecture dynamically detects a contiguous full-line overwrite and suppresses the fetch, the first store provides no indication that the rest of the line will follow.

On the reference model's #box[60 GB/s] memory channels, buffer sizes are binary and transfer rates are decimal, so 64 MiB converts to 67.1 MB before division. With ownership reads, the copy takes 3 × 67.1 MB / #box[60 GB/s] = 3.36 ms; without them, it takes 2 × 67.1 MB / #box[60 GB/s] = 2.24 ms, meaning one third of the time went to fetching overwritten destination data. When measured DRAM traffic exceeds the bytes a loop explicitly reads, suspect ownership reads and delayed write-backs first (@sec-is-it-memory).

Eliminating the destination read requires telling the hardware that whole lines will be overwritten. In @lst-rep-movsb, the x86-64 instruction `REP MOVSB` hands the entire byte count to microcode, which can claim destination lines without fetching their old contents, whereas a conventional vector loop exposes only one store at a time. Software checks for the accelerated hardware forms via CPUID leaf 7, which advertises enhanced `REP MOVSB` and fast short `REP MOV` @intel-sdm @intel-opt.

#figure(
  mf-code(
    ```asm
    ; rsi = src, rdi = dst, rcx = bytes
    next:
      vmovdqu ymm0, [rsi]
      vmovdqu [rdi], ymm0  ; may read the line
      add rsi, 32
      add rdi, 32
      sub rcx, 32
      jnz next

    ; the alternative, from the same registers
      rep movsb
    ```,
  ),
  kind: raw,
  caption: [A 32-byte copy loop beside `REP MOVSB`; only `REP MOVSB` gives the core the complete byte count in one instruction.],
) <lst-rep-movsb>

Streaming stores, also called non-temporal stores, bypass cache allocation by gathering written bytes in a write-combining buffer and sending complete lines straight to memory. Because streaming stores are weakly ordered, the loop in @lst-stream-copy closes with `_mm_sfence()` so that another core cannot observe a completion flag before the copied bytes become visible @intel-sdm.

#figure(
  mf-code(
    ```c
    // dst is 32-byte aligned, n % 32 == 0
    void stream_copy(char *dst,
                     const char *src, size_t n) {
      for (size_t i = 0; i < n; i += 32) {
        __m256i v = _mm256_loadu_si256(
            (const __m256i *)(src + i));
        _mm256_stream_si256(
            (__m256i *)(dst + i), v);
      }
      _mm_sfence();  // before publishing dst
    }
    ```,
  ),
  kind: raw,
  caption: [In `stream_copy`, `_mm_sfence()` orders the streaming stores before any subsequent store that signals completion.],
) <lst-stream-copy>

On ARM64, an ordinary store pair (`STP`) writes two registers to cached memory, while `STNP` carries a hint that the destination need not be cached, though the architecture permits a core to treat `STNP` as an ordinary store. Zeroing an entire block with `DC ZVA` avoids fetching old destination bytes before overwriting them; the block size is implementation-defined and read from `DCZID_EL0` @arm-arm, which reports 64 bytes on Host A.

On a Host A performance core, once each array exceeds 8 MiB the combined source and destination overflow the 16 MiB L2 and the three fastest copy variants converge (@plt-copy-bandwidth). At 256 MiB, `memcpy` reached 41.2 GB/s, `STP` reached 40.8 GB/s, and `STNP` reached 39.8 GB/s with overlapping interquartile ranges, so the non-temporal hint provided no measurable advantage on this core. Zeroing each 64-byte block with `DC ZVA` immediately before copying into that block with ordinary stores stalled at 6.9 to 7.9 GB/s across all sizes, roughly a sixth of `memcpy` in DRAM and far below the scalar loop's #box[28 GB/s]. Our leading suspect is pipeline serialization: `DC ZVA` is a cache-maintenance zeroing operation, so issuing it right ahead of stores to the same line likely forces those stores to wait behind it, though we did not isolate that stall with hardware counters. Because our timer records payload copy throughput rather than DRAM channel counters, it likewise does not separately establish whether `STP` still triggered ownership reads on DRAM misses.

#figure(
  mf-plot(
    (
      (
        label: [memcpy],
        points: _b4("memcpy").map(r => (r.x / 1024.0, r.median)),
        accent: true,
        label-at: 2,
        label-pos: "above",
      ),
      (
        label: [STNP (hint)],
        points: _b4("streaming").map(r => (r.x / 1024.0, r.median)),
        dash: "dashed",
        label-at: 2,
        label-pos: "below",
      ),
      (
        label: [STP (ordinary)],
        points: _b4("stp").map(r => (r.x / 1024.0, r.median)),
        label-at: 1,
        label-pos: "below",
      ),
      (
        label: [scalar],
        points: _b4("scalar").map(r => (r.x / 1024.0, r.median)),
        dash: "dotted",
        label-at: 4,
        label-pos: "below",
      ),
      (
        label: [DC ZVA + copy],
        points: _b4("dczva").map(r => (r.x / 1024.0, r.median)),
        label-at: 3,
        label-pos: "above",
      ),
    ),
    x-label: [Buffer size per array (log scale)],
    y-label: [Copy rate (GB/s)],
    x-log: true,
    width: 504pt,
    height: 158pt,
    x-range: (48.0, 360000.0),
    y-range: (0.0, 115.0),
    x-ticks: (
      (64, [64 KiB]),
      (512, [512 KiB]),
      (4096, [4 MiB]),
      (32768, [32 MiB]),
      (131072, [128 MiB]),
      (262144, [256 MiB]),
    ),
    y-ticks: ((0, [0]), (20, [20]), (40, [40]), (60, [60]), (80, [80]), (100, [100])),
    knees: (
      (x: 8192, label: [Both arrays = 16 MiB L2]),
    ),
  ),
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Copy bandwidth on a Host A P-core (median of 11 runs): `memcpy`, `STNP`, and `STP` all converged near 40 GB/s in DRAM (with overlapping IQRs inside L2 as well), whereas `DC ZVA` followed immediately by ordinary stores stayed near 7 GB/s.],
) <plt-copy-bandwidth>

Saving a third of memory traffic does not make streaming stores the right default, because they bypass cache allocation and leave cold written lines in DRAM (evicting or updating any previously cached copy depending on the microarchitecture @intel-opt). A consumer that reads the output right away then misses to memory on lines an ordinary copy would have left in cache. Streaming also requires contiguous full-line writes into a small number of active streams: short, scattered, or too many interleaved writes exhaust the finite write-combining buffers and force partial, less efficient memory transfers @slotin-hpc. Only large contiguous outputs that will not be read soon avoid both penalties.

On x86-64, glibc therefore selects its copy path by byte count, comparing each `memcpy` call against `rep_movsb_threshold` and a `non_temporal_threshold` derived from the shared L3 size @glibc-cacheinfo. Call `memcpy` once with the full length so the library sees the true size, since splitting a large copy into small calls keeps it below the streaming threshold. Write a custom streaming loop only when it beats `memcpy` on your target machine and the next reader does not consume the output immediately; on Host A, no hand-written variant beat `memcpy` at any size reaching DRAM.

== A non-inclusive L3 and the causes of a miss <sec-non-inclusive-l3>

An L3 could once afford to duplicate every line held in the private L2 caches above it, a policy called strict inclusion. With two 256 KiB L2 caches under a 4 MiB L3, the duplicates consume at most an eighth of L3, and in return a single L3 lookup rules out any copy in the private caches so that an L3 miss can proceed straight to DRAM. Scale the design to sixteen cores with 2 MiB of private L2 each, and 16 × 2 MiB = 32 MiB of duplicates can fill a 32 MiB L3 while holding nothing beyond what the private caches already contain. Strict inclusion also forces L3 evictions to back-invalidate private L1 and L2 copies even when a core is actively reusing them, because private hits do not always refresh L3 replacement state.

Many processors therefore relax that guarantee and allow private L2 caches to hold lines absent from L3, making L3 non-inclusive. One common implementation fills L3 as a victim cache: lines fetched from DRAM go straight into the requesting core's L2 and enter L3 only when L2 evicts them (@fig-victim-path). When sixteen threads use disjoint working sets and few lines reside in both levels, usable on-chip capacity approaches L2 plus L3, or 64 MiB in our example.

#figure(
  mf-canvas(240pt, 122pt)[
    // Top row: two cores with private L2s
    #mf-at(32pt, 0pt, mf-node(80pt, 24pt, [Core 0], sub: [L1 + 2 MiB L2]))
    #mf-at(150pt, 0pt, mf-node(80pt, 24pt, [Core 1], sub: [L1 + 2 MiB L2]))

    // Middle row: non-inclusive L3 and coherence directory
    #mf-at(32pt, 50pt, mf-node(100pt, 26pt, [Non-inclusive L3], sub: [lines evicted from L2]))
    #mf-at(150pt, 50pt, mf-node(80pt, 26pt, [Directory], sub: [tracks L2 copies], neutral: true))

    // Bottom: DRAM
    #mf-at(32pt, 98pt, mf-node(100pt, 22pt, [DRAM], neutral: true))

    // 1. DRAM fill bypasses L3 directly into Core 0 L2 (along left gutter x=14pt)
    #mf-ortho(32pt, 109pt, 14pt, 109pt, arrow: false)
    #mf-ortho(14pt, 109pt, 14pt, 12pt, arrow: false)
    #mf-ortho(14pt, 12pt, 32pt, 12pt, arrow: true)
    #mf-at(0pt, 30pt, box(width: 10pt, height: 60pt, align(center + horizon, rotate(-90deg, reflow: true, text(size: 6.5pt, fill: mf-muted)[DRAM fill]))))

    // 2. ACCENT: L2 eviction descends into L3
    #mf-ortho(72pt, 24pt, 72pt, 50pt, arrow: true, accent: true)
    #mf-at(76pt, 32pt, text(size: 6.8pt, weight: "bold", fill: mf-accent)[L2 eviction])

    // 3. Core 1 misses L3 -> consults directory -> probes Core 0 L2
    #mf-ortho(190pt, 24pt, 190pt, 50pt, arrow: "both")
    #mf-at(194pt, 32pt, text(size: 6.5pt, fill: mf-muted)[lookup])
    #mf-ortho(150pt, 63pt, 132pt, 63pt, arrow: "both")
    #mf-ortho(150pt, 55pt, 141pt, 55pt, arrow: false)
    #mf-ortho(141pt, 55pt, 141pt, 12pt, arrow: false)
    #mf-ortho(141pt, 12pt, 112pt, 12pt, arrow: true)
    #mf-at(114pt, 2pt, text(size: 6.4pt, fill: mf-muted)[probe])

    // 4. L3 write-back to DRAM
    #mf-ortho(82pt, 76pt, 82pt, 98pt, arrow: true)
    #mf-at(86pt, 83pt, text(size: 6.5pt, fill: mf-muted)[dirty write-back])
  ],
  kind: image,
  caption: [In this non-inclusive design, L3 receives lines evicted from L2 while a directory locates lines held only in another core's private L2.],
) <fig-victim-path>

The trade-off surfaces when threads share data. Because a miss in a non-inclusive L3 no longer rules out a private copy, another core's L2 may hold the only modified version of the line, so a directory beside L3 records which private caches hold each line @nagarajan-2020. When core 1 reads a line that core 0 just wrote, core 1 misses in L3, locates core 0 in the directory, and probes core 0's L2. In our reference model, an ordinary L3 hit takes 45 to 80 cycles, whereas this core-to-core handoff takes 80 to 280 cycles, a gap that plain miss counts hide and the profiling tools in @sec-which-line separate.

Cache misses fall into four categories, each isolated by changing one experimental variable. Flushing a small, already mapped buffer and walking it twice exposes cold, or compulsory, misses on the first pass alone, because no line has been loaded yet. When misses persist on the second pass because the working set exceeds cache size, shrinking the data while keeping the access pattern fixed eliminates those capacity misses.

Conflict misses occur while the cache still has free space, because more lines map to a single set than it has ways. Changing line spacing while holding the count fixed isolates them (@sec-vipt-strides). Coherence misses follow a write from another core that invalidates the local copy, and comparing a run where a second thread writes the same lines against one where it writes disjoint lines isolates the traffic analyzed in @sec-coherence-directory. Smaller working sets cure capacity misses. Coherence misses require changing which threads write to which lines.

Larger L3 capacity helps mainly by removing capacity misses (and occasionally set conflicts), and only when a thread can allocate in that cache and actually reuses what it caches. When one thread's share of an AMD EPYC 7313P's 32 MiB chiplet slice was varied from 0 to 32 MiB, `520.omnetpp` ran 2.5 times as fast at full capacity, whereas `554.roms` gained nothing beyond 4 MiB because prefetching already hid its misses @bakhvalov-2024. A server with 32 MiB of L3 on each of twelve chiplets advertises 384 MiB in total, yet a single thread allocates only in its own chiplet's 32 MiB slice. Fetching a line from another chiplet crosses the package at a latency closer to DRAM than to a local hit, while building one unified 384 MiB array would place longer wires in front of every hit. The summed capacity still serves twelve independent working sets, and cache stacked vertically on a chiplet enlarges the local slice itself.

Size each thread's working set for the L3 slice it can fill, and treat the advertised total as a multiple of that slice rather than one shared pool. On Linux, `lscpu -C` reports one cache under `ONE-SIZE` and the chip total under `ALL-SIZE`, while `/sys/devices/system/cpu/cpu0/cache/` lists the CPUs sharing each cache, so plan from `ONE-SIZE` and leave margin when other threads share that slice. Check each processor because stacked-cache parts provide larger local slices. Host A has no conventional L3 slice, so the same rule applies to the 16 MiB L2 shared by its five P-cores.

== Overlapping misses and Little's Law <sec-littles-law>

In the reference model, a core following a linked list scattered across DRAM sustains 0.85 GB/s from a #box[60 GB/s] memory system, less than two percent of available bandwidth. Each miss still takes the same 75 ns as in a program running at full memory speed; the difference is how many misses remain in flight at the same time.

Assuming each miss stays at the unloaded 75 ns latency, a 60 GB/s memory system can transfer 60 GB/s × 75 ns = 4,500 bytes during one miss, so sustaining full bandwidth requires an average of about 70 lines of 64 bytes in transit simultaneously (queueing pushes per-miss latency higher near saturation @slotin-hpc). In any steady-state queue where arrivals and departures balance over time, the average number of items inside equals the throughput multiplied by the average time each item spends in the queue, which Little proved as $L = lambda W$ @little-1961. Because a single linked-list traversal keeps at most one line in flight, its throughput cannot exceed 64 B / 75 ns = 0.85 GB/s.

Each of the four loads in @fig-overlapping-misses takes 300 cycles. When each load supplies the address of the next, the four misses serialize over 1,200 cycles; when the addresses are independent, the core can issue them 10 cycles apart and finish the fourth at cycle 330 without making any individual load faster. Architecture literature calls this concurrency of outstanding misses memory-level parallelism @chou-mlp-2004.

#figure(
  mf-canvas(240pt, 116pt)[
    // Timeline axis: 0..1200 cycles across x = 44pt..224pt (180pt => 45pt per 300 cycles)
    #let x0 = 44pt
    #let k = 0.15pt

    // Vertical gridlines
    #for (c, lbl) in ((0, [0]), (300, [300]), (600, [600]), (900, [900]), (1200, [1,200])) {
      let cx = x0 + c * k
      place(top + left, line(start: (cx, 12pt), end: (cx, 98pt), stroke: (paint: mf-grid, thickness: 0.4pt, dash: (2pt, 2pt))))
      mf-at(cx - 14pt, 100pt, box(width: 28pt, align(center, text(size: 6.6pt, fill: mf-muted)[#lbl])))
    }
    #place(top + left, line(start: (x0, 98pt), end: (230pt, 98pt), stroke: mf-stroke-w + mf-stroke))
    #mf-at(214pt, 108pt, text(size: 6.6pt, style: "italic", fill: mf-muted)[cycles])

    // Band 1: Dependent chain (4 misses end-to-end)
    #mf-at(0pt, 17pt, box(width: 40pt, align(right)[
      #text(size: 7.2pt, weight: "bold")[Dependent]
      #linebreak()
      #text(size: 6.4pt, fill: mf-muted)[1 slot]
    ]))
    #for i in range(4) {
      let bx = x0 + i * 45pt
      mf-at(bx, 18pt, rect(width: 45pt, height: 14pt, inset: 0pt, fill: mf-bg-neutral, stroke: mf-stroke-w + mf-stroke, align(center + horizon, text(size: 6.8pt)[Load #(i + 1)])))
      if i < 3 {
        // Accent dependency bridge from end of load i to start of load i+1 (10pt wide, clean head)
        mf-ortho(bx + 40pt, 18pt, bx + 40pt, 11pt, arrow: false, accent: true)
        mf-ortho(bx + 40pt, 11pt, bx + 50pt, 11pt, arrow: false, accent: true)
        mf-ortho(bx + 50pt, 11pt, bx + 50pt, 18pt, arrow: true, accent: true)
      }
    }
    #mf-at(x0 + 2pt, 0pt, text(size: 6.5pt, fill: mf-accent)[each load supplies the next address (1,200 cycles)])

    // Band 2: Four independent loads staggered by 10 cycles
    #mf-at(0pt, 50pt, box(width: 40pt, align(right)[
      #text(size: 7.2pt, weight: "bold")[Overlapped]
      #linebreak()
      #text(size: 6.4pt, fill: mf-muted)[4 slots]
    ]))
    #for i in range(4) {
      let bx = x0 + i * 10 * k
      let by = 41pt + i * 14pt
      mf-at(bx, by, rect(width: 45pt, height: 11pt, inset: 0pt, fill: mf-bg-white, stroke: mf-stroke-w + mf-stroke, align(center + horizon, text(size: 6.6pt)[Load #(i + 1)])))
    }

    // Completion marker at 330 cycles
    #let xdone = x0 + 330 * k
    #place(top + left, line(start: (xdone, 38pt), end: (xdone, 98pt), stroke: 0.75pt + mf-stroke))
    #mf-at(xdone + 5pt, 46pt, box(fill: white, inset: (x: 2pt, y: 1pt))[
      #text(size: 7pt, weight: "bold")[All 4 complete at 330 cycles]
      #linebreak()
      #text(size: 6.6pt, fill: mf-muted)[870 cycles saved; 300 cycles per load]
    ])
  ],
  kind: image,
  caption: [Four dependent misses serialize over 1,200 cycles, whereas four independent misses issued 10 cycles apart finish in 330 cycles.],
) <fig-overlapping-misses>

Each iteration of the first loop in @lst-chains advances one pointer, whereas the second advances four independent pointers. For 2#super[20] nodes scattered through DRAM, the reference model takes 2#super[20] × 75 ns = 78.6 ms as a single chain, but dividing those same nodes across eight separate lists and advancing all eight together cuts the time to 9.8 ms.

#figure(
  mf-code[```c
/* One chain: each load needs the last. */
for (size_t i = 0; i < n; i++)
  p = p->next;

/* Four chains: four loads per pass. */
for (size_t i = 0; i < n; i++) {
  a = a->next;
  b = b->next;
  c = c->next;
  d = d->next;
}
```],
  kind: raw,
  caption: [The first loop follows one pointer chain; each iteration of the second advances four independent chains.],
) <lst-chains>

An out-of-order core reorders instructions aggressively, yet it still cannot overlap a linked-list walk. Out-of-order execution starts an instruction only once its inputs are ready, and here the address of load _k_ + 1 is the data returned from DRAM by load _k_. Guessing the pointer would waste memory bandwidth whenever the prediction missed. Reordering does help when the addresses exist early: in `gather`, which loads `x[idx[i]]`, consecutive indices sit adjacent in `idx`, so the core can read several indices and issue multiple loads into `x` while the first miss is still in flight without any change to the loop.

You do not need to write a linked list in C to pay for scattered heap loads. Iterating over a Python `list` of heap objects or a Java `ArrayList<Order>` looks sequential in source code, yet the array holds only references to objects scattered across memory. Unlike a linked list, a JIT-compiled Java loop can overlap several of those object fetches in flight because the reference array itself is contiguous (much like `gather` above), while CPython's interpreter loop largely serializes them. Even with overlap, every scattered object pulls a full 64-byte cache line for a few hot fields and defeats the hardware prefetcher. Packing those same fields into a NumPy array, a Polars or Apache Arrow column, a Rust `Vec<Order>`, or a Go `[]Order` slice removes the indirection so the prefetcher can stream contiguous lines at 40 GB/s or more.

Exposing independent loads is only half the job. The core also has to track every miss in flight, and it can run out of slots at several levels.

The reorder window holds unfinished instructions while the oldest miss waits. With 512 entries and one miss every 30 instructions, the reference model covers about 17 misses, or #box[14.5 GB/s] at 75 ns per line, roughly a quarter of the reference bandwidth.

L1 keeps a small pool of miss slots, which Intel calls fill buffers, each reserved for one line until it arrives. A second load to the same in-flight line merges into that slot, so only misses to distinct lines drain the pool; Intel's Golden Cove core provides 16 fill buffers @bakhvalov-2024, carrying at most #box[13.7 GB/s] at 75 ns per line.

L2 tracks its own uncore requests, shared between demand misses and prefetches: 48 entries on Golden Cove @bakhvalov-2024, enough for at most #box[41 GB/s] at 75 ns. Whichever list fills first sets the limit, so a single core of this design cannot fill a #box[60 GB/s] memory system on its own, however well you write the loop.

The reorder window overlaps loads whose addresses are already known, whereas a hardware prefetcher predicts addresses the program has not yet computed @bakhvalov-2024. During a sequential array scan, the prefetcher recognizes the regular stride and requests lines before the loads that need them reach execution. Depending on the implementation, a prefetcher operating on physical addresses stops at each page boundary because the next virtual page can map to any physical frame @intel-opt, while a random pointer chain suppresses stride prediction by offering no regular address pattern to extend.

To measure concurrency without prefetching, @plt-mlp-chains runs random pointer chains across 256 MiB on a Host A performance core. One chain takes 114.0 ns per step, within 1.6% of the 112.16 ns baseline shown at 256 MiB in @plt-latency-staircase. Sixteen chains take 118.5 ns per step and sustain 135.0 million loads/s. At 32 chains, each step takes 129.8 ns for 246.6 million loads/s, which is 28.1 times the single-chain rate and 14% below the 285.3 million loads/s that Little's Law predicts for 32 chains at the 112.16 ns baseline.

#figure(
  mf-plot(
    (
      (
        label: [Little's Law (chains / 112.16 ns)],
        points: (1, 2, 4, 8, 16, 32).map(c => (c, c * 1000.0 / _b1-256m)),
        dash: "dashed",
        marks: false,
        label-at: 5,
        label-pos: "above",
      ),
      (
        label: [Host A P-core (measured)],
        points: _b2-step.map(r => (r.x, r.x * 1000.0 / r.median)),
        accent: true,
        label-at: 4,
        label-pos: "right",
      ),
    ),
    x-label: [Independent pointer chains],
    y-label: [Million loads/s],
    width: 504pt,
    height: 158pt,
    x-range: (0.0, 34.0),
    y-range: (0.0, 325.0),
    x-ticks: ((1, [1]), (4, [4]), (8, [8]), (16, [16]), (32, [32])),
    y-ticks: ((0, [0]), (60, [60]), (120, [120]), (180, [180]), (240, [240]), (300, [300])),
  ),
  kind: image,
  placement: top,
  scope: "parent",
  caption: [Overlapping 256 MiB pointer chases on a Host A P-core (median of 11 runs): 32 chains reached 246.6 million loads/s, 28.1 times one chain and 14% below ideal linear scaling from the 112.16 ns baseline.],
) <plt-mlp-chains>

Throughput was still rising at 32 chains, though less than linearly as queueing increased per-step latency from 114.0 ns to 129.8 ns. Because no plateau appeared within 32 chains, the sweep does not pinpoint Host A's miss-slot ceiling, and still higher chain counts can spill architectural registers before saturating memory @slotin-hpc. Counted in 64-byte L1 data lines, 246.6 million loads/s equals 15.78 GB/s, the figure recorded in @tab-noise-floor; because nodes sit 128 bytes apart on Host A, each miss moves up to 31.6 GB/s across the L2 fabric if the interconnect fetches full 128-byte granules, against a twenty-eighth of that for a single chain. Real applications sit far below these synthetic ceilings: on a 12th-generation Intel P-core, compiling Clang averaged 1.6 L1 misses in flight and the CloverLeaf hydrodynamics code averaged 2.8 across cycles with at least one miss outstanding, counting L2 hits as well as DRAM fetches @bakhvalov-2024.

The same rate-times-latency relation governs every other memory queue in @tab-one-law. An NVMe drive sustaining 900,000 reads/s at 100 µs per read must keep an average of 90 reads in flight, whereas issuing one read and waiting caps the same drive at 10,000 reads/s (@sec-io-uring builds the submission queue that supplies that depth). On the reference GPU, each of 100 compute units receives #box[30 GB/s] of #box[3 TB/s] and waits 400 cycles at 1.5 GHz, or 267 ns. Each unit therefore needs roughly 63 outstanding 128-byte loads from its 32-lane warps, totaling about 800 KB in flight across the chip, which @sec-warps-occupancy ties to warp occupancy.

#figure(
  {
    set text(size: 8.6pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto, auto, auto),
      align: (left, right, right, left, right),
      stroke: none,
      inset: (x: 3.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Queue], [Rate], [Latency], [Item], [In flight]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [CPU core], [60 GB/s], [75 ns], [64 B line], [70],
      [NVMe drive], [900,000/s], [100 µs], [4 KiB read], [90],
      [GPU unit], [30 GB/s], [267 ns], [128 B load], [63],
      table.hline(stroke: 0.4pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Required average concurrency in the reference models: multiply items per second by latency in seconds, dividing byte rates by item size first.],
) <tab-one-law>

For a lookup-heavy service, exposing independent lookups in batches is often the highest-leverage latency repair, and it is worth testing before buying faster memory modules, since faster modules barely shorten a dependent chain. Batching works only when the program knows several addresses at once, so a single pointer walk gains nothing, and on a wide out-of-order core that already overlaps array lookups on its own, hand-written software prefetch batches can even run slightly slower (@sec-case-lookups). The software interface still has to expose that concurrency: a function taking one key hides the next key from everything below it, whereas an interface taking an array of keys gives the core, drive, or GPU a queue it can fill.

Speedups stop once the miss slots fill or memory bandwidth saturates, so measure where throughput levels off on the target machine before choosing a batch size. That distinction is also a diagnostic in @sec-is-it-memory: adding independent misses raises throughput in a latency-bound loop, whereas in a bandwidth-bound loop it only increases the wait per miss.

Every lookup in this chapter assumed the core already held a physical address. Running programs never see physical addresses directly: every pointer they dereference is virtual, and @sec-private-address-space traces how hardware maps virtual addresses to physical frames before @sec-parallel-translation shows why page size bounds an alias-free L1 set count.
