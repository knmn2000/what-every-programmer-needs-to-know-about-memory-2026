#import "../memfig.typ": *

#let _b5-rows = {
  csv("../../artifacts/host_a/b5-translation.summary.csv")
    .slice(1)
    .filter(r => r.at(2) == "pcore" and r.at(6) == "load_latency")
    .map(r => (x: float(r.at(5)) / 1048576.0, median: float(r.at(9))))
    .sorted(key: r => r.x)
}

= Virtual Memory

Every pointer a program dereferences is a virtual address that the processor must translate into a physical DRAM frame before the memory controller can read a byte. This chapter follows that translation from a process's private address map down through multi-level page tables, Translation Lookaside Buffer (TLB) reach, the parallel L1 lookup that ties page size to cache set count, and cross-core invalidation.

== A private address space <sec-private-address-space>

Suppose two running programs both map an integer variable `x` at the same virtual address, `0x7F1234606A9C`, write a value into it, sleep for a second, and print it back. Process 1 stores `7` at `0x7F1234606A9C` and reads back `7`; Process 2 stores `8` at `0x7F1234606A9C` and reads back `8`. Neither copy corrupted the other, even though both read and wrote identical addresses at the same time.

Without hardware translation, sharing one pool of physical memory between two programs would force every binary either to rewrite its pointers at load time or to trust every neighbor not to trample its stack and heap. Virtual memory solves both problems by placing a per-process mapping between the virtual _pages_ a program names and the physical _frames_ in DRAM. Process 1 and Process 2 can both keep code and variables at `0x7F1234606A9C` while pointing to separate physical frames, and a large buffer that looks contiguous to user code can sit across scattered frames in RAM.#footnote[On Linux, all threads of a process share one `mm_struct` that tracks contiguous virtual ranges with uniform permissions as Virtual Memory Areas (VMAs) inside a maple tree @linux-process-addrs.] Hardware enforces read, write, execute, and user-mode bits on every access @intel-sdm. Leaving an unmapped _guard page_ directly below a thread stack or beside a heap arena turns an out-of-bounds access into a hardware fault at zero per-load software cost.

Address translation also turns process creation and allocation into lazy promises. Calling `fork(2)` does not copy a process's gigabytes of private memory up front; instead, the kernel duplicates the page tables and marks shared writable pages read-only for both parent and child @man-pages. Reads proceed at full speed against the shared frames, and only the first write to a shared page triggers a copy-on-write fault that allocates a fresh frame, copies 4 KiB (or 16 KiB on Host A), updates the writing process's entry to writable, and resumes execution. Even so, duplicating huge page tables on `fork(2)` is not free, so a process with millions of small-page mappings still pays noticeable fork latency before touching a single copied page.

That deferred copy regularly catches engineers off guard in production. Suppose a parent process owns one resident 4 KiB page and calls `fork(2)`. Both processes now map that same frame, so total physical RAM is still 4 KiB, yet each process already counts the full 4 KiB in its own resident set size (RSS). Now the parent handles writes, as Redis does during a `BGSAVE` snapshot, or a forked Python `multiprocessing` worker merely touches objects and updates reference counts in their headers. Every first write to a shared page allocates a private physical frame, pushing physical memory consumption toward twice the original footprint even though each process's individual RSS barely changes. To see real physical memory growth under copy-on-write, watch proportional set size (PSS) in `/proc/<pid>/smaps_rollup` or the container's `memory.current`.

Ordinary anonymous allocations follow the same deferred contract. A `mmap(2)` call reserves a virtual range in the kernel without backing those addresses with physical frames until the program touches them @bakhvalov-2024 @man-pages.#footnote[Passing `MAP_POPULATE` asks Linux to prefault pages ahead of time, though `mmap(2)` still succeeds if some cannot be populated immediately; `MAP_NORESERVE` skips swap-space reservation, so a later write can raise `SIGSEGV` if physical memory runs out @man-pages.] Calling `malloc` for 2 GiB finishes in microseconds, while the actual allocation cost arrives later as thousands of minor page faults when the program first writes each page (@sec-folios-faults).

== Page tables and the cost of a walk <sec-page-walk>

A single load whose translation misses every cache can turn into five memory accesses: four page-table reads to find the physical frame, followed by the load itself. If all five reads miss the CPU caches and reach 75 ns DRAM in our timing model, one 4-byte load stretches to 375 ns, or 1,500 cycles on a 4 GHz core.

Organizing translations as four nested tables avoids an impossible memory bill. On a 48-bit virtual address space with 4 KiB pages, $2^36$ virtual pages exist per process. Storing one 8-byte Page Table Entry (PTE) for every page in a single flat array would consume 512 GiB of RAM per running process, even for a shell holding a few megabytes. A multi-level radix tree works like a nested folder hierarchy that creates subdirectories only where files actually live, allocating lower-level tables solely for the virtual ranges a process maps @bakhvalov-2024.

On x86-64 with 4-level paging and 4 KiB pages, hardware slices bits 47 through 12 of a virtual address into four 9-bit indices, each selecting one of 512 eight-byte entries inside a 4 KiB table: Page Map Level 4 (PML4), Page Directory Pointer Table (PDPT), Page Directory (PD), and Page Table (PT) @intel-sdm.#footnote[Linux names the same four levels `PGD`, `PUD`, `PMD`, and `PTE`, inserting `P4D` when 5-level paging is enabled.] Bits 11 through 0 pass straight through as the byte offset inside the 4 KiB page.

Trace our running virtual address `0x7F1234606A9C` mapping to physical address `0x123456A9C` under both 4 KiB and 16 KiB pages (@fig-page-walk). For 4 KiB pages, the low 12 bits give offset `0xA9C` (decimal 2,716), while the four 9-bit slices above bit 11 decode as PML4 slot `254`, PDPT slot `72`, PD slot `419`, and PT slot `6`. The hardware page-table walker reads the root table base from control register `CR3`, adds `254 * 8` to fetch entry `254`, follows the physical table pointer stored inside it through slots `72`, `419`, and `6`, and combines the resulting physical frame `0x123456` with offset `0xA9C` to form `0x123456A9C`.

On ARM64 with a 16 KiB page granule, as on Host A, each 16 KiB table holds 2,048 eight-byte descriptors, so each level consumes 11 address bits instead of 9 @arm-arm. The low 14 bits of `0x7F1234606A9C` form the 16 KiB page offset `0x2A9C`, which matches the low 14 bits of `0x123456A9C` so the same address pair illustrates both page sizes.#footnote[Those two addresses share their low bits up to 64 KiB, not at 2 MiB, so a 2 MiB superpage mapping would require a 2 MiB-aligned pair.] Above bit 13, a 48-bit ARM64 virtual address uses bit 47 alone as a 1-bit level 0 index (`0`), followed by three 11-bit indices: level 1 slot `2033`, level 2 slot `282`, and level 3 slot `385`; a 47-bit virtual address space skips level 0 and begins directly at level 1 @arm-arm.

#figure(
  mf-canvas(504pt, 184pt)[
    // Helper to draw a vertical indexed page-table column (width 68pt, height 54pt)
    #let vtable(x, y, title, top-idx, active-idx, active-val, bot-idx, is-leaf: false, two-entry: false) = {
      mf-at(x, y - 10pt, box(width: 68pt, height: 9pt, align(center + horizon, text(size: 6.4pt, weight: "bold", fill: mf-stroke)[#title])))
      // Outer table box
      mf-at(x, y, rect(width: 68pt, height: 54pt, inset: 0pt, fill: mf-bg-white, stroke: mf-stroke-w + mf-stroke)[
        #if two-entry {
          // 2-entry L0 table (ARM64 48-bit VA: bit 47 selects 0 or 1)
          place(top + left, dx: 0pt, dy: 0pt, rect(width: 68pt, height: 22pt, inset: 0pt, fill: mf-accent-fill, stroke: 0.75pt + mf-accent)[
            #place(top + left, dx: 0pt, dy: 0pt, box(width: 22pt, height: 22pt, align(center + horizon, text(font: mf-mono, size: 6.2pt, weight: "bold", fill: mf-accent)[#active-idx])))
            #place(top + left, dx: 22pt, dy: 0pt, line(end: (0pt, 22pt), stroke: 0.5pt + mf-accent))
            #place(top + left, dx: 22pt, dy: 0pt, box(width: 46pt, height: 22pt, align(center + horizon, text(font: mf-mono, size: 6.0pt, weight: "bold", fill: mf-accent)[#active-val])))
          ])
          place(top + left, dx: 0pt, dy: 22pt, box(width: 22pt, height: 32pt, align(center + horizon, text(font: mf-mono, size: 6.0pt, fill: mf-muted)[#bot-idx])))
          place(top + left, dx: 22pt, dy: 22pt, line(end: (0pt, 32pt), stroke: 0.45pt + mf-grid))
          place(top + left, dx: 22pt, dy: 22pt, box(width: 46pt, height: 32pt, align(center + horizon, text(size: 6.0pt, fill: mf-muted)[unused])))
        } else {
          // Index divider line at x = 22pt
          place(top + left, dx: 22pt, dy: 0pt, line(end: (0pt, 54pt), stroke: 0.45pt + mf-grid))
          // Row 0 (top): y = 0..10
          place(top + left, dx: 0pt, dy: 0pt, box(width: 22pt, height: 10pt, align(center + horizon, text(font: mf-mono, size: 5.8pt, fill: mf-muted)[#top-idx])))
          place(top + left, dx: 22pt, dy: 0pt, box(width: 46pt, height: 10pt, align(center + horizon, text(size: 5.8pt, fill: mf-muted)[entry 0])))
          place(top + left, dx: 0pt, dy: 10pt, line(end: (68pt, 0pt), stroke: 0.35pt + mf-grid))
          // Ellipsis 1: y = 10..19
          place(top + left, dx: 0pt, dy: 10pt, box(width: 22pt, height: 9pt, align(center + horizon, text(size: 6pt, fill: mf-muted)[...])))
          place(top + left, dx: 22pt, dy: 10pt, box(width: 46pt, height: 9pt, align(center + horizon, text(size: 6pt, fill: mf-muted)[...])))
          // Active slot: y = 19..35 (height 16pt, center y+27)
          place(top + left, dx: 0pt, dy: 19pt, rect(
            width: 68pt,
            height: 16pt,
            inset: 0pt,
            fill: if is-leaf { mf-accent-fill } else { mf-bg-neutral },
            stroke: (if is-leaf { 0.85pt } else { 0.7pt }) + mf-accent,
          )[
            #place(top + left, dx: 0pt, dy: 0pt, box(width: 22pt, height: 16pt, align(center + horizon, text(font: mf-mono, size: 6.1pt, weight: "bold", fill: mf-accent)[#active-idx])))
            #place(top + left, dx: 22pt, dy: 0pt, line(end: (0pt, 16pt), stroke: 0.5pt + mf-accent))
            #place(top + left, dx: 22pt, dy: 0pt, box(width: 46pt, height: 16pt, align(center + horizon, text(font: mf-mono, size: 5.9pt, weight: "bold", fill: mf-accent)[#active-val])))
          ])
          // Ellipsis 2: y = 35..44
          place(top + left, dx: 0pt, dy: 35pt, box(width: 22pt, height: 9pt, align(center + horizon, text(size: 6pt, fill: mf-muted)[...])))
          place(top + left, dx: 22pt, dy: 35pt, box(width: 46pt, height: 9pt, align(center + horizon, text(size: 6pt, fill: mf-muted)[...])))
          place(top + left, dx: 0pt, dy: 44pt, line(end: (68pt, 0pt), stroke: 0.35pt + mf-grid))
          // Last row: y = 44..54
          place(top + left, dx: 0pt, dy: 44pt, box(width: 22pt, height: 10pt, align(center + horizon, text(font: mf-mono, size: 5.8pt, fill: mf-muted)[#bot-idx])))
          place(top + left, dx: 22pt, dy: 44pt, box(width: 46pt, height: 10pt, align(center + horizon, text(size: 5.8pt, fill: mf-muted)[entry #bot-idx])))
        }
      ])
    }

    // Panel (a): x86-64 4 KiB walk (y = 0..84)
    #mf-at(0pt, 0pt, text(size: 7.4pt, weight: "bold")[(a) x86-64 4-level walk (4 KiB pages, 512 entries per table): `0x7F1234606A9C` → `0x123456A9C`])
    #let ya = 23pt
    #mf-at(2pt, ya + 1pt, mf-node(38pt, 22pt, [CR3], sub: [base], neutral: true, font-size: 7pt))
    // Arrow CR3 -> base (entry 0) of PML4
    #mf-ortho(40pt, ya + 12pt, 48pt, ya + 12pt, arrow: false, accent: true)
    #mf-ortho(48pt, ya + 12pt, 48pt, ya + 5pt, arrow: false, accent: true)
    #mf-ortho(48pt, ya + 5pt, 56pt, ya + 5pt, arrow: true, accent: true)

    #vtable(56pt, ya, [PML4 (47–39)], [0], [254], [ptr → PDPT], [511])
    #vtable(148pt, ya, [PDPT (38–30)], [0], [72], [ptr → PD], [511])
    #vtable(240pt, ya, [PD (29–21)], [0], [419], [ptr → PT], [511])
    #vtable(332pt, ya, [PT (20–12)], [0], [6], [0x123456], [511], is-leaf: true)

    // Pointer-chase arrows from highlighted slot (y+27) up to base (y+5) of next table
    #for x0 in (124pt, 216pt, 308pt) {
      let mid = x0 + 12pt
      mf-ortho(x0, ya + 27pt, mid, ya + 27pt, arrow: false, accent: true)
      mf-ortho(mid, ya + 27pt, mid, ya + 5pt, arrow: false, accent: true)
      mf-ortho(mid, ya + 5pt, x0 + 24pt, ya + 5pt, arrow: true, accent: true)
    }
    // Leaf PTE -> Physical address box
    #mf-ortho(400pt, ya + 27pt, 418pt, ya + 27pt, arrow: true, accent: true)
    #mf-at(418pt, ya + 11pt, mf-node(84pt, 32pt, [0x123456A9C], sub: [0x123456 | 0xA9C], neutral: true, font-size: 6.9pt))

    // Divider
    #place(top + left, line(start: (0pt, 84pt), end: (504pt, 84pt), stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt))))

    // Panel (b): ARM64 16 KiB walk (y = 89..180)
    #mf-at(0pt, 89pt, text(size: 7.4pt, weight: "bold")[(b) ARM64 16 KiB granule (48-bit VA, 2,048 entries per table): `0x7F1234606A9C` → `0x123456A9C`])
    #let yb = 112pt
    #mf-at(2pt, yb + 1pt, mf-node(38pt, 22pt, [TTBR0], sub: [base], neutral: true, font-size: 7pt))
    #mf-ortho(40pt, yb + 12pt, 48pt, yb + 12pt, arrow: false, accent: true)
    #mf-ortho(48pt, yb + 12pt, 48pt, yb + 5pt, arrow: false, accent: true)
    #mf-ortho(48pt, yb + 5pt, 56pt, yb + 5pt, arrow: true, accent: true)

    #vtable(56pt, yb, [L0 (bit 47)], [0], [0], [ptr → L1], [1], two-entry: true)
    #vtable(148pt, yb, [L1 (46–36)], [0], [2033], [ptr → L2], [2047])
    #vtable(240pt, yb, [L2 (35–25)], [0], [282], [ptr → L3], [2047])
    #vtable(332pt, yb, [L3 (24–14)], [0], [385], [0x048D15], [2047], is-leaf: true)

    // L0 slot 0 (center yb+11) -> L1 base (yb+5)
    #mf-ortho(124pt, yb + 11pt, 136pt, yb + 11pt, arrow: false, accent: true)
    #mf-ortho(136pt, yb + 11pt, 136pt, yb + 5pt, arrow: false, accent: true)
    #mf-ortho(136pt, yb + 5pt, 148pt, yb + 5pt, arrow: true, accent: true)
    // L1 -> L2, L2 -> L3
    #for x0 in (216pt, 308pt) {
      let mid = x0 + 12pt
      mf-ortho(x0, yb + 27pt, mid, yb + 27pt, arrow: false, accent: true)
      mf-ortho(mid, yb + 27pt, mid, yb + 5pt, arrow: false, accent: true)
      mf-ortho(mid, yb + 5pt, x0 + 24pt, yb + 5pt, arrow: true, accent: true)
    }
    // Leaf L3 -> Physical address box
    #mf-ortho(400pt, yb + 27pt, 418pt, yb + 27pt, arrow: true, accent: true)
    #mf-at(418pt, yb + 11pt, mf-node(84pt, 32pt, [0x123456A9C], sub: [0x048D15 | 0x2A9C], neutral: true, font-size: 6.9pt))

    #mf-at(0pt, 172pt, box(width: 504pt, align(center, text(size: 6.4pt, fill: mf-muted)[Each highlighted slot supplies the physical base address of the next table (a 47-bit ARM64 address space skips L0 and begins at L1).])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Four-level radix-tree page walk for `0x7F1234606A9C` → `0x123456A9C` under (a) x86-64 4 KiB pages and (b) ARM64 16 KiB pages, where each indexed entry points to the base of the next table until the leaf yields the physical frame.],
) <fig-page-walk>

Each leaf entry stores more than a physical frame number (@fig-pte-bits). Hardware checks the Present (`P`), Writable (`W`), User, and No-Execute (`NX`) bits before permitting the access, and sets the Accessed (`A`) bit on any read and the Dirty (`D`) bit on any write. The operating system scans those Accessed and Dirty bits during memory reclaim to identify cold pages and find pages that must be written back to disk before eviction (@sec-reclaim-mglru). On x86-64, the CPU will not install a TLB entry unless the page is present and the Accessed bits are set at every level along the walk @intel-sdm.

#figure(
  mf-bytefield(
    (
      (name: [NX], hi: 63, lo: 63, neutral: true),
      (name: [PKU/OS], hi: 62, lo: 52, neutral: true),
      (name: [Physical frame], hi: 51, lo: 12),
      (name: [OS], hi: 11, lo: 9, neutral: true),
      (name: [G/PAT], hi: 8, lo: 7, neutral: true),
      (name: [D], hi: 6, lo: 6, accent: true),
      (name: [A], hi: 5, lo: 5, accent: true),
      (name: [Attr/U/W/P], hi: 4, lo: 0),
    ),
    total-width: 240pt,
    row-height: 24pt,
    unit: "bit",
    min-width: 20pt,
  ),
  kind: image,
  caption: [An x86-64 4 KiB last-level page-table entry (64 bits), showing permissions (`NX`, `U/W/P`), cache attributes (`PAT`, `PCD`, `PWT` in `Attr`), Global (`G`), protection keys (`PKU`, bits 62–59), and hardware-updated Accessed (`A`) and Dirty (`D`) bits @intel-sdm.],
) <fig-pte-bits>

In practice, most page walks cost far less than four DRAM trips for two reasons. First, page-table entries reside in the regular L1, L2, and L3 data caches just like program data, and cores add small dedicated _paging-structure caches_ that remember recent PML4, PDPT, and PD entries @intel-sdm. A walk whose upper levels hit in those caches needs only a single leaf PTE read from L2, L3, or DRAM. Second, modern out-of-order cores run multiple hardware page-table walkers simultaneously: Intel's Golden Cove core supports four concurrent data-side walks @intel-opt, and AMD's Zen 4 and Zen 5 cores deploy six hardware walkers @amd-sog-zen4 @amd-sog-zen5. Parallel walkers keep translation misses from serializing independent loads until the leaf PTE table itself overflows L2 and L3.

== TLB reach, 16 KiB pages, and huge pages in between <sec-tlb-reach>

Randomly probing a 4 GiB hash table mapped with 4 KiB pages touches 1,048,576 distinct virtual pages. Even if upper page-table levels stay warm in hardware caches, the 1,048,576 leaf PTEs alone occupy 8 MiB of memory, four times our reference model's 2 MiB L2 cache, forcing repeated page-table reads out to L3 or DRAM on top of every data cache miss.

Processors cache recent translations in a hierarchy of Translation Lookaside Buffers (TLBs). A TLB's _reach_ is simply entry count times page size: the widest span of memory a program can touch randomly without taking a miss. Under 4 KiB pages, our reference model's 64-entry L1 data TLB covers just 256 KiB, and its 2,048-entry shared L2 TLB covers 8 MiB (@tab-tlb-reach). Doubling the number of entries buys only a factor of two, whereas enlarging the page size multiplies reach by 4×, 16×, or 512×.#footnote[The reference model matches AMD Zen 3's 64 L1 and 2,048 L2 entries. Newer cores enlarge the tables modestly: Intel Golden Cove has 96 L1 load TLB and 2,048 L2 entries @bakhvalov-2024; AMD Zen 4 has 72 L1 and 3,072 L2 entries @amd-sog-zen4; Zen 5 reaches 96 L1 and 4,096 L2 entries @amd-sog-zen5.]

#figure(
  {
    set text(size: 8.0pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto, 1fr),
      align: (left, right, right, left),
      stroke: none,
      inset: (x: 4.5pt, y: 3.4pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Page size], [64 L1], [2,048 L2], [Hardware note]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [4 KiB], [256 KiB], [8 MiB], [x86-64 default],
      [16 KiB], [1 MiB], [32 MiB], [Host A; AMD 4-PTE],
      [64 KiB], [4 MiB], [128 MiB], [Arm Contiguous],
      [2 MiB], [128 MiB], [4 GiB], [PMD huge page],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Model TLB reach across page sizes for 64 L1 and 2,048 L2 entries. Coalesced 16 KiB (AMD Zen 4/5 merging four 4 KiB PTEs) and 64 KiB (ARM64 Contiguous bit merging sixteen 4 KiB PTEs) rows apply only when hardware merges aligned contiguous entries @amd-sog-zen4 @arm-arm.],
) <tab-tlb-reach>

Moving from 4 KiB to 16 KiB base pages, as on Host A, quadruples TLB reach with no allocator changes, lifting 2,048 entries from 8 MiB to 32 MiB. @plt-translation watches Host A's TLBs run out by walking a random cycle with one pointer per 16 KiB page, staggered across cache sets so even a 256 MiB virtual span touches only 1 MiB of data, far below the 16 MiB L2.

Through 160 pages, or 2.5 MiB, a load takes 1.00 ns. At 192 pages (3 MiB), latency jumps to 2.51 ns and stays flat through 32 MiB, pointing to an L1 data TLB of roughly 160 entries while all 2,048 touched lines still fit inside the 128 KiB L1d. At 48 MiB, data capacity enters first: those 3,072 lines spill out of L1d into L2 at 5.90 ns. Then translation takes over again. At 64 MiB the walk touches only 256 KiB of data inside the 16 MiB L2, yet latency jumps to 14.01 ns and climbs to 15.84 ns at 256 MiB as L2 TLB misses trigger cached page-table walks.#footnote[First-touch write faults timed before warming settle at 0.75 to 0.84 µs per 16 KiB page across spans from 8 MiB to 256 MiB (`b5-translation`, median of 11 P-core runs on Host A; 12 MiB measured 0.836 µs).]

#figure(
  mf-plot(
    (
      (
        label: [Host A P-core (native 16 KiB pages)],
        points: _b5-rows.map(r => (r.x, r.median)),
        accent: true,
        label-at: 10,
        label-pos: "above",
      ),
    ),
    x-label: [Virtual address span (log scale)],
    y-label: [Latency (ns)],
    x-log: true,
    width: 504pt,
    height: 156pt,
    x-range: (0.2, 320.0),
    y-range: (0.0, 18.0),
    x-ticks: (
      (0.25, [256 KiB]),
      (1, [1 MiB]),
      (2.5, [2.5 MiB]),
      (8, [8 MiB]),
      (32, [32 MiB]),
      (64, [64 MiB]),
      (256, [256 MiB]),
    ),
    y-ticks: ((0, [0]), (3, [3]), (6, [6]), (9, [9]), (12, [12]), (15, [15]), (18, [18])),
    knees: (
      (x: 2.5, label: [L1 DTLB (≈160 × 16 KiB)]),
      (x: 64, label: [L2 TLB walk (≥64 MiB)]),
    ),
  ),
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Random one-node-per-page walk on a Host A P-core with 16 KiB pages (median of 11 runs): latency steps from 1.00 ns to 2.51 ns past 2.5 MiB (L1 DTLB reach), rises to 5.90 ns at 48 MiB as data spills past L1d's 2,048 lines at 32 MiB into L2, and jumps to 14.01--15.84 ns from 64 to 256 MiB as L2 TLB misses trigger cached page walks.],
) <plt-translation>

Stepping up to 2 MiB huge pages stops the x86-64 walk one level early at the Page Directory (`PMD`), eliminating the entire leaf PT layer and stretching 2,048 entries to 4 GiB. On 29 SPEC CPU2006 benchmarks measured with 2 MiB huge pages, 15 stayed within 1 percent of 4 KiB performance because their working sets fit inside the small-page TLB or streamed sequentially, while six gained 1 to 4 percent, four gained 4 to 8 percent, two gained 10 percent, and two random-access workloads jumped 22 and 27 percent @bakhvalov-2024.

A natural impulse is to turn on 2 MiB huge pages globally, since they cut a page-table level and stretch TLB reach 512-fold. Three production costs punish that choice. First, on initial allocation the kernel must zero-clear every byte before handing the frame to user space: clearing 2 MiB at our model's #box[60 GB/s] takes roughly 35 µs, against 1 to 3 µs for a 4 KiB fault or 1.1 µs to clear 64 KiB. Second, internal fragmentation pins an entire 2 MiB frame in RAM even if a sparse allocator keeps only one 64-byte object alive inside it. Third, when free memory is fragmented, allocating a contiguous 2 MiB chunk can stall the faulting thread while the kernel compacts physical pages @linux-thp.

Setting Linux Transparent Huge Pages (THP) to `always` belongs in a benchmark configuration rather than a latency-sensitive production default. Run latency-sensitive services under `madvise` and request 2 MiB mappings only for large, dense, long-lived heaps such as database buffer pools or hash arenas.#footnote[Pair `madvise` with `defer+madvise` defragmentation so background compaction handles ordinary regions while explicitly advised heaps still compact when needed @linux-thp.] Batch jobs that allocate and fill their full heap up front can reasonably keep `always`, because one-time fault clearing amortizes over minutes of compute.

Linux _multi-size Transparent Huge Pages_ (mTHP) fill the gap between 4 KiB and 2 MiB with intermediate power-of-two folios such as 16 KiB and 64 KiB @linux-thp. `madvise(2)` takes no page size: calling `MADV_HUGEPAGE` simply marks the region eligible so the kernel picks the largest enabled size that fits (@lst-mthp) @man-pages @linux-thp.#footnote[On Linux 7.4, 2 MiB PMD mappings default to `inherit` while smaller mTHP sizes default to `never`; operators opt in per size via `/sys/kernel/mm/transparent_hugepage/hugepages-<size>kB/enabled` or the `thp_anon=` boot parameter. Because `AnonHugePages` in `/proc/self/smaps` counts PMD-sized mappings only, verify smaller mTHP allocations through the system-wide `anon_fault_alloc` and `anon_fault_fallback` sysfs counters @linux-thp.]

#figure(
  mf-code(```c
  size_t len = 256UL << 20;
  void *p = mmap(NULL, len,
    PROT_READ | PROT_WRITE,
    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  /* Mark region eligible; sysfs sets mTHP */
  madvise(p, len, MADV_HUGEPAGE);
  /* Prefault first; check smaps and sysfs */
  memset(p, 0, len);
  ```),
  kind: raw,
  caption: [Marking an anonymous arena eligible for transparent huge pages. `madvise(2)` carries no size argument; enabled mTHP sizes are selected by sysfs or `thp_anon=` @linux-thp @man-pages.],
) <lst-mthp>

Hardware determines what 64 KiB mTHP actually speeds up. Unlike 2 MiB PMD mappings, mTHP allocations remain mapped through ordinary 4 KiB PTEs. On every architecture, that still helps two kernel paths: one page fault populates 16 adjacent entries at once with roughly 1.1 µs of clearing, and kernel reclaim tracks one folio instead of 16 individual pages.

Extending TLB reach, however, depends on whether the CPU merges adjacent PTEs into one TLB slot. ARM64 exposes an explicit Contiguous hint in each descriptor that lets hardware merge 16 aligned 4 KiB entries into one 64 KiB TLB slot @arm-arm.#footnote[ARM64's Contiguous hint sits at descriptor bit 52 and also merges 128 aligned 16 KiB entries into a single 2 MiB TLB slot @arm-arm.] AMD Zen 4 and Zen 5 opportunistically coalesce four aligned 4 KiB entries into one 16 KiB TLB group, so a 64 KiB folio uses four slots rather than one yet still quadruples L2 TLB reach to 48 MiB on Zen 4 and 64 MiB on Zen 5 @amd-sog-zen4 @amd-sog-zen5 @solomon-pte-2023.#footnote[AMD coalescing triggers only when virtual alignment, physical alignment, permissions, and Accessed/Dirty bits match across all four adjacent PTEs @amd-sog-zen4 @solomon-pte-2023.] Intel documents no equivalent PTE coalescing in the manuals checked @intel-sdm @intel-opt. Where the TLB does not coalesce entries, treat 64 KiB mTHP as a page-fault and folio-reclaim optimization; promise fewer TLB misses only on ARM64 with its Contiguous bit or at 16 KiB granularity on AMD Zen cores.

== Translating while the cache looks up <sec-parallel-translation>

An L1 data hit returns a word to the execution units in four or five cycles, leaving no slack to finish a TLB lookup before starting the cache array access. Cores hide translation latency by launching both lookups in parallel on the same cycle (@fig-parallel-lookup).

#figure(
  mf-canvas(240pt, 128pt)[
    // Top virtual address bar
    #mf-at(4pt, 2pt, mf-node(116pt, 20pt, [Virtual Page Number], sub: [bits 47–12 (4 KiB)], neutral: true, font-size: 7pt))
    #mf-at(120pt, 2pt, mf-node(116pt, 20pt, [Page Offset (untranslated)], sub: [set index + byte offset], font-size: 7pt))

    // Left path: TLB -> Physical Frame
    #mf-ortho(62pt, 22pt, 62pt, 40pt, arrow: true)
    #mf-at(12pt, 40pt, mf-node(100pt, 24pt, [L1 Data TLB], sub: [64–96 entries (PCID/ASID)], font-size: 7.2pt))
    #mf-ortho(62pt, 64pt, 62pt, 84pt, arrow: true, accent: true)
    #mf-at(66pt, 68pt, text(size: 6.3pt, fill: mf-accent)[physical frame])

    // Right path: L1d SRAM array lookup
    #mf-ortho(178pt, 22pt, 178pt, 40pt, arrow: true)
    #mf-at(128pt, 40pt, mf-node(100pt, 24pt, [L1d SRAM Ways], sub: [read tags + data for set], font-size: 7.2pt))
    #mf-ortho(178pt, 64pt, 178pt, 84pt, arrow: true, accent: true)
    #mf-at(182pt, 68pt, text(size: 6.3pt, fill: mf-accent)[way tags])

    // Tag compare (accented)
    #mf-at(32pt, 84pt, mf-node(176pt, 22pt, [Physical Tag Compare (all ways)], sub: [hit selects matching way's bytes], accent: true, font-size: 7.2pt))
    #mf-at(0pt, 112pt, box(width: 240pt, align(center, text(size: 6.4pt, fill: mf-muted)[No alias hazard while set index fits inside page offset])))
  ],
  kind: image,
  caption: [Parallel virtually indexed, physically tagged L1 lookup: the TLB translates the page number while the L1d array reads candidate tags using untranslated page-offset bits, meeting at the physical tag compare.],
) <fig-parallel-lookup>

Because the bits inside the page offset do not change during translation, the core feeds the set index straight from the virtual address into the L1 data array while the TLB translates the upper virtual page number into a physical frame. By the time the SRAM sense amplifiers return the candidate tags and lines for all ways of that set, the TLB has delivered the physical frame number, and comparators match that physical frame against every way's physical tag in one step. Architecture literature calls this design a _virtually indexed, physically tagged_ (VIPT) cache.

That parallel overlap answers the question left open in @sec-vipt-strides: why 4 KiB-page x86 cores stop at 64 L1 sets while 16 KiB-page ARM64 cores reach 256 sets. Without extra anti-aliasing hardware, the set-index bits must stay identical before and after translation, which confines them inside the page offset: `sets * line size <= page size`. In @fig-vipt-4k-16k, our running virtual address `0x7F1234606A9C` maps to physical address `0x123456A9C`. Under a 4 KiB page, only 12 bits stay untranslated: six select the byte offset inside the 64-byte line and six select one of 64 sets, capping an alias-free cache at 32 KiB with 8 ways or 48 KiB with 12 ways, with our address in set 42. Under a 16 KiB page, bits 12 and 13 stay untranslated too, widening the set index to 256 sets and reaching 128 KiB at 8 ways or 192 KiB at 12. In our running address, bits 13 and 12 hold the binary value `10` (decimal 2), shifting the set index to `2 * 64 + 42 = 170` and the physical tag to `0x048D15`. The classic 32 KiB L1 data cache was simply a consequence of pairing a 4 KiB page with 8-way associativity.

#figure(
  mf-canvas(240pt, 122pt)[
    // Column widths aligned across both rows:
    //   [47..14] = 88pt, [13..12] = 44pt, [11..6] = 56pt, [5..0] = 52pt (sum = 240pt)
    #let x1 = 88pt
    #let x2 = 132pt
    #let x3 = 188pt

    // Shared bit-index header
    #let bidx(x, w, hi, lo) = {
      mf-at(x, 0pt, box(width: w, height: 9pt, inset: (x: 1.5pt), align(left + horizon, text(size: 6.4pt, fill: mf-muted)[#hi])))
      mf-at(x, 0pt, box(width: w, height: 9pt, inset: (x: 1.5pt), align(right + horizon, text(size: 6.4pt, fill: mf-muted)[#lo])))
    }
    #bidx(0pt, 88pt, 47, 14)
    #bidx(x1, 44pt, 13, 12)
    #bidx(x2, 56pt, 11, 6)
    #bidx(x3, 52pt, 5, 0)

    // Row 1: 4 KiB page (boundary at bit 12)
    #mf-at(0pt, 11pt, text(size: 7pt, weight: "bold", fill: mf-stroke)[4 KiB page (64 sets, 32 or 48 KiB L1 data)])
    #mf-at(0pt, 22pt, rect(width: x2, height: 22pt, inset: 0pt, fill: mf-bg-white, stroke: mf-stroke-w + mf-stroke, align(center + horizon)[
      #text(size: 7.4pt, weight: "bold")[Tag (translated)]
      #linebreak()
      #text(font: mf-mono, size: 6.2pt, fill: mf-muted)[0x123456]
    ]))
    #mf-at(x2, 22pt, rect(width: 56pt, height: 22pt, inset: 0pt, fill: mf-bg-neutral, stroke: mf-stroke-w + mf-stroke, align(center + horizon)[
      #text(size: 7.4pt, weight: "bold")[Set = 42]
      #linebreak()
      #text(font: mf-mono, size: 6.2pt, fill: mf-muted)[101010]
    ]))
    #mf-at(x3, 22pt, rect(width: 52pt, height: 22pt, inset: 0pt, fill: mf-bg-neutral, stroke: mf-stroke-w + mf-stroke, align(center + horizon)[
      #text(size: 7.4pt, weight: "bold")[Offset]
      #linebreak()
      #text(font: mf-mono, size: 6.2pt, fill: mf-muted)[28]
    ]))
    #place(top + left, line(start: (x1, 22pt), end: (x1, 25pt), stroke: 0.5pt + mf-muted))
    #place(top + left, line(start: (x1, 41pt), end: (x1, 44pt), stroke: 0.5pt + mf-muted))

    // Row 1 untranslated bracket under bits 11..0
    #place(top + left, line(start: (x2, 46pt), end: (x2, 49pt), stroke: 0.5pt + mf-muted))
    #place(top + left, line(start: (x2, 49pt), end: (240pt, 49pt), stroke: 0.5pt + mf-muted))
    #place(top + left, line(start: (240pt, 46pt), end: (240pt, 49pt), stroke: 0.5pt + mf-muted))
    #mf-at(x2, 50pt, box(width: 108pt, align(center, text(size: 6.5pt, fill: mf-muted)[untranslated 4 KiB offset `0xA9C`])))

    // Row 2: 16 KiB page (boundary at bit 14)
    #mf-at(0pt, 66pt, text(size: 7pt, weight: "bold", fill: mf-stroke)[16 KiB page (256 sets, 128 or 192 KiB L1 data)])
    #mf-at(0pt, 77pt, rect(width: x1, height: 22pt, inset: 0pt, fill: mf-bg-white, stroke: mf-stroke-w + mf-stroke, align(center + horizon)[
      #text(size: 7.4pt, weight: "bold")[Tag (translated)]
      #linebreak()
      #text(font: mf-mono, size: 6.2pt, fill: mf-muted)[0x048D15]
    ]))
    #mf-at(x1, 77pt, rect(width: 44pt, height: 22pt, inset: 0pt, fill: mf-accent-fill, stroke: 0.8pt + mf-accent, align(center + horizon)[
      #text(size: 7.2pt, weight: "bold", fill: mf-accent)[High bits]
      #linebreak()
      #text(font: mf-mono, size: 6.2pt, fill: mf-accent)[10 (2)]
    ]))
    #mf-at(x2, 77pt, rect(width: 56pt, height: 22pt, inset: 0pt, fill: mf-bg-neutral, stroke: mf-stroke-w + mf-stroke, align(center + horizon)[
      #text(size: 7.4pt, weight: "bold")[Low bits]
      #linebreak()
      #text(font: mf-mono, size: 6.2pt, fill: mf-muted)[101010 (42)]
    ]))
    #mf-at(x3, 77pt, rect(width: 52pt, height: 22pt, inset: 0pt, fill: mf-bg-neutral, stroke: mf-stroke-w + mf-stroke, align(center + horizon)[
      #text(size: 7.4pt, weight: "bold")[Offset]
      #linebreak()
      #text(font: mf-mono, size: 6.2pt, fill: mf-muted)[28]
    ]))

    // Row 2 combined set bracket under bits 13..6 + untranslated note
    #place(top + left, line(start: (x1, 101pt), end: (x1, 104pt), stroke: 0.5pt + mf-accent))
    #place(top + left, line(start: (x1, 104pt), end: (x3, 104pt), stroke: 0.5pt + mf-accent))
    #place(top + left, line(start: (x3, 101pt), end: (x3, 104pt), stroke: 0.5pt + mf-accent))
    #mf-at(x1 - 2pt, 106pt, box(width: 104pt, align(center, text(size: 6.5pt, weight: "bold", fill: mf-accent)[Set = 170 (2 × 64 + 42)])))
    #mf-at(x3, 106pt, box(width: 52pt, align(center, text(size: 6.4pt, fill: mf-muted)[`0x2A9C`])))
  ],
  kind: image,
  caption: [With 4 KiB pages, `0x7F1234606A9C` selects set 42; with 16 KiB pages, bits 12 and 13 remain untranslated and extend the index to select set 170.],
) <fig-vipt-4k-16k>

More sets are possible under 4 KiB pages, but then the system must handle duplicate mappings. With 128 sets, translated bit 12 enters the set index, so two distinct virtual addresses mapped to the same physical frame, called _synonyms_ or aliases, can hash into different L1 sets; a store through one then leaves stale data sitting in the other set on the same core. Operating systems can prevent synonyms through _page coloring_, pairing each virtual page only with physical frames whose upper index bits match, though partitioning free RAM into color pools risks exhausting one color while other frames sit idle. Hardware can instead probe alternate sets on a miss or track in L2 which L1 sets hold copies, buying a larger L1 without adding ways at the cost of extra area and energy.

Parallel translation stays fast only if TLB entries survive routine thread switches. On older x86 designs, writing a new page-table root into `CR3` flushed every non-global TLB entry, forcing the incoming process to rebuild its translations from scratch. Modern x86-64 hardware provides a 12-bit Process-Context Identifier (PCID, 4,096 distinct IDs) on each TLB tag so loading `CR3` with bit 63 set switches address spaces without discarding other processes' entries @intel-sdm, and ARM64 does the same with an Address Space Identifier (ASID) on non-global (`nG`) entries @arm-arm. In practice, Linux keeps a small rolling per-CPU pool of active PCIDs rather than assigning all 4,096 hardware IDs globally, and splits each active context into a user PCID and a kernel PCID when Kernel Page Table Isolation (PTI) is enabled @linux-pti.#footnote[Linux tracks six dynamic user ASIDs per CPU (`TLB_NR_DYN_ASIDS = 6`), reserving matching user/kernel pairs under PTI. Even with PCID enabled, switching page tables at every system call under PTI adds a `CR3` write costing on the order of a hundred cycles on kernel entry and exit, while sacrificing global kernel TLB entries costs under 1 percent; without PCID, every system call would flush the user TLB @linux-pti.] That boundary cost returns when we examine hardware isolation and confidential virtual machines in @sec-confidential-memory.

== TLB shootdowns and device translation <sec-shootdowns>

Unmapping one 4 KiB page on a 64-core server can interrupt the other 63 cores, spending 31.5 µs of aggregate CPU time at 0.5 µs per interrupted core in our reference model before the kernel may safely hand that physical frame to another process.

Hardware keeps every core's L1 and L2 data caches coherent automatically, so why must software invalidate remote TLBs by hand? Page-table entries change far less frequently than ordinary program variables, and broadcasting every translation edit across high-core-count coherence meshes historically added routing complexity that x86 designers declined to pay. Intel's architecture manual states the contract bluntly: the processor does not keep cached translations consistent with page tables in memory, so software must invalidate stale entries on every CPU using those tables before reusing a freed frame @intel-sdm.

On x86-64 Linux, that software invalidation takes the form of a _TLB shootdown_ (@fig-shootdown). Suppose Core 0 unmaps a range via `munmap(2)` or tightens a page's permissions. Core 0 clears the leaf PTE in memory, sends an Inter-Processor Interrupt (IPI) to every other CPU running threads of the same process, and spins until every target core traps into its interrupt handler, runs `INVLPG` to purge the stale mapping, and writes back an acknowledgment.#footnote[On x86-64, `INVLPG` clears both the target TLB entry and any cached paging-structure entries for the current PCID @intel-sdm. Linux mitigates shootdown frequency by skipping cores idling in lazy TLB mode so they flush on their next context switch, collapsing flushes wider than 33 pages into a single full-TLB flush, and batching page-reclaim shootdowns through `arch_tlbbatch_flush`.] Single-page unmaps and unbatched memory-mapped file eviction remain the worst case (@sec-mmap-collapse).

#figure(
  mf-canvas(240pt, 122pt)[
    // Initiating core
    #mf-at(4pt, 4pt, mf-node(82pt, 24pt, [Core 0], sub: [edits PTE in RAM], font-size: 7.2pt))
    // Peer cores on right
    #mf-at(146pt, 4pt, mf-node(90pt, 20pt, [Core 1 (active)], sub: [IPI → INVLPG], neutral: true, font-size: 6.9pt))
    #mf-at(146pt, 34pt, mf-node(90pt, 20pt, [Core 2 (active)], sub: [IPI → INVLPG], neutral: true, font-size: 6.9pt))
    #mf-at(146pt, 64pt, mf-node(90pt, 24pt, [Core N (slowest)], sub: [delayed interrupt], accent: true, font-size: 6.9pt))

    // Outbound IPI distribution bus cleanly down x = 112pt
    #mf-ortho(86pt, 14pt, 146pt, 14pt, arrow: true)
    #place(top + left, line(start: (112pt, 14pt), end: (112pt, 70pt), stroke: 0.6pt + mf-stroke))
    #mf-ortho(112pt, 44pt, 146pt, 44pt, arrow: true)
    #mf-ortho(112pt, 70pt, 146pt, 70pt, arrow: true)
    #mf-at(92pt, 2pt, text(size: 6.3pt, fill: mf-muted)[IPI broadcast])

    // Wait box on Core 0 and separate return ack below the IPI line
    #mf-ortho(45pt, 28pt, 45pt, 64pt, arrow: true, accent: true)
    #mf-at(4pt, 64pt, mf-node(82pt, 24pt, [Core 0 waits], sub: [blocked on slowest], accent: true, font-size: 7pt))
    #mf-ortho(146pt, 81pt, 86pt, 81pt, arrow: true, accent: true)
    #mf-at(92pt, 84pt, box(width: 48pt, align(center, text(size: 6.3pt, weight: "bold", fill: mf-accent)[last ack])))

    #mf-at(0pt, 104pt, box(width: 240pt, align(center, text(size: 6.4pt, fill: mf-muted)[Frame cannot be reused until every active core acknowledges])))
  ],
  kind: image,
  caption: [An x86-64 TLB shootdown: Core 0 updates the page table, interrupts peer cores sharing the address space, and stalls until the slowest core completes its invalidation.],
) <fig-shootdown>

Software shootdown latency scales steeply with core and socket count. Unmapping a page across 16 cores on two sockets takes roughly 6 µs, and scaling to 120 cores across eight sockets stretches a single shootdown to 80 µs, with raw IPI delivery alone consuming 2.7 µs and 6.6 µs @kumar-latr-2018.#footnote[Measured on Linux 4.10 by Kumar et al. @kumar-latr-2018.] Worse, the initiating core waits on the tail latency of whichever peer core is masked inside a kernel critical section or virtual-machine exit.

Hardware broadcast invalidation removes the interrupt handler from that critical path. ARM64 processors invalidate remote cores directly in hardware using Inner-Shareable broadcast `TLBI` instructions followed by a `DSB ISH` completion barrier with no IPI required, falling back to a full flush only on very large ranges @arm-arm. AMD introduced an analogous x86 extension, `INVLPGB` paired with `TLBSYNC`, allowing a core to broadcast invalidations across the coherence fabric without trapping peer cores @amd-apm2. Linux added `INVLPGB` support in kernel 6.15 for multithreaded processes; in kernel testing, enabling hardware broadcast cut TLB invalidation from 40 percent down to roughly 4 percent of CPU time, and fixing a newly exposed LRU-lock bottleneck then more than doubled loop throughput from 527,000 to 1,157,000 loops/s @linux-invlpgb-v14.#footnote[Measured on a 36-core AMD Milan server running the `tlb_flush2_threads` microbenchmark @linux-invlpgb-v14.]

Peripheral devices performing direct memory access need their own translation layer. An Input-Output Memory Management Unit (IOMMU) sits between PCIe devices and DRAM, translating the DMA addresses programmed by a device driver into physical frames while confining each device to its authorized buffers @linux-dma-api. Like CPU cores, IOMMUs cache translations internally, and PCIe devices supporting Address Translation Services may cache translations on the device itself in a device-side _IOTLB_ @amd-iommu-spec. Tearing down a DMA mapping requires issuing an invalidate command to the IOMMU and, where enabled, invalidating device-side IOTLB entries before reusing the page. Because per-operation map and unmap calls stall on those invalidations and kernel page pinning, high-throughput storage and network engines allocate long-lived pinned buffer pools once and reuse them across millions of transfers (@sec-io-uring).

Data loads are only half of what a processor fetches from memory. Every machine instruction sits in RAM too, and when a large binary overflows its instruction cache or branch predictor, an out-of-order core starves just as abruptly as it does on a DRAM pointer chase (@sec-instruction-supply).
