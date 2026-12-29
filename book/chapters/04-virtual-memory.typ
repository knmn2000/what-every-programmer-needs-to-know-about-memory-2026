#import "../template.typ": (
  ink, ink-muted, heading-blue, rule-black, mp-cpu, mp-cache,
  mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-red,
  mp-block, mp-harrow, mp-varrow,
)

= Virtual Memory

Start two copies of the same program with address randomization off. Have each print the address of the same global variable. Both print `0x7F1234605A9C`. The first process stores 7 there and the second stores 8. Each reads back its own value.

The number the program prints is a _virtual address_. The CPU translates it to a different physical address in each process. The same translation mechanism applies to every instruction fetch, load and store.

== What a private address space buys

The kernel gives each process its own set of virtual addresses, its _address space_. It divides that space into _pages_ and physical memory into _frames_ of the same size. We will use 4 KiB pages. A _page table_ records which frame, if any, backs each page and what the process may do with it.

=== Isolation and contiguity

A stray pointer in a text editor cannot reach the password manager's heap because the editor's page table gives it no access to those frames. The kernel can also leave an inaccessible _guard page_ next to a thread's stack. If recursion pushes the stack into that page, the CPU raises a _page fault_ and passes control to the kernel with the offending address.

A program can allocate a contiguous 1 GiB array even when physical memory has no free stretch that large. The kernel can map the array's 262,144 successive pages to scattered frames. Adding the element size to the virtual address still gives the address of the next element.

=== Sharing and copying

Two page tables can also point to the same frame. Two hundred processes using the same library can share one read-only copy of its code. Even if they load the library at different virtual addresses, its instructions have the same physical addresses and can share lines in L3.

After `fork`, a child process can modify its private data without changing the parent's. Copying a 1 GiB heap at every `fork` would waste time if the child immediately starts another program. Instead, the kernel lets both processes share the frames and marks their private writable pages read-only.

The first store to one of these pages now raises a page fault. The kernel copies that page into a new frame, maps the writer's page to the copy with write permission, and restarts the store. Under this _copy-on-write_ policy, the kernel copies about 4 MiB if the child changes 1,000 distinct pages. Private mappings of files use the same mechanism to leave the file untouched.

=== Allocating frames on demand

A call to `malloc(1 << 30)` can reserve a fresh 1 GiB range before the kernel assigns frames to its pages. When a program first writes to a fresh page, the CPU faults. The kernel supplies a zeroed frame and restarts the instruction. If the program fills only the first 10 MiB, it needs about 10 MiB of data frames. A second pass over those pages avoids the cost of allocating and clearing them.

== Page tables and hardware page walks

With 48 virtual address bits and 4 KiB pages, the low 12 bits give the byte offset within a page. The remaining 36 bits give the virtual page number. If that number indexed a single array of 8-byte entries, each process would need a table of

$ 2^36 times 8 "bytes" = 512 "GiB." $

Most of those entries would describe unused addresses. A tree lets the kernel omit whole branches of the table.

=== Four levels of tables

A 4 KiB frame holds $4096 \/ 8 = 512$ entries. Selecting one takes 9 bits. Four such selections use exactly the 36 bits of the page number.

$ 9 + 9 + 9 + 9 + 12 = 48 "bits." $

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
      #place(top + left, dx: 2pt, dy: 16.5pt, text(weight: "bold", size: 8.2pt)[Virtual address])
      #for (ax, aw, col, lbl, hi, lo) in (
        (96pt, 78pt, mp-pastel-green, [Entry 254], [47], [39]),
        (174pt, 78pt, mp-pastel-green, [Entry 72], [38], [30]),
        (252pt, 78pt, mp-pastel-green, [Entry 419], [29], [21]),
        (330pt, 78pt, mp-pastel-green, [Entry 5], [20], [12]),
        (408pt, 96pt, mp-pastel-blue, [Offset = 0xA9C], [11], [0]),
      ) {
        place(top + left, dx: ax, dy: 12pt, rect(width: aw, height: 18pt, fill: col, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 8.2pt, lbl))))
        place(top + left, dx: ax + 3pt, dy: 2pt, text(size: 7.2pt, hi))
        place(top + left, dx: ax, dy: 2pt, box(width: aw - 3pt, align(right, text(size: 7.2pt, lo))))
      }

      // The root points to the start of the first table.
      #place(top + left, dx: 6pt, dy: base - 10pt, mp-block(79pt, 20pt, mp-cpu, [Page-table root], font-size: 8.2pt))
      #mp-harrow(87pt, base, cx.at(0) - tw / 2, both: false, head: 4pt, col: heading-blue, stroke-w: 0.85pt)

      // Four table levels
      #for (i, name, entry, span) in (
        (0, [Level 1], [0x08A41], [512 GiB per entry]),
        (1, [Level 2], [0x3C7D2], [1 GiB per entry]),
        (2, [Level 3], [0x19F06], [2 MiB per entry]),
        (3, [Level 4], [0x123456], [4 KiB per entry]),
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
      #place(top + left, dx: 420pt, dy: 54pt, box(width: 72pt, align(center, text(weight: "bold", size: 8.2pt)[4 KiB frame])))
      #place(top + left, dx: 426pt, dy: ty, rect(width: 60pt, height: 7 * rh, fill: white, stroke: 0.7pt + rule-black))
      #place(top + left, dx: 426pt, dy: ty + 2 * rh, rect(width: 60pt, height: rh, fill: mp-pastel-blue, stroke: 1.1pt + mp-red, inset: 0pt, align(center + horizon, text(size: 7.4pt)[byte 0xA9C])))
      #place(top + left, dx: 415pt, dy: 30pt, line(end: (0pt, rowy(2) - 30pt), stroke: 0.75pt + rule-black))
      #mp-harrow(415pt, rowy(2), 426pt, both: false, head: 3.6pt)
      #place(top + left, dx: 408pt, dy: 154pt, box(width: 96pt, align(center, text(weight: "bold", size: 7.8pt)[Load 5])))
      #place(top + left, dx: 408pt, dy: 164pt, box(width: 96pt, align(center, text(size: 7.4pt)[the program's data])))

      // Physical address assembled from the last entry and the untouched offset
      #mp-varrow(369pt, 175pt, 193pt, both: false, head: 4pt, col: heading-blue, stroke-w: 0.85pt)
      #mp-varrow(491pt, 30pt, 193pt, both: false, head: 4pt)
      #place(top + left, dx: 2pt, dy: 197.5pt, text(weight: "bold", size: 8.2pt)[Physical address])
      #for (ax, aw, col, lbl, hi, lo) in (
        (96pt, 312pt, mp-pastel-tan, [Frame \# = 0x123456], [47], [12]),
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
  caption: [Four table loads translate 0x7F1234605A9C. The fifth load reads the data at 0x123456A9C.],
) <fig-page-walk>

A register in the CPU holds the _page-table root_, the physical address of the first table. Figure 4.1 follows the first process's load. Bits 47 through 39 of `0x7F1234605A9C` select entry 254 in the level 1 table. That entry gives the frame number of the level 2 table. The next nine bits select entry 72 there.

Entry 72 points to the level 3 table, where entry 419 points to the level 4 table. Its entry 5 supplies frame number `0x123456`. Appending the unchanged offset `0xA9C` gives physical address `0x123456A9C`, the address that selected set 42 in Figure 3.2.

A single empty entry at level 1 covers 512 GiB of unused addresses. For one aligned 1 GiB region the kernel needs just one table at each of the first three levels and 512 tables at level 4. Together they occupy a little over 2 MiB. Large servers can use a fifth level at the cost of one more step in a full walk.

=== Permissions and page use

A page-table entry records whether the mapping is present. Permission bits control access by user code and allow or forbid writes. An execute-disable bit prevents the CPU from running instructions on a data page. The processor checks permissions on every access, including the first store after `fork`.

Hardware can report use back to the kernel. It sets an _accessed_ bit when it uses an entry and a _dirty_ bit when it writes the page. By clearing accessed bits and checking them later, the kernel can find pages that have gone unused. A dirty page in a shared file mapping may need a write to storage before the kernel can reuse its frame.

=== The cost of a walk

The hardware that follows the tree, the _page walker_, must finish each table load to learn where to issue the next. The four loads form a pointer chain. If every table load and the program's data load go to DRAM, the total wait is

$ 4 times 300 + 300 = "1,500 cycles" = 375 "ns." $

The walker can reuse recent entries from the upper levels in a _page-walk cache_. If it already knows where the level 4 table lies, it needs just one table load. That load can hit in the ordinary data caches. Each 64-byte line contains eight entries covering 32 KiB of adjacent virtual addresses.

Even the last level alone can outgrow the caches. For a 64 GiB heap, its entries occupy

$ (64 "GiB") / (4 "KiB") times 8 "bytes" = 128 "MiB." $

That is four times the capacity of a 32 MiB L3. A random load that needs DRAM for both the last entry and the data waits about 600 cycles.

== The translation lookaside buffer and huge pages

Even one extra table load would be expensive in front of a four-cycle L1 hit. The CPU keeps completed translations in a _translation lookaside buffer_ (TLB). Given a virtual page number, the TLB returns a frame number and access permissions. One entry serves every byte on the page.

=== How much memory the TLB covers

Instruction fetches and data accesses have separate L1 translation buffers. A miss in either goes to a larger second-level TLB. If both levels miss, the walker looks up the mapping. A valid mapping with the right permissions lets the hardware refill the TLB without a page fault or a call to the kernel.

The _reach_ of a TLB is the number of entries times the page size. In Table 4.1, the 64 entries in the L1 data TLB cover 256 KiB with 4 KiB pages. The 2,048 entries at the second level cover 8 MiB. The table holds the entry counts fixed to isolate the effect of page size. Processors often provide fewer entries for large pages.

#figure(
  {
    set text(size: 8pt)
    table(
      columns: (1fr, auto, auto, auto, auto, auto),
      inset: (x: 2.8pt, y: 3.2pt),
      align: (left, right, right, right, right, right),
      table.header(
        [*TLB*], [*Entries*], [*Cycles*], [*4 KiB*], [*2 MiB*], [*1 GiB*],
      ),
      [L1 code], [128], [0], [512 KiB], [256 MiB], [128 GiB],
      [L1 data], [64], [0], [256 KiB], [128 MiB], [64 GiB],
      [Second level], [2,048], [+7], [8 MiB], [4 GiB], [2 TiB],
    )
  },
  caption: [Extra cycles on a TLB hit and reach for three page sizes.],
) <tab-tlb-reach>

Count the pages a loop visits as well as its cache lines. In a random pointer chain, the time per link can rise even while the data still fits in a cache. Beyond 256 KiB, a second-level TLB hit can add 7 cycles to a 15-cycle hit in the second-level data cache. Beyond 8 MiB, page walks can begin while the data still fits in L3.

=== One line per page

Suppose a pointer chain visits one 64-byte line on each 4 KiB page of a 4 GiB heap in random order. It reads 64 MiB of lines but needs $2^20$ distinct translations. Each page appears only once in a pass, so even the second-level TLB sees little reuse.

The last-level entries occupy 8 MiB of DRAM. If the walker has the upper levels cached and each last-level load hits in L3 at 60 cycles, translation adds 15 ns at 4 GHz. That delay comes before each 75 ns DRAM access. Over the whole chain it adds 15.7 ms, or one fifth of the original time. Using the two costs rounded to tenths of a millisecond gives

$ T_"data" &= 2^20 times 75 "ns" approx 78.6 "ms" \ T_"data + walks" &approx 78.6 "ms" + 15.7 "ms" = 94.3 "ms." $

The entries compete with the data for L3 space. A walk that has to go to DRAM takes 75 ns in place of 15 ns. With 4 KiB pages, the entries alone fill a 32 MiB L3 when the heap reaches 16 GiB.

=== What a larger page changes

A level 3 entry can point straight to a 2 MiB frame. The nine bits that would have selected a level 4 entry now belong to the offset. This _huge page_ saves one load on a full walk and covers 512 times as much memory per TLB entry. Ending the walk at level 2 maps 1 GiB and saves two loads.

With 2 MiB pages the chain through the 4 GiB heap needs 2,048 translations, exactly the capacity of the second-level TLB in Table 4.1. For the 64 GiB heap, the level 3 entries now take 256 KiB in place of the 128 MiB of level 4 entries.

=== When a huge page wastes memory

Suppose a process writes to 1,000 small objects, each in a different 2 MiB region. If each object fits in one base page, the process needs about 4 MiB of frames in total. Backing every region with a huge page takes nearly 2 GiB. The unused space inside allocated pages is _internal fragmentation_.

The kernel must also clear a fresh frame before giving it to the process. At 60 GB/s, clearing 4 KiB takes about 0.07 µs. Clearing 2 MiB takes 35 µs. A program that fills the whole page pays the same clearing cost per byte and can avoid 511 faults. A program that writes a single small object waits for the kernel to clear all 2 MiB.

A 2 MiB page needs 512 consecutive frames starting on a 2 MiB boundary. Even with enough free memory, the kernel may have to move other pages to make room, a process called _compaction_. Large, long-lived arrays with frequent TLB misses benefit most when the program uses much of each page.

== Parallel lookups, shootdowns, and devices

=== Parallel cache and TLB lookup

On a 4 KiB page, translation leaves the low 12 address bits unchanged. In the 32 KiB L1 of Figure 3.2, the low six bits select the byte within a line and the next six select one of 64 sets. The cache can start reading set 42 as soon as the CPU computes the virtual address.

#figure(
  align(center)[
    #box(width: 240pt, height: 154pt)[
      #set text(font: "Libertinus Serif", size: 7.8pt, fill: ink)
      #place(top + left, dx: 1pt, dy: 0pt, mp-block(236pt, 17pt, mp-cpu, [Virtual address 0x7F1234605A9C]))
      #for (x, field, value, unit, action, result, col) in (
        (1pt, [Page number], [0x7F1234605], [L1 data TLB], [Translate the page], [Frame number 0x123456], mp-pastel-tan),
        (123pt, [Low 12 offset bits], [0xA9C], [L1 set index], [Bits 6 through 11 select set 42], [Eight tags and lines], mp-pastel-green),
      ) {
        let mid = x + 57pt
        mp-varrow(mid, 19pt, 29pt, both: false, head: 3.5pt)
        place(top + left, dx: x, dy: 29pt, mp-block(114pt, 21pt, col, field, sub: value))
        mp-varrow(mid, 52pt, 62pt, both: false, head: 3.5pt)
        place(top + left, dx: x, dy: 62pt, mp-block(114pt, 22pt, mp-cache, unit, sub: action))
        mp-varrow(mid, 86pt, 107pt, both: false, head: 3.5pt)
        place(top + left, dx: x, dy: 91pt, box(width: 114pt, align(center, box(fill: white, inset: (x: 3pt, y: 1pt), text(size: 7.5pt, result)))))
      }
      #place(top + left, dx: 1pt, dy: 107pt, mp-block(236pt, 17pt, mp-pastel-tan, [Match the frame number to a valid tag]))
      #mp-varrow(119pt, 126pt, 137pt, both: false, head: 3.5pt)
      #place(top + left, dx: 50pt, dy: 137pt, mp-block(138pt, 15pt, mp-pastel-blue, [L1 data at bytes 28 through 31], font-size: 7.8pt))
    ]
  ],
  kind: image,
  placement: auto,
  caption: [The TLB translates the page while L1 reads the set.],
) <fig-parallel-lookup>

At the same time, the L1 data TLB looks up page `0x7F1234605`. Its result, frame number `0x123456`, is exactly the physical tag the cache needs. As Figure 4.2 shows, the two results meet at the tag comparison. If the permissions allow the load and a tag matches, the four cycles for an L1 hit cover both lookups.

=== Switching address spaces

The two processes that printed the same address must never use each other's translations. Without _address-space tags_, switching page tables requires discarding cached translations specific to the old address space. With a tag, a TLB entry matches only when both the page number and the address space match. Switching processes can then leave both sets of translations in the TLB.

=== Changing a mapping on several cores

When a process calls `munmap` to remove a mapping, any core running that process may still have the old translation. The tag still matches, so the core could keep using it. Before reusing the frame, the kernel must make sure that no core can use the stale entry. Withdrawing write permission requires the same care.

The kernel can interrupt the other active cores and wait for each to confirm that it has discarded the entry. This is a _TLB shootdown_. On a 64-core machine, if each of the other 63 cores spends 2,000 cycles handling the interrupt, the combined CPU time at 4 GHz is

$ (63 times "2,000 cycles") / (4 "GHz") = 31.5 "µs." $

Each core loses 0.5 µs. The handlers can run in parallel, so elapsed time depends on when the last core answers. The kernel can batch several pages into one shootdown, and some processors broadcast the invalidation in hardware.

=== Device addresses

A network card can write a packet into memory by _direct memory access_ (DMA). The driver maps a buffer for DMA and gives the card the resulting device address. Passing a pointer from `malloc` instead would require explicit support for sharing the process's address space.

An _input/output memory management unit_ (IOMMU) translates device addresses and checks permissions. The IOMMU uses the device's identity to select a page table, so the same address from two devices can reach different frames. The IOMMU can also map scattered frames to one contiguous DMA buffer.

The IOMMU caches translations in its own TLB. When a driver removes a DMA mapping, it must also invalidate any entries the IOMMU cached for that mapping. A busy driver can avoid repeated invalidations by recycling buffers with their DMA mappings intact.

Page mappings change seldom enough for the kernel to interrupt cores when necessary. Ordinary stores change shared cache lines far too often for software to coordinate each change.
