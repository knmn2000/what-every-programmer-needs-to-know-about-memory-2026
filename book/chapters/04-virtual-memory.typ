#import "../memfig.typ": *

= Virtual Memory

Every address in a program is a virtual address that the processor must translate into a physical DRAM address before the memory controller can read a byte. Chapter 3 already leaned on one boundary of that translation, because virtually indexed L1 caches draw their set index from bits inside the page offset (@sec-vipt-strides). This chapter follows the translation path from a process's private address map down to page-table walks, Translation Lookaside Buffer (TLB) reach, and cross-core invalidation.

== A private address space <sec-private-address-space>

Running two programs on shared physical memory without hardware translation would force every binary either to relocate its pointers at load time or to trust every other process not to overwrite its stack and heap. Virtual memory solves both problems by interposing a per-process mapping from virtual pages to physical frames. Two processes can both place code at the exact same virtual address while pointing to distinct physical frames, and a large buffer that looks contiguous to user code can sit across scattered frames in DRAM.

Linux represents a process's address space through a shared `mm_struct` (shared by all threads of the process) that tracks contiguous virtual ranges with uniform permissions as Virtual Memory Areas (VMAs), stored in a maple tree for lookup and modification @linux-process-addrs. Hardware enforces those permissions on every access through read, write, execute, and user-mode bits in the page tables @intel-sdm. Leaving an unmapped _guard page_ directly below a thread stack or beside a heap arena turns an out-of-bounds access into a hardware fault at zero per-load software cost.

Address translation also turns process creation and allocation into lazy promises. Calling `fork(2)` does not immediately duplicate a process's gigabytes of private memory; instead, the kernel copies the page tables and task metadata while marking shared writable pages read-only for both parent and child @man-pages. Reads continue at full speed against the shared frames, and only the first store to a shared page triggers a copy-on-write fault that allocates a fresh physical frame, copies 4 KiB (or 16 KiB on Host A), updates the writing process's page-table entry to writable, and resumes execution. Even so, duplicating large page tables on `fork(2)` is not free, which is why huge processes with millions of small-page mappings notice fork latency before touching a single copied page.

Ordinary anonymous allocations follow the same deferred contract. A `mmap(2)` call reserves a virtual range in the kernel's VMA tree without backing those addresses with physical frames until the program touches them @bakhvalov-2024 @man-pages. Passing `MAP_POPULATE` asks the kernel to prefault pages ahead of time, though `mmap(2)` still succeeds if some pages cannot be populated immediately; passing `MAP_NORESERVE` skips swap-space reservation altogether, which means a later write can raise `SIGSEGV` if physical memory runs out @man-pages. Calling `malloc` for 2 GiB therefore finishes in microseconds, while the real allocation cost arrives later as thousands of page faults when the program first writes each page (@sec-folios-faults).

== Page tables and the cost of a walk <sec-page-walk>

A single load whose translation misses every cache can turn into five memory accesses: four page-table reads to find the physical frame, followed by the load itself. If all five reads miss the CPU caches and reach 75 ns DRAM in our timing model, one 4-byte load stretches to 375 ns, or 1,500 cycles on a 4 GHz core.

Why organize translations as four nested tables rather than one flat array indexed directly by virtual page number? On a 48-bit virtual address space with 4 KiB pages, $2^36$ virtual pages exist per process. Storing one 8-byte Page Table Entry (PTE) for every page in a flat array would consume 512 GiB of RAM for every single running process, even a shell holding a few megabytes of memory. A nested radix tree avoids allocating a contiguous array and creates lower-level tables only for virtual ranges that the process actually maps @bakhvalov-2024.

On x86-64 with 4-level paging and 4 KiB pages, hardware slices bits 47 through 12 of a virtual address into four 9-bit indices, each selecting one of 512 eight-byte entries inside a 4 KiB table: Page Map Level 4 (PML4, Linux `PGD`), Page Directory Pointer Table (PDPT, Linux `PUD`), Page Directory (PD, Linux `PMD`), and Page Table (PT, Linux `PTE`) @intel-sdm. Bits 11 through 0 pass straight through as the byte offset inside the 4 KiB page.

Trace our running virtual address `0x7F1234606A9C` mapping to physical address `0x123456A9C` under both 4 KiB and 16 KiB pages (@fig-page-walk). For 4 KiB pages, the low 12 bits give offset `0xA9C` (decimal 2,716), while the four 9-bit slices above bit 11 decode as PML4 index `254`, PDPT index `72`, PD index `419`, and PT index `6`. The hardware page-table walker reads the root table pointer from control register `CR3`, adds `254 * 8` to fetch the PML4 entry, follows its frame address through indices `72`, `419`, and `6`, and combines the resulting physical frame `0x123456` with offset `0xA9C` to form `0x123456A9C`.

On ARM64 with a 16 KiB page granule (as on Host A), each 16 KiB table holds 2,048 eight-byte descriptors, so each level consumes 11 address bits instead of 9 @arm-arm. The low 14 bits of `0x7F1234606A9C` form the 16 KiB page offset `0x2A9C`, which matches the low 14 bits of `0x123456A9C` so the same address pair illustrates both page sizes. (Notice a subtle boundary: those two addresses share their low bits only up to 64 KiB, not at 2 MiB, so a 2 MiB superpage mapping would require a 2 MiB-aligned pair.) Above bit 13, a 48-bit ARM64 virtual address uses bit 47 alone as a 1-bit level 0 index (`0`), followed by three 11-bit indices: level 1 index `2033`, level 2 index `282`, and level 3 index `385`; a 47-bit virtual address space skips level 0 and starts its walk directly at level 1 @arm-arm.

#figure(
  mf-canvas(504pt, 168pt)[
    // Top panel: x86-64 4 KiB walk (y = 0..76)
    #mf-at(0pt, 0pt, text(size: 7.5pt, weight: "bold")[(a) x86-64 4-level walk (4 KiB pages): 0x7F1234606A9C → 0x123456A9C])
    #mf-at(2pt, 14pt, mf-node(44pt, 22pt, [CR3], sub: [root], neutral: true, font-size: 7.2pt))
    #mf-ortho(46pt, 25pt, 62pt, 25pt, arrow: true)
    #mf-at(62pt, 14pt, mf-node(66pt, 22pt, [PML4], sub: [idx 254 (b47–39)], font-size: 7pt))
    #mf-ortho(128pt, 25pt, 144pt, 25pt, arrow: true)
    #mf-at(144pt, 14pt, mf-node(66pt, 22pt, [PDPT], sub: [idx 72 (b38–30)], font-size: 7pt))
    #mf-ortho(210pt, 25pt, 226pt, 25pt, arrow: true)
    #mf-at(226pt, 14pt, mf-node(66pt, 22pt, [PD], sub: [idx 419 (b29–21)], font-size: 7pt))
    #mf-ortho(292pt, 25pt, 308pt, 25pt, arrow: true)
    #mf-at(308pt, 14pt, mf-node(72pt, 22pt, [PT (leaf PTE)], sub: [idx 6 (b20–12)], accent: true, font-size: 7pt))
    #mf-ortho(380pt, 25pt, 398pt, 25pt, arrow: true, accent: true)
    #mf-at(398pt, 14pt, mf-node(104pt, 22pt, [0x123456A9C], sub: [frame 0x123456 | 0xA9C], neutral: true, font-size: 7pt))
    #mf-at(62pt, 42pt, box(width: 230pt, height: 14pt, stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.4pt, fill: mf-muted)[Upper levels cached in paging-structure caches])))
    #mf-at(308pt, 42pt, box(width: 72pt, align(center, text(size: 6.4pt, weight: "bold", fill: mf-accent)[leaf frame + flags])))

    // Divider
    #place(top + left, line(start: (0pt, 72pt), end: (504pt, 72pt), stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt))))

    // Bottom panel: ARM64 16 KiB walk (y = 80..162)
    #mf-at(0pt, 80pt, text(size: 7.5pt, weight: "bold")[(b) ARM64 16 KiB granule (48-bit VA): 0x7F1234606A9C → 0x123456A9C])
    #mf-at(2pt, 96pt, mf-node(44pt, 22pt, [TTBR0], sub: [root], neutral: true, font-size: 7.2pt))
    #mf-ortho(46pt, 107pt, 62pt, 107pt, arrow: true)
    #mf-at(62pt, 96pt, mf-node(66pt, 22pt, [Level 0], sub: [idx 0 (bit 47)], font-size: 7pt))
    #mf-ortho(128pt, 107pt, 144pt, 107pt, arrow: true)
    #mf-at(144pt, 96pt, mf-node(66pt, 22pt, [Level 1], sub: [idx 2033 (b46–36)], font-size: 7pt))
    #mf-ortho(210pt, 107pt, 226pt, 107pt, arrow: true)
    #mf-at(226pt, 96pt, mf-node(66pt, 22pt, [Level 2], sub: [idx 282 (b35–25)], font-size: 7pt))
    #mf-ortho(292pt, 107pt, 308pt, 107pt, arrow: true)
    #mf-at(308pt, 96pt, mf-node(72pt, 22pt, [Level 3 (leaf)], sub: [idx 385 (b24–14)], accent: true, font-size: 7pt))
    #mf-ortho(380pt, 107pt, 398pt, 107pt, arrow: true, accent: true)
    #mf-at(398pt, 96pt, mf-node(104pt, 22pt, [0x123456A9C], sub: [frame 0x048D15 | 0x2A9C], neutral: true, font-size: 7pt))
    #mf-at(62pt, 126pt, box(width: 440pt, align(left, text(size: 6.5pt, fill: mf-muted)[Each 16 KiB table holds 2,048 entries (11 index bits); a 47-bit virtual address space skips Level 0 and starts directly at Level 1. Offset 0x2A9C spans bits 13–0.])))
    #mf-at(0pt, 150pt, box(width: 504pt, align(center, text(size: 6.4pt, style: "italic", fill: mf-muted)[4 KiB leaf entry carries frame 0x123456 (bits 47–12); 16 KiB leaf entry carries frame 0x048D15 (bits 47–14); both yield 0x123456A9C.])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Walking the running virtual address `0x7F1234606A9C` to physical address `0x123456A9C` under (a) x86-64 4 KiB pages and (b) ARM64 16 KiB pages, with the leaf entry accented in each.],
) <fig-page-walk>

Each leaf entry stores more than a physical frame number (@fig-pte-bits). Hardware checks the Present (`P`), Writable (`W`), User, and No-Execute (`NX`) bits before permitting the access, and sets the Accessed (`A`) bit on any read and the Dirty (`D`) bit on any write. The operating system scans those Accessed and Dirty bits during memory reclaim to identify cold pages and find pages that must be written back to disk before eviction (@sec-reclaim-mglru). On x86-64, the CPU will not install a TLB entry unless the page is present and the Accessed bits are set at every level along the walk @intel-sdm.

#figure(
  mf-bytefield(
    (
      (name: [NX], hi: 63, lo: 63, neutral: true),
      (name: [OS/Resv], hi: 62, lo: 52, neutral: true),
      (name: [Physical frame], hi: 51, lo: 12),
      (name: [OS], hi: 11, lo: 7, neutral: true),
      (name: [D], hi: 6, lo: 6, accent: true),
      (name: [A], hi: 5, lo: 5, accent: true),
      (name: [U/W/P], hi: 4, lo: 0),
    ),
    total-width: 240pt,
    row-height: 24pt,
    unit: "bit",
    min-width: 22pt,
  ),
  kind: image,
  caption: [An x86-64 4 KiB last-level page-table entry (64 bits), highlighting the Accessed (`A`) and Dirty (`D`) bits updated by hardware and inspected by kernel reclaim.],
) <fig-pte-bits>

In practice, most page walks cost far less than four DRAM trips for two reasons. First, page-table entries reside in the regular L1, L2, and L3 data caches just like program data, and cores add small dedicated _paging-structure caches_ that remember recent PML4, PDPT, and PD entries @intel-sdm. A walk whose upper levels hit in those caches needs only a single leaf PTE read from L2, L3, or DRAM. Second, modern out-of-order cores run multiple hardware page-table walkers simultaneously: Intel's Golden Cove core supports four concurrent data-side walks @intel-opt, and AMD's Zen 4 and Zen 5 cores deploy six hardware walkers @amd-sog-zen4 @amd-sog-zen5. Parallel walkers keep translation misses from serializing independent loads until the leaf PTE table itself overflows L2 and L3.

== TLB reach, 16 KiB pages, and huge pages in between <sec-tlb-reach>

Randomly probing a 4 GiB hash table mapped with 4 KiB pages touches 1,048,576 distinct virtual pages. Even if upper page-table levels stay warm in hardware caches, the 1,048,576 leaf PTEs alone occupy 8 MiB of memory, four times our reference model's 2 MiB L2 cache, forcing repeated page-table reads out to L3 or DRAM on top of every data cache miss.

Processors avoid walking page tables on every memory access by caching recent virtual-to-physical mappings in a hierarchy of Translation Lookaside Buffers (TLBs). A TLB's _reach_ is the maximum memory span it can cover without taking a miss: the number of entries multiplied by the page size each entry maps. In our reference model (matching AMD Zen 3's hierarchy), a 64-entry L1 data TLB covers only 256 KiB under 4 KiB pages, and a 2,048-entry shared L2 TLB covers 8 MiB (@tab-tlb-reach). Recent microarchitectures widen those tables (Golden Cove provides 96 L1 load TLB entries and 2,048 L2 entries @bakhvalov-2024, AMD Zen 4 provides 72 L1 and 3,072 L2 entries @amd-sog-zen4, and Zen 5 reaches 96 L1 and 4,096 L2 entries @amd-sog-zen5), yet doubling TLB entry count still buys only a factor of two, whereas enlarging the page size multiplies reach by 4×, 16×, or 512×.

#figure(
  {
    set text(size: 8.0pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto, auto),
      align: (left, right, right, left),
      stroke: none,
      inset: (x: 2.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Page size], [64 L1], [2,048 L2], [Hardware note]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [4 KiB], [256 KiB], [8 MiB], [x86-64 & Linux default],
      [16 KiB], [1 MiB], [32 MiB], [Host A; AMD 4-PTE merge],
      [64 KiB], [4 MiB], [128 MiB], [Arm Contiguous (16 × 4 KiB)],
      [2 MiB], [128 MiB], [4 GiB], [PMD huge page (1 entry)],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Model TLB reach across page sizes for 64 L1 and 2,048 L2 entries. Coalesced 16 KiB (AMD Zen 4/5) and 64 KiB (ARM64 Contiguous bit) rows apply only when hardware merges aligned contiguous entries @amd-sog-zen4 @arm-arm.],
) <tab-tlb-reach>

Moving from 4 KiB to 16 KiB base pages (as on Host A) immediately quadruples TLB reach without special allocator support, lifting 2,048 entries from 8 MiB to 32 MiB. Stepping up to 2 MiB huge pages stops the x86-64 walk one level early at the Page Directory (`PMD`), eliminating the entire leaf PT layer and stretching 2,048 entries to 4 GiB. On 29 SPEC CPU2006 benchmarks compiled and measured with 2 MiB huge pages, 15 stayed within 1 percent of 4 KiB performance because their working sets fit inside the small-page TLB or streamed sequentially, while six gained 1 to 4 percent, four gained 4 to 8 percent, two gained 10 percent, and two random-access workloads jumped 22 and 27 percent @bakhvalov-2024.

If 2 MiB pages eliminate an entire page-table level and stretch TLB reach 512-fold, why not enable them everywhere? Large pages carry three concrete penalties. First, on initial allocation the kernel must zero-clear every byte before handing the frame to user space: clearing 2 MiB at our model's #box[60 GB/s] takes roughly 35 µs (compared with 1 to 3 µs for a 4 KiB fault or 1.1 µs to clear 64 KiB). Second, internal fragmentation pins an entire 2 MiB frame in RAM even if a sparse allocator keeps only one 64-byte object alive inside it. Third, when free memory is fragmented, allocating a contiguous 2 MiB chunk can stall the faulting thread while the kernel compacts physical pages @linux-thp.

Setting Linux Transparent Huge Pages (THP) to `always` is therefore a benchmark configuration rather than a safe production default. Run latency-sensitive services under `madvise` (with defragmentation set to `defer+madvise` so background compaction handles non-advised regions while explicit hints still compact when needed @linux-thp), and request 2 MiB mappings only for large, dense, long-lived heaps such as database buffer pools or hash arenas. Batch jobs that allocate and fill their full heap up front can reasonably keep `always`, because one-time fault clearing amortizes over minutes of compute.

Linux _multi-size Transparent Huge Pages_ (mTHP) fill the gap between 4 KiB and 2 MiB with intermediate power-of-two folios such as 16 KiB and 64 KiB @linux-thp. On Linux 7.4, PMD-sized 2 MiB pages default to `inherit` while smaller mTHP sizes default to `never`; operators opt in per size through `/sys/kernel/mm/transparent_hugepage/hugepages-<size>kB/enabled` or the `thp_anon=` boot parameter. `madvise(2)` takes no page size. Calling `MADV_HUGEPAGE` simply marks the VMA eligible so the kernel chooses the largest enabled size that fits (@lst-mthp) @man-pages @linux-thp. Because `AnonHugePages` in `/proc/self/smaps` counts PMD-sized mappings only, verify smaller mTHP allocations through the system-wide `anon_fault_alloc` and `anon_fault_fallback` sysfs counters.

#figure(
  mf-code(```c
  size_t len = 256UL << 20;
  void *p = mmap(NULL, len,
    PROT_READ | PROT_WRITE,
    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  /* Mark VMA eligible; sysfs sets mTHP sizes */
  madvise(p, len, MADV_HUGEPAGE);
  /* Prefault first; check smaps and sysfs */
  memset(p, 0, len);
  ```),
  kind: raw,
  caption: [Marking an anonymous arena eligible for transparent huge pages. `madvise(2)` carries no size argument; enabled mTHP sizes are selected by sysfs or `thp_anon=` @linux-thp @man-pages.],
) <lst-mthp>

Hardware determines what 64 KiB mTHP actually speeds up. Unlike 2 MiB PMD mappings, mTHP allocations stay mapped through ordinary 4 KiB PTEs: one page fault populates 16 adjacent entries at once (cutting fault count up to 16× with only ~1.1 µs of clearing) and kernel reclaim tracks one folio instead of 16 individual pages. Extending TLB reach, however, requires the core to coalesce adjacent PTEs into one TLB slot. ARM64 exposes an explicit Contiguous hint (bit 52 of the descriptor), allowing hardware to merge 16 aligned 4 KiB entries into one 64 KiB TLB entry (or 128 entries of 16 KiB into 2 MiB) @arm-arm. AMD Zen 4 and Zen 5 opportunistically coalesce four aligned 4 KiB entries into a 16 KiB group (provided virtual alignment, physical alignment, permissions, and Accessed/Dirty bits all match), meaning a 64 KiB folio occupies four TLB entries rather than one, though coalescing still quadruples Zen 4's 3,072-entry L2 reach from 12 MiB to 48 MiB and Zen 5's 4,096 entries to 64 MiB @amd-sog-zen4 @amd-sog-zen5 @solomon-pte-2023. Intel documents no equivalent PTE coalescing in the manuals checked @intel-sdm @intel-opt. Where the TLB does not coalesce entries, treat 64 KiB mTHP as a page-fault and folio-reclaim optimization; promise fewer TLB misses only on ARM64 with its Contiguous bit or (at 16 KiB coalescing granularity) on AMD Zen cores.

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

Because the bits inside the page offset do not change during translation, the core can feed the cache's set index directly into the L1 data SRAM while the TLB simultaneously translates the upper virtual page number into a physical frame. By the time the SRAM sense amplifiers return the tags and data for all ways of that set, the TLB has supplied the physical frame number, and comparators match that physical frame against every way's physical tag in one step.

That overlap is the translation-side reason behind the L1 capacity rule derived in @sec-vipt-strides: `sets * line size <= page size`. With 4 KiB pages and 64-byte lines, only 6 untranslated bits (bits 11 through 6) remain above the byte offset, capping an alias-free cache at 64 sets (32 KiB at 8 ways, or 48 KiB at 12 ways). With 16 KiB pages, 8 untranslated bits supply 256 sets (128 KiB at 8 ways, or 192 KiB at 12 ways). If a cache takes set-index bits from above the page offset without extra anti-aliasing hardware, two distinct virtual addresses mapped to the same physical frame (_synonyms_) can hash into different L1 sets, leaving two inconsistent copies of the same physical cache line on one core. Either the operating system must enforce page coloring so shared virtual addresses match on those upper index bits, or hardware must add reverse-lookup / aliasing checks across all candidate sets.

Parallel translation stays fast only if TLB entries survive routine thread switches. On older x86 designs, writing a new page-table root into `CR3` flushed every non-global TLB entry, forcing the incoming process to rebuild its working-set translations from scratch. Modern x86-64 adds a 12-bit Process-Context Identifier (PCID) to each TLB tag: setting bit 63 when loading `CR3` switches address spaces without discarding cached entries belonging to other PCIDs @intel-sdm. ARM64 achieves the same persistence by tagging non-global (`nG`) entries with an Address Space Identifier (ASID) @arm-arm. Linux maintains up to 4,096 active PCIDs on x86-64, dropping to 2,048 when Kernel Page Table Isolation (PTI) splits every process into a user PCID and a kernel PCID @linux-pti. Even with PCID enabled, switching page tables at every system call under PTI adds a `CR3` write costing on the order of a hundred cycles on kernel entry and exit (while sacrificing global kernel TLB entries costs under 1 percent); without PCID, every system call would flush the user TLB @linux-pti. That boundary cost returns when we examine hardware isolation and confidential virtual machines in @sec-confidential-memory.

== TLB shootdowns and device translation <sec-shootdowns>

Unmapping one 4 KiB page on a 64-core server can interrupt the other 63 cores, spending 31.5 µs of aggregate CPU time (at 0.5 µs per interrupted core in our reference model) before the kernel may safely hand that physical frame to another process.

Hardware keeps every core's L1 and L2 data caches coherent automatically, so why must software invalidate remote TLBs by hand? Page-table entries change far less frequently than ordinary program variables, and broadcasting every translation edit across high-core-count cache-coherence meshes historically added routing complexity that x86 designers declined to pay. Intel's architecture manual states the contract bluntly: the processor does not keep cached translations consistent with page tables in memory, so software must invalidate stale entries on every CPU using those tables before reusing a freed frame @intel-sdm.

On x86-64 Linux, that software invalidation takes the form of a _TLB shootdown_ (@fig-shootdown). Suppose Core 0 unmaps a range via `munmap(2)` or changes a page's permissions. Core 0 clears the leaf PTE in memory, sends an Inter-Processor Interrupt (IPI) to every other CPU actively running the same `mm_struct`, and spins until every target core traps into its interrupt handler, executes `INVLPG` (which clears both the target TLB entry and any cached paging-structure entries for the current PCID @intel-sdm), and writes back an acknowledgment. Linux skips cores idling in lazy TLB mode (letting them flush on their next context switch), converts flushes wider than 33 pages into a single full-TLB flush, and batches page-reclaim shootdowns through `arch_tlbbatch_flush` rather than interrupting cores one page at a time. Single-page unmaps and unbatched memory-mapped file eviction remain the worst case (@sec-mmap-collapse).

#figure(
  mf-canvas(240pt, 122pt)[
    // Initiating core
    #mf-at(4pt, 4pt, mf-node(82pt, 24pt, [Core 0], sub: [edits PTE in RAM], font-size: 7.2pt))
    // Peer cores on right
    #mf-at(146pt, 4pt, mf-node(90pt, 20pt, [Core 1 (active)], sub: [IPI → INVLPG], neutral: true, font-size: 6.9pt))
    #mf-at(146pt, 34pt, mf-node(90pt, 20pt, [Core 2 (active)], sub: [IPI → INVLPG], neutral: true, font-size: 6.9pt))
    #mf-at(146pt, 64pt, mf-node(90pt, 24pt, [Core N (slowest)], sub: [delayed interrupt], accent: true, font-size: 6.9pt))

    // Outbound IPI distribution bus cleanly down x = 112pt (zero overlap with Core 0 waits or ack)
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

Published measurements show how steeply IPI shootdowns grow with socket count. On Linux 4.10, Kumar et al. measured shootdown latency at 6 µs across 16 cores on two sockets and up to 80 µs across 120 cores on eight sockets, with raw IPI delivery alone consuming 2.7 µs and 6.6 µs @kumar-latr-2018. Worse, the initiating core waits on the tail latency of whichever peer core is masked inside a kernel critical section or virtual-machine exit.

Hardware broadcast invalidation removes the interrupt handler from that critical path. ARM64 processors invalidate remote cores directly in hardware using Inner-Shareable broadcast `TLBI` instructions followed by a `DSB ISH` completion barrier, with no IPI required (falling back to a full flush only on very large ranges) @arm-arm. AMD introduced an analogous x86 extension, `INVLPGB` paired with `TLBSYNC`, allowing a core to broadcast invalidations across the coherence fabric without trapping peer cores @amd-apm2. Linux added `INVLPGB` support in kernel 6.15 for processes active across multiple CPUs; on a 36-core AMD Milan server running `tlb_flush2_threads`, enabling `INVLPGB` cut TLB invalidation from 40 percent to roughly 4 percent of CPU time, although throughput remained flat at 527,000 loops/s until a newly exposed LRU-lock bottleneck was also fixed, lifting throughput to 1,157,000 loops/s @linux-invlpgb-v14.

Peripheral devices performing direct memory access need their own translation layer. An Input-Output Memory Management Unit (IOMMU) sits between PCIe devices and DRAM, translating the DMA addresses programmed by a device driver into physical frames while confining each device to its authorized buffers @linux-dma-api. Like CPU cores, IOMMUs cache translations internally, and PCIe devices supporting Address Translation Services may cache translations on the device itself (which AMD's IOMMU specification calls a device-side _IOTLB_ @amd-iommu-spec). Tearing down a DMA mapping therefore requires issuing an invalidate command to the IOMMU and, where enabled, invalidating device-side IOTLB entries before reusing the page. Because per-operation map and unmap calls stall on those invalidations and kernel page pinning, high-throughput storage and network engines allocate long-lived pinned buffer pools once and reuse them across millions of transfers (@sec-io-uring).

Everything in Chapters 2 through 4 examined how data reaches load and store units, from DRAM banks through L1/L2/L3 caches and data TLBs. Yet an out-of-order core stops executing just as abruptly when its instruction fetch pipeline stalls waiting on code lines, branch targets, or instruction translations, the subject of @sec-instruction-supply.
