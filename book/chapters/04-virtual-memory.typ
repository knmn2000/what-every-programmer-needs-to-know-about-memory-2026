#import "../memfig.typ": *

#let _b5-rows = {
  csv("../../artifacts/host_a/b5-translation.summary.csv")
    .slice(1)
    .filter(r => r.at(2) == "pcore" and r.at(6) == "load_latency")
    .map(r => (x: float(r.at(5)) / 1048576.0, median: float(r.at(9))))
    .sorted(key: r => r.x)
}

= Virtual Memory

== A private address space <sec-private-address-space>

Suppose two running programs both map an integer variable `x` at the same virtual address, `0x7F1234606A9C`, write a value into it, sleep for a second, and print it back. Process 1 stores `7` at `0x7F1234606A9C` and reads back `7`. Process 2 stores `8` at `0x7F1234606A9C` and reads back `8`. Neither write touched the other's integer, even though both programs used the same address at the same time.

Without hardware translation, sharing one pool of physical RAM between two programs would force every binary either to rewrite its pointers at load time or to trust every neighbor not to trample its stack and heap. Virtual memory solves both problems with a per-process map from virtual _pages_ to physical _frames_ in DRAM. Process 1 and Process 2 can both keep code and variables at `0x7F1234606A9C` while pointing to separate physical frames, and a large buffer that looks contiguous to your code can sit across scattered frames in RAM.#footnote[On Linux, all threads of a process share one `mm_struct` that tracks contiguous virtual ranges with uniform permissions as Virtual Memory Areas (VMAs) inside a maple tree @linux-process-addrs.]

Hardware enforces read, write, execute, and user-mode bits on every access @intel-sdm. Leave an unmapped _guard page_ directly below a thread stack or beside a heap arena, and any overrun that lands in that unmapped page triggers a hardware fault at zero per-load software cost.

After `fork(2)`, parent and child don't copy gigabytes of private memory up front: both initially share the physical frames behind their writable private pages, and the kernel write-protects both mappings @man-pages. Reads run at full speed against the shared frames. While a frame is still shared, the first write to that page triggers a copy-on-write fault that allocates a fresh frame, copies 4 KiB (or 16 KiB on Host A), marks the writer's entry writable, and resumes. Even so, duplicating huge page tables on `fork(2)` isn't free, so a process with millions of small-page mappings still pays fork latency before touching a single copied page.

Follow one resident 4 KiB private page through a `fork(2)`. The page contributes 4 KiB to each process's resident set size (RSS) while occupying a single 4 KiB frame in RAM. After the parent writes to that shared page, two frames now hold 8 KiB, while each process's individual RSS still counts 4 KiB.

Redis can trigger these copies whenever writes arrive during a `BGSAVE` snapshot. A forked Python `multiprocessing` worker can trigger them by merely touching objects, because each touch updates a reference count in the object's header. Each first write to a shared page allocates a private frame, pushing physical memory toward twice the original footprint while per-process RSS barely moves. To see real physical memory growth under copy-on-write, watch proportional set size (PSS) in `/proc/<pid>/smaps_rollup` or the container's `memory.current`.

A 2 GiB `malloc` request can return in microseconds for illustration. If the allocator uses a fresh anonymous `mmap(2)` without prefaulting, Linux reserves the virtual range in the kernel without backing it with physical frames @bakhvalov-2024 @man-pages.#footnote[Passing `MAP_POPULATE` asks Linux to prefault pages ahead of time, though `mmap(2)` still succeeds if some cannot be populated immediately; `MAP_NORESERVE` skips swap-space reservation, so a later write can raise `SIGSEGV` if physical memory runs out @man-pages.] What you don't have yet is 2 GiB of RAM: with 4 KiB pages, the real allocation cost arrives later as 524,288 minor page faults when you first write each page (@sec-folios-faults).

== Page tables and the cost of a walk <sec-page-walk>

A single load whose translation misses every cache can turn into five memory accesses, and only the last one fetches your data. The first four read page tables to find the physical frame. If all five miss the CPU caches and reach 75 ns DRAM in our model, one 4-byte load stretches to 375 ns, or 1,500 cycles on a 4 GHz core.

Size a flat page table for one process. On a 48-bit virtual address space with 4 KiB pages, $2^36$ virtual pages exist per process. Storing one 8-byte Page Table Entry (PTE) per page in a flat array would take 512 GiB of RAM per process, even for a shell holding a few megabytes. A four-level radix tree avoids that bill by allocating lower-level tables only for the virtual ranges a process actually maps @bakhvalov-2024.

For a 4-level x86-64 walk with 4 KiB pages, the first three lookups locate page tables and the fourth returns the physical frame number @intel-sdm. Every table is itself 4 KiB and holds 512 eight-byte entries, so picking one slot takes 9 bits. Hardware slices bits 47 through 12 of the virtual address into four 9-bit indices, while bits 11 through 0 pass straight through as the byte offset inside the page.

In walk order, those four tables are the Page Map Level 4 (PML4), Page Directory Pointer Table (PDPT), Page Directory (PD), and Page Table (PT) @intel-sdm.#footnote[Linux names the same four levels `PGD`, `PUD`, `PMD`, and `PTE`, inserting `P4D` when 5-level paging is enabled.]

@fig-page-walk traces our running virtual address `0x7F1234606A9C` to physical address `0x123456A9C` under both 4 KiB and 16 KiB pages. Start with panel (a), the 4 KiB walk. The low 12 bits give offset `0xA9C` (decimal 2,716), which the walk never touches, and the four 9-bit slices decode up front as PML4 slot `254`, PDPT slot `72`, PD slot `419`, and PT slot `6`.

Now cover every column after PML4. The virtual address already gives you slot `72` for the second table, but nothing in it says where that table sits in RAM. The hardware page-table walker reads the root base from control register `CR3`, adds `254 * 8`, and fetches entry `254`, which supplies the physical base of the PDPT. It repeats that step at slots `72`, `419`, and `6`. Slot `6` is the leaf: it holds physical frame `0x123456` instead of another table. Put offset `0xA9C` back on the end and you have `0x123456A9C`.

ARM64 with a 16 KiB page granule, as on Host A, uses the same walk with wider tables @arm-arm. A full 16 KiB table holds 2,048 eight-byte descriptors, so a full index uses 11 bits instead of 9. The low 14 bits of `0x7F1234606A9C` give the 16 KiB offset `0x2A9C`, matching the low 14 bits of `0x123456A9C` so one address pair illustrates both page sizes.#footnote[Those two addresses share their low bits up to 64 KiB, not at 2 MiB, so a 2 MiB superpage mapping would require a 2 MiB-aligned pair.]

Above bit 13, a 48-bit ARM64 virtual address leaves only bit 47 as a 1-bit level 0 index (`0`), followed by three 11-bit indices: level 1 slot `2033`, level 2 slot `282`, and level 3 slot `385`. A 47-bit virtual address space skips level 0 and starts straight at level 1 @arm-arm.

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

    #mf-at(0pt, 172pt, box(width: 504pt, align(center, text(size: 6.4pt, fill: mf-muted)[Each non-leaf slot supplies the physical base of the next table, and the leaf gives the frame (a 47-bit ARM64 address space skips L0).])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Four-level radix-tree page walk for `0x7F1234606A9C` → `0x123456A9C` under (a) x86-64 4 KiB pages and (b) ARM64 16 KiB pages, where each indexed entry points to the base of the next table until the leaf yields the physical frame.],
) <fig-page-walk>

Each leaf entry stores more than a physical frame number (@fig-pte-bits). Hardware checks the Present (`P`), Writable (`W`), User, and No-Execute (`NX`) bits before permitting the access, and sets the Accessed (`A`) bit on any read and the Dirty (`D`) bit on any write.

The operating system scans those Accessed and Dirty bits during memory reclaim to find cold pages and locate modified pages that must be written back to disk before eviction (@sec-reclaim-mglru). On x86-64, the CPU won't cache a finished translation unless the page is present and the Accessed bits are set at every level along the walk @intel-sdm.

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

In practice, most page walks delay a program far less than four back-to-back DRAM trips would, for two reasons. First, page-table entries sit inside the regular L1, L2, and L3 data caches just like program data, and cores add small _paging-structure caches_ that remember recent PML4, PDPT, and PD entries @intel-sdm. A cached page-directory entry can leave just the leaf PTE to read from L2, L3, or DRAM.

Second, modern out-of-order cores overlap independent walks across several hardware walkers: Intel's Golden Cove core runs four concurrent data-side walks @intel-opt, and AMD's Zen 4 and Zen 5 cores deploy six hardware walkers @amd-sog-zen4 @amd-sog-zen5. Parallel walkers keep translation misses from serializing independent loads until the leaf PTE table itself overflows L2 and L3.

== TLB reach, 16 KiB pages, and huge pages in between <sec-tlb-reach>

Randomly probing a 4 GiB hash table mapped with 4 KiB pages touches 1,048,576 distinct virtual pages. Even if upper page-table levels stay warm, those 1,048,576 leaf PTEs alone take 8 MiB, four times our model's 2 MiB L2 cache. On a translation miss, a leaf PTE that also misses L2 must come from L3 or DRAM on top of the data load itself.

Processors cache recent translations in a hierarchy of Translation Lookaside Buffers (TLBs). A TLB's _reach_ is entry count times page size: the maximum bytes covered by cached translations of that page size.

With 4 KiB pages, our model's 64-entry L1 data TLB covers 256 KiB, and its 2,048-entry shared L2 TLB covers 8 MiB (@tab-tlb-reach). Doubling entries buys a factor of two, whereas enlarging the page size multiplies reach by 4×, 16×, or 512×.#footnote[The reference model matches AMD Zen 3's 64 L1 and 2,048 L2 entries. Newer cores enlarge the tables modestly: Intel Golden Cove has 96 L1 load TLB and 2,048 L2 entries @bakhvalov-2024; AMD Zen 4 has 72 L1 and 3,072 L2 entries @amd-sog-zen4; Zen 5 reaches 96 L1 and 4,096 L2 entries @amd-sog-zen5.]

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

Moving from 4 KiB to 16 KiB base pages, as on Host A, quadruples TLB reach with no allocator changes, lifting 2,048 entries from 8 MiB to 32 MiB. In @plt-translation, Host A walks a random cycle with one pointer per 16 KiB page, staggered across cache sets so even a 256 MiB virtual span touches only 1 MiB of data, well below the 16 MiB L2.

Follow the curve across the 2.5 MiB line. Through 160 pages, or 2.5 MiB, a load takes 1.00 ns; at 192 pages (3 MiB) it steps up to 2.51 ns and stays flat through 32 MiB. Because all 2,048 touched lines at 32 MiB still fit inside the 128 KiB L1d, data capacity can't explain that step; our reading of it is an L1 data TLB of roughly 160 entries.

At 48 MiB data capacity takes over: the walk touches 3,072 lines, spilling out of L1d into L2 at 5.90 ns.

At 64 MiB the walk visits 4,096 pages, where one 64-byte line per page gives only 256 KiB of data inside the 16 MiB L2. Latency rises to 14.01 ns at 64 MiB and 15.84 ns at 256 MiB, consistent with L2 TLB misses triggering cached page-table walks.#footnote[First-touch write faults timed before warming settle at 0.75 to 0.84 µs per 16 KiB page across spans from 8 MiB to 256 MiB (`b5-translation`, median of 11 P-core runs on Host A; 12 MiB measured 0.836 µs).]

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
      (x: 64, label: box(width: 120pt)[Possible L2 TLB misses (≥64 MiB)]),
    ),
  ),
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Random one-node-per-page walk on a Host A P-core with 16 KiB pages (median of 11 runs): latency steps from 1.00 ns to 2.51 ns past 2.5 MiB (consistent with L1 DTLB reach), rises to 5.90 ns at 48 MiB as data spills past L1d's 2,048 lines at 32 MiB into L2, and climbs to 14.01--15.84 ns from 64 to 256 MiB, consistent with L2 TLB misses triggering cached page walks.],
) <plt-translation>

Stepping up to 2 MiB huge pages stops the x86-64 walk one level early at the Page Directory (`PMD`), dropping the leaf PT layer altogether. At a fixed 2,048 entries, moving from 4 KiB to 2 MiB pages stretches model TLB reach 512-fold, from 8 MiB to 4 GiB (@tab-tlb-reach).

Of 29 SPEC CPU2006 benchmarks measured with 2 MiB huge pages, 15 stayed within 1 percent of 4 KiB performance because their working sets fit inside the small-page TLB or streamed sequentially @bakhvalov-2024. Six gained 1 to 4 percent, four gained 4 to 8 percent, two gained 10 percent, and the last two random-access workloads jumped 22 and 27 percent @bakhvalov-2024.

Turning 2 MiB huge pages on globally trades that reach against three production costs. First, on initial allocation the kernel must zero-clear every byte before handing the frame to user space: at #box[60 GB/s] in our model, clearing 2 MiB takes about 35 µs and clearing 64 KiB takes 1.1 µs, compared with 1 to 3 µs for an entire 4 KiB fault. Second, internal fragmentation pins an entire 2 MiB frame even if a sparse allocator keeps one 64-byte object alive inside it. Third, once free RAM fragments, allocating a contiguous 2 MiB chunk can stall the faulting thread while the kernel compacts physical pages @linux-thp.

Setting Linux Transparent Huge Pages (THP) to `always` belongs in a benchmark configuration, not a latency-sensitive production default. Run latency-sensitive services under `madvise` and request 2 MiB mappings only for large, dense, long-lived heaps such as database buffer pools or hash arenas.#footnote[Pair `madvise` with `defer+madvise` defragmentation so background compaction handles ordinary regions while explicitly advised heaps still compact when needed @linux-thp.] Batch jobs that allocate and fill their full heap up front can reasonably keep `always`, amortizing one-time zeroing over minutes of compute.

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
  caption: [Marking an anonymous arena eligible for transparent huge pages. `madvise(2)` carries no page-size argument; enabled mTHP sizes are selected by sysfs or `thp_anon=` @linux-thp @man-pages.],
) <lst-mthp>

Unlike 2 MiB PMD mappings, mTHP allocations remain mapped through ordinary base-page PTEs. With 4 KiB base pages, that still helps two kernel paths on every architecture: one 64 KiB page fault populates 16 adjacent entries at once with roughly 1.1 µs of clearing, and kernel reclaim tracks one folio instead of 16 individual pages.

Extending TLB reach, however, depends on whether the CPU merges adjacent PTEs into one TLB slot. ARM64 exposes an explicit Contiguous hint in each descriptor that lets hardware merge 16 aligned 4 KiB entries into one 64 KiB TLB slot @arm-arm.#footnote[ARM64's Contiguous hint sits at descriptor bit 52 and also merges 128 aligned 16 KiB entries into a single 2 MiB TLB slot @arm-arm.]

AMD Zen 4 and Zen 5 opportunistically coalesce four aligned 4 KiB entries into one 16 KiB TLB group. A 64 KiB folio still takes four slots rather than one, yet coalescing quadruples L2 TLB reach to 48 MiB on Zen 4 and 64 MiB on Zen 5 @amd-sog-zen4 @amd-sog-zen5 @solomon-pte-2023.#footnote[AMD coalescing triggers only when virtual alignment, physical alignment, permissions, and Accessed/Dirty bits match across all four adjacent PTEs @amd-sog-zen4 @solomon-pte-2023.]

Intel documents no equivalent PTE coalescing in the manuals we checked @intel-sdm @intel-opt. Where the TLB doesn't coalesce entries, treat 64 KiB mTHP as a page-fault and folio-reclaim optimization; expect fewer TLB misses only on ARM64 with its Contiguous bit or at 16 KiB granularity on AMD Zen 4 and Zen 5 when all four adjacent entries qualify.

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

Look at the page offset in @fig-parallel-lookup. Those bits don't change during translation, so the core feeds the set index from the virtual address into the L1 data array while the TLB translates the upper virtual page number into a physical frame.

By the time the SRAM sense amplifiers return candidate tags and lines for all ways of that set, the TLB has delivered the physical frame number. Comparators match it against every way's physical tag in one step. Architecture literature calls this design a _virtually indexed, physically tagged_ (VIPT) cache.

That parallel overlap answers the question left open in @sec-vipt-strides: why 4 KiB-page x86 cores stop at 64 L1 sets while 16 KiB-page ARM64 cores reach 256 sets. Without extra anti-aliasing hardware, the set-index bits must stay identical before and after translation, confining them inside the page offset: `sets * line size <= page size`.

Try it on our running virtual address `0x7F1234606A9C`, which maps to physical address `0x123456A9C` (@fig-vipt-4k-16k). Under a 4 KiB page, only 12 bits stay untranslated. Six select the byte offset inside the 64-byte line, and the six left over select one of 64 sets, landing our address in set 42. At 64 sets of 64-byte lines, each way adds 4 KiB, so an alias-free cache tops out at 32 KiB with 8 ways or 48 KiB with 12. The classic 32 KiB L1 data cache is that 8-way case.

A 16 KiB page leaves bits 12 and 13 untranslated too. Two more index bits give you 256 sets, reaching 128 KiB at 8 ways or 192 KiB at 12. In our running address, bits 13 and 12 hold binary `10` (decimal 2), shifting the set index to `2 * 64 + 42 = 170` and the physical tag to `0x048D15`.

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

More sets are possible under 4 KiB pages, but then the system must handle duplicate mappings. With 128 sets, translated bit 12 enters the set index. Two distinct virtual addresses mapped to the same physical frame, called _synonyms_ or aliases, can then land in different L1 sets, and a store through one leaves stale data sitting in the other set on the same core.

Operating systems can keep aliases in the same set through _page coloring_, pairing each virtual page only with physical frames whose upper index bits match. Partitioning free RAM into color pools risks exhausting one color while other frames sit idle. Hardware can instead probe alternate sets on a miss or track in L2 which L1 sets hold copies, buying a larger L1 without adding ways at the cost of extra area and energy.

Switching address spaces can discard translations the next process will need. On older x86 designs, writing a new page-table root into `CR3` flushed every non-global TLB entry, forcing the incoming process to rebuild its translations from scratch. Modern x86-64 hardware attaches a 12-bit Process-Context Identifier (PCID, 4,096 distinct IDs) to each TLB tag: with PCID enabled, other contexts' entries can survive a switch, and loading `CR3` with bit 63 set retains entries for the target PCID too @intel-sdm. ARM64 does the same with an Address Space Identifier (ASID) on non-global (`nG`) entries @arm-arm.

In practice, Linux keeps a small rolling per-CPU pool of active PCIDs rather than assigning all 4,096 hardware IDs globally. With Kernel Page Table Isolation (PTI) enabled, even a system call can require a page-table switch between separate user and kernel PCIDs (@sec-confidential-memory) @linux-pti.#footnote[Linux tracks six dynamic user ASIDs per CPU (`TLB_NR_DYN_ASIDS = 6`), reserving matching user/kernel pairs under PTI. Even with PCID enabled, switching page tables at every system call under PTI adds a `CR3` write costing on the order of a hundred cycles on kernel entry and exit, while sacrificing global kernel TLB entries costs under 1 percent; without PCID, every system call would flush the user TLB @linux-pti.]

== TLB shootdowns and device translation <sec-shootdowns>

Unmap one 4 KiB page on a 64-core server and you can interrupt the other 63 cores. At 0.5 µs per interrupted core in our model, those 63 handlers consume 31.5 µs of aggregate CPU time. Meanwhile, the core that started the unmap waits for the slowest acknowledgment before the kernel may safely reuse that physical frame.

Hardware keeps every core's L1 and L2 data caches coherent automatically, so why must software invalidate remote TLBs by hand? Picture Core 0 clearing a page-table entry in RAM. The next page walk on Core 1 would find that entry empty, yet Core 1 has no reason to start one: a hit in its own TLB still hands back the old frame number.

A coherent store updates the page table in memory without invalidating a translation Core 1 already cached @intel-sdm. Broadcasting every translation edit across high-core-count coherence meshes trades extra routing complexity against rare page-table updates. Software must therefore invalidate stale entries on every CPU using those tables before reusing a freed frame @intel-sdm.

On x86-64 Linux, that software invalidation takes the form of a _TLB shootdown_ (@fig-shootdown). On the single-page IPI path, suppose Core 0 unmaps a range via `munmap(2)` or tightens a page's permissions. It clears the leaf PTE for an unmap (or writes the tighter permissions), sends an Inter-Processor Interrupt (IPI) to every other CPU running threads of the same process, and spins. Each target core traps into its interrupt handler, runs `INVLPG` to purge the stale mapping, and writes back an acknowledgment; Core 0 can't continue until the last one arrives.#footnote[On x86-64, `INVLPG` clears both the target TLB entry and any cached paging-structure entries for the current PCID @intel-sdm. Linux mitigates shootdown frequency by skipping cores idling in lazy TLB mode so they flush on their next context switch, collapsing flushes wider than 33 pages into a single full-TLB flush, and batching page-reclaim shootdowns through `arch_tlbbatch_flush`.] Single-page unmaps and unbatched memory-mapped file eviction remain the worst case (@sec-mmap-collapse).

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

Software shootdown latency scales steeply with core and socket count. Unmapping a page across 16 cores on two sockets takes roughly 6 µs, and scaling to 120 cores across eight sockets stretches a shootdown to 80 µs @kumar-latr-2018. Raw IPI delivery alone takes 2.7 µs and 6.6 µs on those setups @kumar-latr-2018.#footnote[Measured on Linux 4.10 by Kumar et al. @kumar-latr-2018.] Worse, the initiating core waits on the tail latency of whichever peer core is masked inside a kernel critical section or virtual-machine exit.

Hardware broadcast invalidation removes the interrupt handler from that critical path. On ARM64, an Inner-Shareable `TLBI` broadcasts the invalidation in hardware and a following `DSB ISH` waits for completion, with no IPI required @arm-arm. For very large ranges, Linux can flush the whole address space instead. AMD added an analogous x86 extension, `INVLPGB` paired with `TLBSYNC`, letting a core broadcast invalidations across the coherence fabric without trapping peer cores @amd-apm2.

Linux added `INVLPGB` support in kernel 6.15 for multithreaded processes. In kernel testing, hardware broadcast cut TLB invalidation from 40 percent down to roughly 4 percent of CPU time @linux-invlpgb-v14. Fixing a newly exposed LRU-lock bottleneck then more than doubled loop throughput, from 527,000 to 1,157,000 loops/s @linux-invlpgb-v14.#footnote[Measured on a 36-core AMD Milan server running the `tlb_flush2_threads` microbenchmark @linux-invlpgb-v14.]

On systems using IOMMU translation, peripheral devices performing direct memory access pass through a translation layer of their own. A driver programs a receive buffer's DMA address into a PCIe network card; on each device access, the Input-Output Memory Management Unit (IOMMU) translates that address into a physical frame and confines the card to authorized buffers @linux-dma-api. Like CPU cores, IOMMUs cache translations internally, and with Address Translation Services enabled, a PCIe card can cache translations on the device itself in a device-side _IOTLB_ @amd-iommu-spec.

Once DMA finishes, tearing down that mapping requires invalidating the IOMMU's cached entry and, where enabled, any device-side IOTLB copy before the page is reused. Mapping and unmapping on every transfer stalls on those invalidations, and paths that pin user pages per operation add pinning overhead too, so high-throughput storage and network engines pin long-lived buffer pools once and reuse them across millions of transfers (@sec-io-uring).

The core also needs a steady stream of machine instructions. When a large binary overflows its instruction cache or branch predictor, an out-of-order core starves just as abruptly as it does on a DRAM pointer chase (@sec-instruction-supply).
