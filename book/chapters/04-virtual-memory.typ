#import "../template.typ": (
  ink, ink-muted, heading-blue, rule-black, rule-mid, rule-muted,
  mp-cpu, mp-cache, mp-ctrl, mp-ctrl-dark, mp-ram, mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-red,
  mp-block, mp-harrow, mp-varrow, mp-head, ckt-dot,
)

= Virtual Memory

Start two copies of the same program with address randomization switched off, and have each print the address of the same global variable. Both print the same number. Each copy can store its own value there, and neither ever sees the other's. The number is a _virtual address_, and somewhere between the instruction and the cache lookup of Figure 3.2 the hardware exchanged it for a different physical address in each process. That exchange happens on every load, every store, and every instruction fetch, so it has to cost almost nothing, and it usually does. Large heaps are where it stops being free.

== What Virtual Address Spaces Buy Us

The operating system gives every process an _address space_, a private range of virtual addresses divided into fixed-size _pages_. Physical memory is divided into _frames_ of the same size, and a table kept for each process records which frame, if any, stands behind each page. The base page is 4 KiB on x86-64 and on most ARM64 Linux systems, and both architectures also support _huge pages_ of 2 MiB and 1 GiB.#footnote[macOS on Apple silicon uses 16 KiB base pages, and ARM64 also defines a 64 KiB granule. This paper assumes 4 KiB unless it says otherwise.] None of these sizes has anything to do with the 4 or 8 KiB logical DRAM rows inside memory ranks. A page is a unit of operating-system bookkeeping, a DRAM row is the strip of capacitor cells a single wordline opens into its sense amplifiers, and memory controllers routinely spread the lines of one page over several channels and banks.

=== Isolation and Contiguity

Isolation is the oldest benefit. A process can name only the memory its own table maps, so a stray pointer in a text editor cannot reach the password manager's heap. Pages that map to nothing are useful too. An unmapped _guard page_ below each thread's stack stops a runaway recursion with a fault when growth touches that page, though an oversized single-frame stack allocation can still jump past it.

The second benefit is that memory looks contiguous when it is not. A machine that has been running for a month rarely has 1 GiB free in one piece, and with a table in between it does not need one. The program sees an unbroken range of addresses, while the 262,144 frames behind it lie wherever the kernel found room.

=== Sharing, Copying, and Allocating Late

Two address spaces may also point at the same frame on purpose. Two hundred processes using the same C library map a single read-only copy of its code, and they share its lines in the L3 as well, because that cache works with physical addresses.

The same idea makes `fork` affordable. The child is entitled to a private copy of its parent's memory, yet most children start another program before touching any of it. The kernel therefore copies only the mappings and marks every private writable page read-only in both processes. The first store to such a page violates the table, so the processor raises a _page fault_, an exception that hands the offending address to the kernel. The kernel copies that one page, points the writer at the copy, and restarts the instruction. This is _copy-on-write_. If a 1 GiB process modifies 1,000 pages after a fork, about 4 MiB is copied. Private mappings of a file work the same way.

Page faults also let the kernel hand out memory late. A fresh, demand-paged `malloc(1 << 30)` succeeds within microseconds because the kernel merely notes that the range is now valid. A page receives a zeroed frame when the program first writes to it, so a process that reserves 1 GiB and fills 10 MiB of it occupies roughly 10 MiB. The cost moves to that first write, which is why the first pass over a fresh array is slower than the second.

== Page Tables and Hardware Page Walks

The simplest table is an array indexed by virtual page number, with an 8-byte entry for every page. For a 48-bit virtual address space and 4 KiB pages, that array would occupy:

$ 2^48 / 2^12 times 8 "B" = 2^36 times 8 "B" = 512 "GiB" $

Every process would need one, and a desktop with 32 GiB of DRAM could not hold even the first. Nearly all of its entries would describe addresses nobody uses.

=== A Tree of 4 KiB Tables

The remedy is to index the table in stages and leave out the parts that are empty. A table filling exactly one 4 KiB frame holds $4096 \/ 8 = 512$ entries, and choosing one of 512 takes 9 address bits. Four such choices and a 12-bit byte offset within the page account for the whole address:

$ 9 + 9 + 9 + 9 + 12 = 48 "bits" $

#figure(
  align(center)[
    #box(width: 504pt, height: 214pt)[
      #set text(font: "Libertinus Serif", size: 8pt, fill: ink)
      #let cx = (135pt, 213pt, 291pt, 369pt) // table centers
      #let tw = 52pt // table width
      #let ty = 66pt // table top
      #let rh = 12pt // row height
      #let base = ty + 6.5 * rh // entry 0, where every table begins
      #let sel = (3, 5, 1, 5) // drawn row of the selected entry
      #let rowy(r) = ty + (r + 0.5) * rh

      // Virtual address register, sliced as in Figure 3.2
      #place(top + left, dx: 2pt, dy: 12pt, box(width: 50pt)[#set par(leading: 0.3em, justify: false); #text(weight: "bold", size: 8.2pt)[Virtual\ Address]])
      #for (ax, aw, col, lbl, hi, lo) in (
        (56pt, 40pt, white, text(weight: "regular", size: 7.2pt)[\= bit 47], [63], [48]),
        (96pt, 78pt, mp-pastel-green, [PML4 = 254], [47], [39]),
        (174pt, 78pt, mp-pastel-green, [PDPT = 72], [38], [30]),
        (252pt, 78pt, mp-pastel-green, [PD = 419], [29], [21]),
        (330pt, 78pt, mp-pastel-green, [PT = 5], [20], [12]),
        (408pt, 96pt, mp-pastel-blue, [Offset = 0xA9C], [11], [0]),
      ) {
        place(top + left, dx: ax, dy: 12pt, rect(width: aw, height: 18pt, fill: col, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 8.2pt, lbl))))
        place(top + left, dx: ax + 3pt, dy: 2pt, text(size: 7.2pt, hi))
        place(top + left, dx: ax, dy: 2pt, box(width: aw - 3pt, align(right, text(size: 7.2pt, lo))))
      }

      // CR3 supplies the physical address of the top table
      #place(top + left, dx: 6pt, dy: base - 10pt, mp-block(42pt, 20pt, mp-cpu, [CR3], font-size: 8.2pt))
      #mp-harrow(48pt, base, cx.at(0) - tw / 2, both: false, head: 4pt, col: heading-blue, stroke-w: 0.85pt)

      // Four table levels
      #for (i, name, entry, span) in (
        (0, [PML4], [0x08A41], [512 GiB per entry]),
        (1, [PDPT], [0x3C7D2], [1 GiB per entry]),
        (2, [PD], [0x19F06], [2 MiB per entry]),
        (3, [PT], [0x123456], [4 KiB per entry]),
      ) {
        let c = cx.at(i)
        let lx = c - tw / 2
        place(top + left, dx: lx, dy: 54pt, box(width: tw, align(center, text(weight: "bold", size: 8.2pt, name))))
        for r in range(7) {
          let lab = if r == sel.at(i) { entry } else if r == 0 { text(fill: ink-muted)[511] } else if r == 6 { text(fill: ink-muted)[0] } else if r == 2 and sel.at(i) != 2 { text(fill: ink-muted, size: 7pt)[...] } else if r == 4 and sel.at(i) != 4 { text(fill: ink-muted, size: 7pt)[...] } else { [] }
          place(top + left, dx: lx, dy: ty + r * rh, rect(width: tw, height: rh, fill: if r == sel.at(i) { mp-pastel-tan } else { white }, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, text(size: 7.4pt, lab))))
        }
        place(top + left, dx: lx, dy: ty + sel.at(i) * rh, rect(width: tw, height: rh, stroke: 1.1pt + mp-red))
        // Index bits select the entry (red)
        place(top + left, dx: c - 34pt, dy: 30pt, line(end: (0pt, rowy(sel.at(i)) - 30pt), stroke: 0.85pt + mp-red))
        mp-harrow(c - 34pt, rowy(sel.at(i)), lx, both: false, head: 3.6pt, col: mp-red, stroke-w: 0.85pt)
        // Entry points to the base of the next table or frame (blue)
        let px = c + tw / 2 + 9pt
        let nx = if i < 3 { cx.at(i + 1) - tw / 2 } else { 426pt }
        place(top + left, dx: c + tw / 2, dy: rowy(sel.at(i)), line(end: (9pt, 0pt), stroke: 0.85pt + heading-blue))
        place(top + left, dx: px, dy: rowy(sel.at(i)), line(end: (0pt, base - rowy(sel.at(i))), stroke: 0.85pt + heading-blue))
        mp-harrow(px, base, nx, both: false, head: 4pt, col: heading-blue, stroke-w: 0.85pt)
        place(top + left, dx: c - 39pt, dy: 154pt, box(width: 78pt, align(center, text(weight: "bold", size: 7.8pt)[Load #(i + 1)])))
        place(top + left, dx: c - 39pt, dy: 164pt, box(width: 78pt, align(center, text(size: 7.4pt, span))))
      }

      // 4 KiB frame with the addressed byte
      #place(top + left, dx: 420pt, dy: 54pt, box(width: 72pt, align(center, text(weight: "bold", size: 8.2pt)[4 KiB Frame])))
      #place(top + left, dx: 426pt, dy: ty, rect(width: 60pt, height: 7 * rh, fill: white, stroke: 0.7pt + rule-black))
      #place(top + left, dx: 426pt, dy: ty + 2 * rh, rect(width: 60pt, height: rh, fill: mp-pastel-blue, stroke: 1.1pt + mp-red, inset: 0pt, align(center + horizon, text(size: 7.4pt)[byte 0xA9C])))
      #place(top + left, dx: 415pt, dy: 30pt, line(end: (0pt, rowy(2) - 30pt), stroke: 0.75pt + rule-black))
      #mp-harrow(415pt, rowy(2), 426pt, both: false, head: 3.6pt)
      #place(top + left, dx: 408pt, dy: 154pt, box(width: 96pt, align(center, text(weight: "bold", size: 7.8pt)[Load 5])))
      #place(top + left, dx: 408pt, dy: 164pt, box(width: 96pt, align(center, text(size: 7.4pt)[the program's data])))

      // Physical address assembled from the last entry and the untouched offset
      #mp-varrow(369pt, 175pt, 193pt, both: false, head: 4pt, col: heading-blue, stroke-w: 0.85pt)
      #mp-varrow(491pt, 30pt, 193pt, both: false, head: 4pt)
      #place(top + left, dx: 2pt, dy: 197.5pt, text(weight: "bold", size: 8.2pt)[Physical Address])
      #for (ax, aw, col, lbl, hi, lo) in (
        (96pt, 312pt, mp-pastel-tan, [Frame Number = 0x123456], [47], [12]),
        (408pt, 96pt, mp-pastel-blue, [Offset = 0xA9C], [11], [0]),
      ) {
        place(top + left, dx: ax, dy: 193pt, rect(width: aw, height: 18pt, fill: col, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 8.2pt, lbl))))
        place(top + left, dx: ax + 3pt, dy: 183pt, text(size: 7.2pt, hi))
        place(top + left, dx: ax, dy: 183pt, box(width: aw - 3pt, align(right, text(size: 7.2pt, lo))))
      }
    ]
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Four-Level x86-64 Page Walk for Virtual Address 0x7F1234605A9C],
) <fig-page-walk>

Figure 4.1 follows the virtual address `0x7F1234605A9C` through the tree, showing each intermediate entry's target physical frame number. As with cache sets, each field is a fixed group of address wires. On x86-64 a control register named `CR3` holds the physical address of the top table, the _page map level 4_ (PML4). Bits 47 to 39 select its entry 254, which points to the physical frame of a _page-directory-pointer table_ (PDPT). Entry 72 there leads to a _page directory_ (PD), entry 419 of the directory leads to a _page table_ (PT), and entry 5 of that is the _page-table entry_ (PTE) holding frame number `0x123456`. The offset `0xA9C` takes no part in the walk. Appended to the frame number, it completes the physical address `0x123456A9C`, the one we sliced into tag, set index, and line offset for the L1d.

Empty regions now cost next to nothing, because one null entry in the PML4 dismisses 512 GiB of unused address space. A process that maps a single aligned 1 GiB region with 4 KiB pages needs 512 page tables and one table at each level above:

$ (512 + 1 + 1 + 1) times 4 "KiB" approx 2 "MiB" $

Almost all of that is the last level, which spends 8 bytes on every 4,096 bytes mapped. At 1/512 of the memory they describe, page tables are far too big for dedicated on-chip storage, and they live in ordinary DRAM.

Forty-eight bits span 256 TiB. Recent x86-64 server processors can add a fifth level (LA57) with nine more index bits, which makes 57 bits and 128 PiB.#footnote[Addresses must be _canonical_, with every unused high bit repeating the highest implemented one, bit 47 or bit 56, or the access faults. Even on five-level machines, Linux stays below $2^47$ unless a program asks for more, because some software hides data in the upper bits of its pointers.] ARM64 with 4 KiB pages builds the same four-level, 48-bit tree, starting from a register called `TTBR0_EL1` for user addresses, with extensions reaching 52 bits (`FEAT_LPA2` for 4 and 16 KiB pages, `FEAT_LVA` for 64 KiB pages) and 56 bits (`FEAT_LVA3`) on newer cores.

=== What an Entry Records

A frame number needs only part of a 64-bit entry, and the rest describes the page. One bit says whether the entry is valid at all. Permission bits say whether stores are allowed and whether user code may touch the page, and an execute-disable bit, called NX on x86-64, stops the processor from running bytes in a page that holds data. The hardware checks them as part of every translation, which is how copy-on-write catches its first store.

Two further bits carry information back to the kernel. On x86-64 (and optionally on modern ARM64), hardware sets an _accessed_ bit when it uses an entry and a _dirty_ bit when the page is first written, the page-sized cousin of the dirty bit on a cache line. By clearing accessed bits and looking again later, the kernel finds cold pages, and the dirty bit records that a page has been modified; for shared file-backed mappings, it tells the kernel the page must be written back to storage before reuse (private file mappings trigger copy-on-write into anonymous memory and leave the underlying file untouched).

=== Why a Walk Is a Pointer Chain

When a core needs a translation it does not have, a hardware unit called the _page walker_ reads the tree without help from software. Each entry contains the address of the next table, so no load can start before the previous one has returned. This is the scattered linked list again, four nodes long with one request in flight at a time, and our earlier serialized miss calculation has already timed it. If the entries and data all come from DRAM, a load takes:

$ 4 times 300 + 300 = "1,500 cycles" = 375 "ns" $

At that cost, virtual memory would be far too expensive for ordinary loads.#footnote[Inside a virtual machine it can get worse. Every table address the guest supplies must itself be translated by the host's four-level tree, so a completely cold walk may take $(4 + 1) times (4 + 1) - 1 = 24$ translation loads, making the application's data load number 25.] Ordinary walks are much shorter. Page tables are data in physical memory, so the walker's loads go through the cache hierarchy, and one 64-byte line holds eight PTEs covering 32 KiB of neighboring addresses. Cores also keep _page-walk caches_, small buffers of recently used entries from the upper levels. A PD entry spans 2 MiB, so a few dozen of them cover tens of megabytes, and a walk that finds its PD entry there needs one load instead of four. Large cores have several walkers, so independent misses can walk in parallel.

The last level is therefore the one that hurts. A 64 GiB heap mapped with 4 KiB pages needs:

$ (64 "GiB") / (4 "KiB") times 8 "B" = 128 "MiB" $

of PTEs, four times the capacity of a 32 MiB L3. A random access to such a heap usually goes to DRAM twice, once for the PTE and then for the data, and takes about 600 cycles instead of 300.

== The Translation Lookaside Buffer and Huge Pages

Even a walk whose sole PTE load hits in the L1d still adds a serialized cache read in front of an L1d data hit, roughly doubling that fast path. Finished translations are therefore cached themselves, in the _translation lookaside buffer_ (TLB). Each entry uses the virtual page number as its tag and stores the frame number and the permission bits. One entry serves every byte of its page, so a few dozen go a long way, and an array that small can compare all of its tags at once.

=== Levels and Reach

TLBs come in levels, like the caches beside them. Instruction fetch has its own L1 TLB, loads and stores have another, and a larger _second-level TLB_ (STLB) holds translations for code and data together. A hit in the L1 data TLB adds nothing to the L1d latency, for a reason we come to shortly. On a hypothetical 4 GHz core like the one in Table 4.1, a hit in the STLB adds an illustrative 7 cycles, and a walk begins only when both miss.

Multiplying the number of entries by the page size gives the _TLB reach_, the amount of memory a program can touch without a walk. For the hypothetical core in Table 4.1 and 4 KiB pages:

$ "L1 data:" quad 64 times 4 "KiB" &= 256 "KiB" \ "STLB:" quad "2,048" times 4 "KiB" &= 8 "MiB" $

#figure(
  {
    set text(size: 8.1pt)
    table(
      columns: (1.15fr, auto, auto, auto, auto, auto, auto),
      inset: (x: 3.4pt, y: 3.2pt),
      align: (left, right, right, right, right, right, right),
      table.header(
        [*TLB*], [*Entries*], [*Ways*], [*Hit*], [*4 KiB*], [*2 MiB*], [*1 GiB*],
      ),
      [L1 code], [128], [8], [0], [512 KiB], [256 MiB], [128 GiB],
      [L1 data], [64], [full], [0], [256 KiB], [128 MiB], [64 GiB],
      [STLB], [2,048], [8], [+7], [8 MiB], [4 GiB], [2 TiB],
    )
  },
  caption: [Hypothetical Core TLB Reach (Hit Cost in Extra Cycles)],
) <tab-tlb-reach>

Eight mebibytes is not much. A program that wanders over 30 MiB of data can have every byte of it resident in a 32 MiB L3 and still spend its time waiting for page walks.#footnote[The larger figures in Table 4.1 are nominal, as if every entry could hold every page size. Many cores keep fewer entries for 2 MiB pages and only a handful for 1 GiB pages.]

Sparse access makes the mismatch worse. Suppose a program with a 4 GiB heap reads one 64-byte line from each page, in random order. The lines add up to 64 MiB, yet reaching them takes $2^20$ different translations, hardly any of which will be in the STLB when needed. The PTEs occupy 8 MiB, small enough to fit inside a 32 MiB L3 nominally (though in practice those 64 MiB of data lines compete for the same L3 space). Under the conditional assumption that every PTE hits in L3 at 60 cycles and upper-level entries hit in page-walk caches, translation alone adds:

$ 2^20 times 60 "cycles" approx 63 times 10^6 "cycles" approx 15.7 "ms" $

If the reads form a dependent chain, this comes on top of the 78.6 ms that $2^20$ DRAM misses already cost, a fifth more.

=== Translation in the Latency Staircase

The random-cycle staircase predicts extra steps beyond the cache capacities themselves, and Table 4.1 tells us where to expect them on this hypothetical core. With 4 KiB pages, the first predicted step appears near 256 KiB, where the L1 data TLB fills up and L2 hits predicted at roughly 15 cycles shift toward 22 cycles once the +7-cycle STLB lookup applies. A second step appears near 8 MiB, inside the L3 tread, where hardware page walks begin. Two further transitions appear where the PTEs themselves outgrow a cache: at 1/512 of the mapped range, PTEs reach 2 MiB (our example L2) at a 1 GiB buffer and 32 MiB (our example L3) at a 16 GiB buffer, pushing random-access latency closer to 600 cycles than 300. Real measurements smear and shift all of these nominal crossings because PTEs and application data compete for the same cache sets.

=== What Huge Pages Change

The tree offers a direct way to extend the reach. A PD entry can map a 2 MiB page itself instead of pointing to a page table, and a PDPT entry can map 1 GiB. The index bits that are no longer needed join the offset, which grows from 12 bits to 21 or 30, and the walk loses its last one or two loads. Each TLB entry then covers

$ (2 "MiB") / (4 "KiB") = 512 quad "or" quad (1 "GiB") / (4 "KiB") = "262,144" $

times as much memory as before. With 2 MiB pages, the sparse 4 GiB heap needs 2,048 translations instead of a million, exactly as many as our STLB can hold. Misses become cheaper as well. The 64 GiB heap that needed 128 MiB of PTEs is described by 256 KiB of PD entries, which fit in the L2. In the staircase, the steps at 256 KiB and 8 MiB move out to 128 MiB and 4 GiB.

=== What Huge Pages Cost

A page is handed out whole, and whatever the program leaves unused inside it is wasted, a loss called _internal fragmentation_. A process that keeps 1,000 small regions alive at scattered addresses occupies about 4 MiB with base pages and nearly 2 GiB with huge ones.

The kernel also has to clear a page before handing it over, so that no process can read what another left behind. At a rate of $60 "GB/s"$ that takes:

$ (2 "MiB") / (60 "GB/s") approx 35 "µs" quad "versus" quad (4 "KiB") / (60 "GB/s") approx 0.07 "µs" $

The cost per byte is the same, and one fault now replaces 512, so a program that fills the whole page comes out ahead. A program that wanted one small object waits 35 µs for memory it may never use. Copy-on-write on a private mapping faces a similar trade-off. When a store hits a shared 2 MiB private page, the kernel must either copy all 2 MiB or split the 2 MiB page-directory entry into 4 KiB page-table entries and give up the reach.

Contiguity is the hardest requirement. A 2 MiB page needs 512 adjacent frames starting at a 2 MiB boundary, and the free frames of a busy machine are scattered. The kernel can make room by _compaction_, moving other pages out of the way and correcting their translations on every core that uses them. Free, aligned stretches of 1 GiB rarely remain available on a busy host, so 1 GiB huge pages are commonly reserved at boot (or carved from dedicated contiguous memory pools).

== Caches, Aliases, and Device IOMMUs

Two questions about the L1d are still open. It compares physical tags and answers in 4 cycles, although the program supplied a virtual address. And designers who wanted more than 32 KiB added ways and left the index bits alone. Both have the same explanation.

=== Looking Up Before Translating

Translation leaves the page offset untouched. The low 12 bits of a virtual address are already the low 12 bits of the physical one, available as soon as the core has computed the address. An L1d with 64-byte lines and 64 sets needs exactly those bits to find a byte within a set:

$ underbrace(6, "line offset") + underbrace(6, "set index") = 12 = log_2 4096 $

#figure(
  align(center)[
    #box(width: 240pt, height: 240pt)[
      #set text(font: "Libertinus Serif", size: 7.6pt, fill: ink)
      #let ay = 78pt // top of both lookup arrays
      #let tagw = 0.85pt + heading-blue
      #let setw = 0.85pt + mp-red

      // Which bits translation changes
      #for (bx, bw, lbl) in (
        (2pt, 124pt, [translated]),
        (126pt, 112pt, [page offset, never translated]),
      ) {
        place(top + left, dx: bx, dy: 0pt, box(width: bw, align(center, text(size: 7.6pt, style: "italic", lbl))))
        place(top + left, dx: bx + 2pt, dy: 10pt, line(end: (bw - 4pt, 0pt), stroke: 0.55pt + rule-black))
        place(top + left, dx: bx + 2pt, dy: 10pt, line(end: (0pt, 3pt), stroke: 0.55pt + rule-black))
        place(top + left, dx: bx + bw - 2pt, dy: 10pt, line(end: (0pt, 3pt), stroke: 0.55pt + rule-black))
      }
      // Virtual address register
      #for (ax, aw, col, lbl, hi, lo) in (
        (2pt, 124pt, mp-pastel-tan, [Page = 0x7F1234605], [47], [12]),
        (126pt, 56pt, mp-pastel-green, [Set = 42], [11], [6]),
        (182pt, 56pt, mp-pastel-blue, [Offset = 28], [5], [0]),
      ) {
        place(top + left, dx: ax, dy: 24pt, rect(width: aw, height: 17pt, fill: col, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 7.8pt, lbl))))
        place(top + left, dx: ax + 3pt, dy: 15pt, text(size: 6.8pt, hi))
        place(top + left, dx: ax, dy: 15pt, box(width: aw - 3pt, align(right, text(size: 6.8pt, lo))))
      }

      // Page number into the TLB (blue)
      #mp-varrow(12pt, 41pt, ay, both: false, head: 3.8pt, col: heading-blue, stroke-w: 0.85pt)
      // Set index into the decoder (red)
      #place(top + left, dx: 154pt, dy: 41pt, line(end: (0pt, 13pt), stroke: setw))
      #place(top + left, dx: 115pt, dy: 54pt, line(end: (39pt, 0pt), stroke: setw))
      #mp-varrow(115pt, 54pt, ay, both: false, head: 3.8pt, col: mp-red, stroke-w: 0.85pt)
      // Line offset down the right margin to byte select
      #place(top + left, dx: 210pt, dy: 41pt, line(end: (0pt, 9pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 210pt, dy: 50pt, line(end: (26pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 236pt, dy: 50pt, line(end: (0pt, 158pt), stroke: 0.75pt + rule-black))
      #mp-harrow(236pt, 208pt, 226pt, both: false, head: 3.8pt)

      // L1 data TLB: all entries compared at once
      #place(top + left, dx: 20pt, dy: 65pt, box(width: 78pt, align(center, text(weight: "bold", size: 7.8pt)[L1 Data TLB])))
      #for r in range(5) {
        let s = r == 1
        let ry = ay + r * 10pt
        place(top + left, dx: 2pt, dy: ry, rect(width: 54pt, height: 10pt, fill: if s { mp-pastel-tan } else { white }, stroke: 0.5pt + rule-black, inset: 0pt, align(center + horizon, text(size: 6.8pt, if s { [0x7F1234605] } else { [] }))))
        place(top + left, dx: 56pt, dy: ry, rect(width: 42pt, height: 10pt, fill: if s { mp-pastel-tan } else { white }, stroke: 0.5pt + rule-black, inset: 0pt, align(center + horizon, text(size: 6.8pt, if s { [0x123456] } else { [] }))))
      }
      #place(top + left, dx: 2pt, dy: ay + 10pt, rect(width: 96pt, height: 10pt, stroke: 1pt + heading-blue))

      // L1d array: one set opened across twelve ways
      #place(top + left, dx: 124pt, dy: 65pt, box(width: 104pt, align(center, text(weight: "bold", size: 7.8pt)[L1d, 64 Sets, 12 Ways])))
      #place(top + left, dx: 109pt, dy: ay, rect(width: 12pt, height: 50pt, fill: mp-pastel-green, stroke: 0.6pt + rule-black, inset: 0pt, align(center + horizon, rotate(-90deg, reflow: true, text(weight: "bold", size: 6.8pt)[Decoder]))))
      #place(top + left, dx: 121pt, dy: ay + 25pt, line(end: (7pt, 0pt), stroke: 1.1pt + mp-red))
      #for r in range(5) {
        for w in range(12) {
          let s = r == 2
          let wx = 128pt + w * 8.2pt
          let ry = ay + r * 10pt
          place(top + left, dx: wx, dy: ry, rect(width: 3pt, height: 10pt, fill: if s { mp-pastel-tan } else { white }, stroke: 0.35pt + rule-mid))
          place(top + left, dx: wx + 3pt, dy: ry, rect(width: 5.2pt, height: 10pt, fill: if s { mp-pastel-blue } else { white }, stroke: 0.35pt + rule-mid))
        }
      }
      #place(top + left, dx: 128pt, dy: ay, rect(width: 98.4pt, height: 50pt, stroke: 0.6pt + rule-black))
      #place(top + left, dx: 128pt, dy: ay + 20pt, rect(width: 98.4pt, height: 10pt, stroke: 1pt + mp-red))

      // Frame number and stored tags meet at the comparators
      #place(top + left, dx: 77pt, dy: 128pt, line(end: (0pt, 36pt), stroke: tagw))
      #mp-harrow(77pt, 164pt, 105pt, both: false, head: 3.8pt, col: heading-blue, stroke-w: 0.85pt)
      #place(top + left, dx: 2pt, dy: 140pt, box(width: 71pt, align(right)[#set par(leading: 0.3em, justify: false); #text(size: 7.4pt)[frame number\ 0x123456]]))
      #place(top + left, dx: 148pt, dy: 128pt, line(end: (0pt, 36pt), stroke: 0.75pt + rule-black))
      #mp-harrow(148pt, 164pt, 121pt, both: false, head: 3.8pt)
      #place(top + left, dx: 152pt, dy: 140pt, text(size: 7.4pt)[12 tags])
      #place(top + left, dx: 105pt, dy: 156pt, circle(radius: 8pt, fill: white, stroke: 0.8pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 9pt)[=])))
      #place(top + left, dx: 86pt, dy: 169pt, text(size: 7.4pt)[$times 12$])
      #mp-varrow(113pt, 172pt, 200pt, both: false, head: 3.8pt)
      #place(top + left, dx: 117pt, dy: 181pt, text(size: 7.4pt, style: "italic")[matching way])
      // Miss signal originates from the tag comparators
      #place(top + left, dx: 107pt, dy: 170pt, line(end: (0pt, 18pt), stroke: 0.75pt + rule-black))
      #mp-harrow(107pt, 188pt, 46pt, both: false, head: 3.8pt)
      #place(top + left, dx: 0pt, dy: 180pt, box(width: 44pt, align(right)[#set par(leading: 0.3em, justify: false); #text(size: 7.4pt)[No match:\ ask L2]]))

      // Data lines into the multiplexer
      #mp-varrow(202pt, 128pt, 200pt, both: false, head: 3.8pt)
      #place(top + left, dx: 206pt, dy: 140pt, text(size: 7.4pt)[12 lines])
      #place(top + left, dx: 62pt, dy: 200pt, rect(width: 164pt, height: 16pt, fill: mp-pastel-tan, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 7.8pt)[Way Multiplexer and Byte Select])))
      #mp-varrow(144pt, 216pt, 229pt, both: false, head: 3.8pt)
      #place(top + left, dx: 114pt, dy: 231pt, box(width: 60pt, align(center, text(size: 7.6pt)[4 B to core])))
    ]
  ],
  kind: image,
  placement: auto,
  caption: [Parallel TLB and Cache Lookup in a 12-Way L1d],
) <fig-vipt>

The core therefore starts both lookups together, as Figure 4.2 shows. While the decoder opens set 42 and reads out its tags and lines, the L1 data TLB turns page number `0x7F1234605` into frame number `0x123456`. With 48-bit physical addresses, the frame number is bits 47 to 12, the same bits the cache stores as its tag, so the two results meet at the comparators and the matching way is passed on. The 4 cycles cover both lookups. A cache organized like this is called _virtually indexed, physically tagged_ (VIPT).

Straightforward alias-free VIPT indexing keeps every set-index bit inside the page offset, which bounds each way to at most one page without extra synonym hardware. For 4 KiB pages:

$ 8 "ways" times 4 "KiB" &= 32 "KiB" \ 12 "ways" times 4 "KiB" &= 48 "KiB" $

This accounts for the twelve ways of the 48 KiB L1d. Doubling the sets to 128 would require physical address bit 12 (unknown until translation finishes) or virtual bit 12 (available immediately, but vulnerable to aliases). Adding four ways keeps 64 sets inside the 12-bit page offset, at the price of four more comparators and more energy on every access. Requests reach the L2 and L3 only after the TLB has answered, so those caches index with physical addresses and escape the constraint.

=== One Line with Two Names

Shared mappings allow two different virtual addresses, called _aliases_, to lead to the same frame. In a cache that used virtual bit 12 as part of its index, two aliases differing in that bit would select different sets. The same physical line could then sit in the cache twice, and a store through one name would leave a stale value under the other. When the index comes from the page offset alone, both names select the same set and match the same physical tag, so there is only ever one copy.

Some L1 caches exceed the simple one-page-per-way limit regardless. The 64 KiB, 4-way L1d of Arm's Neoverse N2 has 256 sets and spans bits 13 through 6, extending two bits past a 4 KiB page offset, yet Arm documents that its VIPT cache behaves as physically indexed and physically tagged, preventing duplicate alias copies in hardware. The opposite situation, one virtual address meaning different things in different processes, causes the caches no trouble because their tags are physical. A TLB is tagged with virtual page numbers and does have to deal with it.

=== Context Switches and TLB Shootdowns

Switching to another process loads a new table root, invalidating all non-global user translations cached for the previous process (kernel mappings marked _global_ stay valid across switches). The simple answer is to discard every non-global entry. A process that had filled our 2,048-entry STLB and later touched all of them serially would then face about 61,000 cycles, or 15 µs of refill walk work at an assumed 30 cycles per walk. Current processors avoid most of this by storing a small address-space number in every TLB entry, called a _process-context identifier_ (PCID) on x86-64 and an _address-space identifier_ (ASID) on ARM64 and RISC-V (where an implementation may also choose zero ASID bits). Translations belonging to several processes can then coexist, and a switch only changes which number has to match.

A tag records whose translation an entry is, and says nothing about whether it is still correct. When the kernel unmaps a page or withdraws write permission, stale copies may survive in the TLB of any core that has run the process. Hardware keeps data caches consistent by itself, but on most x86-64 systems it leaves TLBs to the kernel. Linux can defer invalidation for cores not currently running that address space, yet for every active core that might hold the old entry the kernel sends an inter-processor interrupt and waits until each confirms removal, a procedure called a _TLB shootdown_. If a process is active on all 64 cores of a server and each interrupted core loses an assumed 2,000 cycles, one call to `munmap` costs the others:

$ 63 times "2,000" = "126,000 cycles" approx 31.5 "µs" $

of combined core time. Kernels reduce the cost by batching many pages into one shootdown. ARM64 shareable-domain `TLBI` instructions and AMD's `INVLPGB` on newer x86-64 server processors can broadcast the invalidation in hardware, which spares the interrupts while still requiring a synchronization wait before reusing the frame.

=== Translation for Devices

Cores are not alone in reading and writing memory. NVMe drives, network cards, and GPUs transfer data by direct memory access (DMA), and a device using raw physical addresses could overwrite any frame in the machine, through a firmware bug or on purpose. An _I/O memory management unit_ (IOMMU) sits between devices and memory and does for them what the page walker and TLB do for a core. The device issues an _I/O virtual address_ (IOVA), the IOMMU uses the identity of the device to choose a set of page tables, and out comes a physical address or a refusal. Two devices can present the same number and reach different frames, and a buffer assembled from scattered frames can look contiguous to the device.

The IOMMU keeps a TLB of its own, and unmapping a buffer means invalidating its entries, so busy network drivers keep their buffers mapped and recycle them. A pointer returned by `malloc` is normally meaningless to a device. The driver must map the buffer and pass along the IOVA it receives, unless the device, the IOMMU, and the kernel all support sharing the process's own page tables.

=== Conclusions

Keeping PML4, PDPT, and PD straight matters far less for software than the four practical rules beneath them:

1. Every access is translated. An L1 TLB hit is hidden behind VIPT lookup, an STLB hit adds a small cycle penalty, and a miss in both triggers a page walk of up to four dependent loads on a four-level tree (five on a five-level tree).
2. Count distinct hot pages as well as cache lines. Compare the number of distinct pages a loop touches against the TLB entry count (around 2,048 entries, or 8 MiB of dense 4 KiB pages and 4 GiB of dense 2 MiB pages, on our hypothetical core), remembering that sparse access can exhaust those entries with far fewer hot bytes.
3. Huge pages help large, dense, long-lived data accessed at random, such as a database buffer pool or a big hash table. On small or mostly empty heaps they waste memory and slow down first touches.
4. Unmapping memory is expensive on a machine with many active cores, because stale translations must be removed across them. Allocate once and reuse.

Within one core's L1d, a line has a single copy however many names lead to it. That guarantee ends at the edge of the core. Two threads of one process share every page, but on different cores they use different L1d caches, and the same line can easily be in both at once. The kernel can afford an interrupt when a translation changes. Data changes far too often for that, so the caches themselves have to notice when one core writes a line that another still holds.
