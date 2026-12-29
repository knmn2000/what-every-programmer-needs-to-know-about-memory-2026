#import "../template.typ": (
  ink, ink-muted, heading-blue, rule-black, rule-mid, rule-muted,
  mp-cpu, mp-cache, mp-ctrl, mp-ctrl-dark, mp-ram, mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-red,
  mp-block, mp-harrow, mp-varrow, mp-head, ckt-dot, wf-hex,
)

= CPU Caches

On a desktop with 32 MiB of on-die L3 cache and 32 GiB of DRAM, its L3 alone can hold one byte in every 1,024 at any moment. Every load and store depends on whether the byte it wants belongs to that small resident fraction, and the choice of what to keep is made in hardware, billions of times per second, without asking the program. Page tables, multicore sharing, and data layout all build on the vocabulary defined here.

== Locality and the Cache Hierarchy

Nothing about SRAM requires it to be a cache. A processor could map its on-die SRAM to a fixed address range, called a _scratchpad_, and let software copy data in and out. Many microcontrollers and signal processors do exactly that. So do the GPUs and accelerators we examine later, where software allocates explicit scratchpad storage per thread block and stages tiles of known reuse by hand.

General-purpose machines rarely enjoy those conditions. On-die SRAM capacity changes with every processor model, so a program written to manage 1 MiB of scratchpad would waste half of a 2 MiB part and fail on a 512 KiB one. A library function cannot know what its caller has already placed there. The operating system would have to save and restore the contents on every context switch, or divide the space among processes that know nothing about each other. The copying itself also costs instructions, which are hard to recover when a successful access saves only tens of nanoseconds.

A _cache_ avoids these problems by staying out of the programming model. It holds temporary copies of main memory, finds them by their ordinary memory addresses, and fills itself on demand as the program touches data. Software written before a given cache existed still computes the same results on it, without recompilation.#footnote[Processors do offer prefetch hints and, on some server parts, a way to reserve a share of the L3 for chosen processes. They change timing, never results.]

=== Temporal and Spatial Locality

Automatic management works because programs are predictable in two ways. Consider a loop that sums an array:

```
long sum = 0;
for (size_t i = 0; i < n; i++)
    sum += a[i];
```

The same few instructions run on every iteration. Reusing an address within a short time is called _temporal locality_. The elements of `a` are read only once each, but every element sits right beside the one read before it. Touching the neighbors of a recently used address is called _spatial locality_. A cache exploits the first by keeping what was just used, and the second by fetching more than was asked for. The unit of that fetch is the _cache line_, an aligned 64-byte block on x86-64 and on most ARM64 processors.#footnote[Apple's M-series ARM64 cores are a common exception, pairing 64-byte L1 lines with 128-byte L2 lines. Code that aligns data to avoid contention should query the platform's interference size. This paper uses 64 bytes throughout.]

With 4-byte elements, one line holds sixteen of them, so a cold miss on the first element brings in the next fifteen. To isolate the effect of cache lines before prefetching and load overlap enter later in this section, suppose each element waits serially for the previous one, with an L1 hit costing 4 cycles and a trip to DRAM costing 300:

$ 15 / 16 times 4 + 1 / 16 times 300 = 22.5 "cycles per element" $

Even under that deliberately serialized estimate, fetching whole lines cuts the average wait roughly thirteenfold compared with missing on every element. On a second pass over a resident array, every load hits in L1 at 4 cycles of latency, and an out-of-order core overlaps independent loads to retire multiple elements per cycle.

=== Levels, Slices, and Sharing

One cache is not enough, because an SRAM array gets slower as its wires lengthen. An array that answers in 4 or 5 cycles can hold a few tens of KiB, while one that holds tens of MiB needs at least ten times as long. Processors therefore stack several caches, each larger and slower than the last, and a request moves outward until some level holds the line. Figure 3.1 shows the usual arrangement and Table 3.1 lists typical sizes and latencies.

#figure(
  align(center)[
    #box(width: 240pt, height: 222pt)[
      #set text(font: "Libertinus Serif", size: 7.4pt, fill: ink)
      #for (cx, name) in ((4pt, [Core 0]), (130pt, [Core 1])) {
        // Execution core
        place(top + left, dx: cx, dy: 2pt, mp-block(104pt, 23pt, mp-cpu, name, sub: [2 SMT threads], font-size: 7.8pt))
        // Parallel instruction supply paths: Decode (from L1i) and Micro-op Cache both feed Core
        place(top + left, dx: cx, dy: 38pt, mp-block(28pt, 23pt, mp-pastel-tan, [Dec.], font-size: 6.8pt))
        place(top + left, dx: cx + 32pt, dy: 38pt, mp-block(32pt, 23pt, mp-cache, [uOp\ Cache], font-size: 6.7pt))
        place(top + left, dx: cx, dy: 73pt, mp-block(64pt, 21pt, mp-cache, [L1i], sub: [32 KiB], font-size: 7.4pt))
        // Decode & uOp Cache parallel paths into Core
        mp-varrow(cx + 14pt, 38pt, 25pt, both: false, head: 3.5pt)
        mp-varrow(cx + 48pt, 38pt, 25pt, both: false, head: 3.5pt)
        // L1i feeds Decode; Decode fills uOp Cache on miss
        mp-varrow(cx + 14pt, 73pt, 61pt, both: false, head: 3.5pt)
        mp-harrow(cx + 28pt, 49.5pt, cx + 32pt, both: false, head: 2.6pt, stroke-w: 0.6pt)
        // L2 feeds L1i
        mp-varrow(cx + 32pt, 108pt, 94pt, both: false, head: 3.5pt)
        // Data path: core <-> L1d <-> L2
        place(top + left, dx: cx + 68pt, dy: 38pt, mp-block(36pt, 56pt, mp-cache, [L1d], sub: [48 KiB], font-size: 7.3pt))
        mp-varrow(cx + 86pt, 25pt, 38pt, head: 3.5pt)
        mp-varrow(cx + 86pt, 94pt, 108pt, head: 3.5pt)
        // Private unified L2
        place(top + left, dx: cx, dy: 108pt, mp-block(104pt, 22pt, mp-cache, [Private L2], sub: [2 MiB, code and data], font-size: 7.5pt))
        mp-varrow(cx + 52pt, 130pt, 145pt, head: 3.6pt)
      }
      // On-die interconnect
      #place(top + left, dx: 4pt, dy: 145pt, mp-block(230pt, 15pt, mp-ctrl-dark, [Ring or Mesh Interconnect], text-color: white, font-size: 7.6pt))
      // Shared L3 slices and memory controller
      #for (sx, lbl) in ((4pt, [L3 Slice 0]), (60pt, [L3 Slice 1]), (124pt, [L3 Slice _n_])) {
        place(top + left, dx: sx, dy: 174pt, mp-block(48pt, 19pt, mp-cache, lbl, font-size: 7.3pt))
        mp-varrow(sx + 24pt, 160pt, 174pt, head: 3.6pt)
      }
      #place(top + left, dx: 108pt, dy: 177pt, box(width: 16pt, align(center, text(size: 9pt, weight: "bold")[...])))
      #place(top + left, dx: 184pt, dy: 174pt, mp-block(50pt, 19pt, mp-ctrl, [IMC], font-size: 7.6pt))
      #mp-varrow(209pt, 160pt, 174pt, head: 3.6pt)
      #mp-varrow(209pt, 193pt, 205pt, head: 3.6pt)
      #place(top + left, dx: 184pt, dy: 208pt, box(width: 50pt, align(center, text(weight: "bold", size: 7.8pt)[DDR5])))
      #place(top + left, dx: 4pt, dy: 201pt, box(width: 168pt, align(center, text(size: 7.5pt, style: "italic", fill: ink-muted)[Shared L3 across cores on this die])))
    ]
  ],
  kind: image,
  placement: auto,
  caption: [Private and Shared Caches in a Multi-Core CPU],
) <fig-cache-hierarchy>

The first level is split in two. The front end of the core fetches instructions every cycle from the L1 instruction cache (L1i), while the load and store units perform two or three data accesses in that same cycle against the L1 data cache (L1d). Separate arrays give each side its own ports and keep a data-heavy loop from evicting its own code. Because variable-length x86-64 instructions are expensive to decode, those cores add a _micro-op cache_ beside the decoders holding several thousand already-decoded operations; a hit bypasses ordinary decoding and lets a hot loop run directly from the micro-op cache.#footnote[ARM64 instructions are all 4 bytes long and much cheaper to decode in parallel, so several recent designs, including Arm's Cortex-A715 and Cortex-X4 cores, dropped dedicated macro-op caches.]

In the performance-core topology of Figure 3.1, both L1 caches are backed by a private unified L2 that holds code and data together (efficiency-core clusters on hybrid CPUs instead often share one L2 across four cores). Beyond the L2, cores on the same die or chiplet share a last-level cache, L3 on most machines, built as a set of _slices_ joined by a ring or mesh with a physical-address hash assigning each line to one slice. Any core on that die can use any slice, so one busy thread can spread over the whole local L3 while its neighbors sleep, and read-only data shared by several cores needs to be stored there only once. A slice on the far side of the interconnect takes longer to answer than the one next door, so quoted L3 latencies are averages.

#figure(
  {
    set text(size: 8.3pt)
    table(
      columns: (auto, 1.25fr, auto, auto, 1.1fr, auto),
      inset: (x: 3.8pt, y: 3.2pt),
      align: (left, right, right, right, right, left),
      table.header(
        [*Level*], [*Capacity*], [*Ways*], [*Cycles*], [*Time*], [*Scope*],
      ),
      [L1i], [32--64 KiB], [4--16], [n/a], [n/a], [Private],
      [L1d], [32--64 KiB], [4--12], [4--5], [1--1.3 ns], [Private],
      [L2], [1--3 MiB], [8--16], [14--17], [3.5--4.3 ns], [Private],
      [L3], [32--96 MiB], [12--16], [45--80], [11--20 ns], [Shared],
      [DRAM], [16+ GiB], [n/a], [300], [75 ns], [Shared],
    )
  },
  caption: [Illustrative CPU Cache Levels in 2026 (4 GHz Core)],
) <tab-cache-levels>

The latencies in Table 3.1 are _load-to-use_ figures, the wait between issuing a load and a dependent instruction consuming the value.#footnote[Data sheets rarely quote a comparable figure for the L1i. Individual products vary widely, from Intel's Lion Cove P-core (48 KiB L0, 192 KiB L1, up to 3 MiB L2) to Arm's Neoverse N2 (64 KiB 4-way L1), so always check the part you run on.] Each step outward costs about three to five times more than the one before, and the last step off the chip costs four to seven times more again.

Two details of sharing regularly surprise people sizing data from a specification sheet. The first is _simultaneous multithreading_ (SMT). Two hardware threads let a core work on one program while the other waits, but they share one set of L1 and L2 caches competitively without a guaranteed partition. Linux reports two logical CPUs, yet two busy threads with unrelated working sets evict each other's lines and shrink the effective cache each thread holds. The second is that the L3 total on a server data sheet is often a sum over chiplets. An AMD EPYC 9654 advertises 384 MiB of L3 assembled from twelve chiplets of 32 MiB each, so a thread gets the 32 MiB on its own chiplet, and fetching a line from another chiplet can take nearly as long as going to memory.

== Cache Lines, Sets, Tags, and Associativity

A cache stores copies, so every stored block needs a label recording which memory address it came from. That label is the _tag_, and it takes up SRAM too. In the 32 KiB cache we take apart below, a tag is 36 bits wide whether the data is divided into words or into lines. Attach one to every 8-byte word and the labels add 56 percent on top of the data. Attach one to every 64-byte line and they add 7 percent:

$ 36 / (8 times 8) approx 56% quad "versus" quad 36 / (64 times 8) approx 7% $

Tag overhead argues for long lines, and the memory bus argues against overdoing it. One 16-beat burst on a DDR5 sub-channel delivers exactly the 64 bytes that fill a line. A 256-byte line would shrink the tags further, but every isolated miss would then occupy the channel for four bursts.

A program therefore pays for the lines it touches rather than the bytes it uses. An aligned array of 1,024 records spans 512 lines at 32 bytes per record and 256 lines at 16 bytes. If a loop visits every record, trimming the record halves its memory traffic. If the loop visits only ten scattered records, both layouts touch up to ten cache lines and show little difference.

=== Slicing an Address

Letting a line sit anywhere would force the hardware to search everywhere. Caches instead use part of the address to decide where a line may go. The storage is divided into _sets_, each holding a small fixed number of line slots called _ways_. An address selects exactly one set, and its line may occupy any way within that set. For capacity $C$, $W$ ways, and lines of $B$ bytes, a 32 KiB, 8-way cache has:

$ S = C / (W times B) = (32 "KiB") / (8 times 64 "B") = 64 "sets" $

Picking one byte out of 64 takes $log_2 64 = 6$ address bits, the _line offset_. Picking one of 64 sets takes the next 6 bits, the _set index_. Whatever is left becomes the tag, which for a 48-bit physical address is $48 - 6 - 6 = 36$ bits. Take a 4-byte load from physical address $A =$ `0x123456A9C`:

$ "offset" &= A mod 64 = 28 \ "set" &= floor(A \/ 64) mod 64 = 42 \ "tag" &= floor(A \/ 4096) = "0x123456" $

Because the line size and the number of sets are powers of two, no divider is involved. Each field is a fixed group of address wires.

#figure(
  align(center)[
    #box(width: 504pt, height: 252pt)[
      #set text(font: "Libertinus Serif", size: 8pt, fill: ink)

      // Address register: tag 47..12, set index 11..6, line offset 5..0
      #for (ax, aw, col, lbl, hi, lo) in (
        (92pt, 214pt, mp-pastel-tan, [Tag = 0x123456], [47], [12]),
        (306pt, 78pt, mp-pastel-green, [Set Index = 42], [11], [6]),
        (384pt, 78pt, mp-pastel-blue, [Offset = 28], [5], [0]),
      ) {
        place(top + left, dx: ax, dy: 12pt, rect(width: aw, height: 18pt, fill: col, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 8.2pt, lbl))))
        place(top + left, dx: ax + 3pt, dy: 2pt, text(size: 7.2pt, hi))
        place(top + left, dx: ax, dy: 2pt, box(width: aw - 3pt, align(right, text(size: 7.2pt, lo))))
      }
      #place(top + left, dx: 4pt, dy: 16.5pt, text(weight: "bold", size: 8.2pt)[Physical Address])

      // Address tag routed left of the decoder to the comparator bus (blue)
      #let tagw = 0.85pt + heading-blue
      #place(top + left, dx: 104pt, dy: 30pt, line(end: (0pt, 8pt), stroke: tagw))
      #place(top + left, dx: 8pt, dy: 38pt, line(end: (96pt, 0pt), stroke: tagw))
      #place(top + left, dx: 8pt, dy: 38pt, line(end: (0pt, 150pt), stroke: tagw))
      #place(top + left, dx: 8pt, dy: 188pt, line(end: (343pt, 0pt), stroke: tagw))

      // Set index routed to the decoder (red, like the selected row)
      #let setw = 0.85pt + mp-red
      #place(top + left, dx: 345pt, dy: 30pt, line(end: (0pt, 16pt), stroke: setw))
      #place(top + left, dx: 35pt, dy: 46pt, line(end: (310pt, 0pt), stroke: setw))
      #mp-varrow(35pt, 46pt, 66pt, both: false, col: mp-red, stroke-w: 0.85pt, head: 4pt)

      // Set decoder
      #place(top + left, dx: 24pt, dy: 66pt, rect(width: 22pt, height: 70pt, fill: mp-pastel-green, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, rotate(-90deg, reflow: true, text(weight: "bold", size: 8pt)[Set Decoder]))))

      // Selected-set wordline from the decoder across every way
      #place(top + left, dx: 46pt, dy: 101pt, line(end: (386pt, 0pt), stroke: 1.2pt + mp-red))

      // Ways: tag column + data column, five drawn rows (set 42 selected)
      #for (wx, wname, wtag) in (
        (70pt, [Way 0], [0x0A41F2]),
        (190pt, [Way 1], [0x123456]),
        (330pt, [Way 7], [0x7C0033]),
      ) {
        place(top + left, dx: wx, dy: 53pt, box(width: 102pt, align(center, text(weight: "bold", size: 8pt, wname))))
        for r in range(5) {
          let sel = r == 2
          let ry = 66pt + r * 14pt
          place(top + left, dx: wx, dy: ry, rect(width: 42pt, height: 14pt, fill: if sel { mp-pastel-tan } else { white }, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, text(size: 7.4pt, if sel { wtag } else { [] }))))
          place(top + left, dx: wx + 42pt, dy: ry, rect(width: 60pt, height: 14pt, fill: if sel { mp-pastel-blue } else { white }, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, text(size: 7.4pt, if sel { [64-byte line] } else { [] }))))
        }
        place(top + left, dx: wx, dy: 94pt, rect(width: 102pt, height: 14pt, stroke: 1.1pt + mp-red))
        // Stored tag down into the comparator
        mp-varrow(wx + 21pt, 136pt, 159pt, both: false, head: 3.8pt)
        // Address tag up into the comparator from the blue bus
        mp-varrow(wx + 21pt, 188pt, 175pt, both: false, head: 3.8pt, col: heading-blue, stroke-w: 0.85pt)
        if wx < 330pt { place(top + left, dx: wx + 21pt - 1.7pt, dy: 188pt - 1.7pt, circle(radius: 1.7pt, fill: heading-blue, stroke: none)) }
        place(top + left, dx: wx + 13pt, dy: 159pt, circle(radius: 8pt, fill: white, stroke: 0.8pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 9pt)[=])))
        // Hit signal and data line into the way multiplexer
        place(top + left, dx: wx + 29pt, dy: 167pt, line(end: (15pt, 0pt), stroke: 0.75pt + rule-black))
        mp-varrow(wx + 44pt, 167pt, 206pt, both: false, head: 3.8pt)
        mp-varrow(wx + 76pt, 136pt, 206pt, both: false, head: 3.8pt)
      }
      #place(top + left, dx: 232pt, dy: 153pt, text(size: 7.6pt, style: "italic")[hit])
      #place(top + left, dx: 269pt, dy: 153pt, text(size: 7.6pt, style: "italic")[line])
      #place(top + left, dx: 292pt, dy: 95pt, box(width: 38pt, fill: none, align(center, box(fill: white, inset: (x: 3pt, y: 1pt), text(weight: "bold", size: 9pt)[...]))))

      // Row labels to the right of way 7
      #for (ly, lbl) in ((70pt, [Set 0]), (98pt, [Set 42]), (126pt, [Set 63])) {
        place(top + left, dx: 437pt, dy: ly, text(size: 7.8pt, lbl))
      }

      #for ly in (82.5pt, 110.5pt) {
        place(top + left, dx: 444pt, dy: ly, text(size: 8pt)[$dots.v$])
      }

      // Way multiplexer and byte select
      #place(top + left, dx: 70pt, dy: 206pt, rect(width: 362pt, height: 18pt, fill: mp-pastel-tan, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 8.2pt)[8-to-1 Way Multiplexer])))
      #mp-harrow(432pt, 215pt, 452pt, both: false, head: 3.8pt)
      #place(top + left, dx: 452pt, dy: 201pt, rect(width: 48pt, height: 28pt, fill: mp-pastel-blue, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon)[#set par(leading: 0.3em); #text(weight: "bold", size: 7.8pt)[Byte\ Select]]))
      #place(top + left, dx: 423pt, dy: 30pt, line(end: (0pt, 16pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 423pt, dy: 46pt, line(end: (63pt, 0pt), stroke: 0.75pt + rule-black))
      #mp-varrow(486pt, 46pt, 201pt, both: false, head: 3.8pt)
      #mp-varrow(476pt, 229pt, 241pt, both: false, head: 3.8pt)
      #place(top + left, dx: 446pt, dy: 243pt, box(width: 58pt, align(center, text(size: 7.8pt)[4 B to core])))
      #mp-harrow(70pt, 215pt, 52pt, both: false, head: 3.8pt)
      #place(top + left, dx: 0pt, dy: 206pt, box(width: 50pt, align(right)[#set par(leading: 0.3em, justify: false); #text(size: 7.8pt)[No match:\ ask L2]]))
    ]
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Address Slicing and Lookup in a 32 KiB, 8-Way Set-Associative Cache (Way 1 Matches)],
) <fig-set-assoc>

Figure 3.2 traces the lookup. The set index drives a decoder that opens set 42 in all eight ways at once, much as a row address opens a DRAM row. Eight stored tags come out, and eight comparators check them in parallel against the tag bits of the address. At most one valid entry can match, and its comparator steers the multiplexer to pass that way's line through, and the offset picks 4 bytes out of the 64. If none matches, the access is a _miss_ and the request goes on to the next level.#footnote[Programs supply virtual addresses, and an L1d that waited for a complete translation before starting would never answer in 4 cycles. The trick that lets both proceed at once depends on page size, so we return to it with address translation.]

=== Choosing the Number of Ways

With one way per set, our 32 KiB cache would have 512 sets and every line would have exactly one possible home. This _direct-mapped_ organization needs a single comparator and is as fast as a cache can be. Its weakness is that two hot lines sharing an index evict each other on every access, even while the other 511 slots sit empty.

A _fully associative_ cache goes to the other extreme. It has one set, so a line can go anywhere, but every access must compare its tag with all 512 stored tags. That is affordable for structures with a few dozen entries, such as the buffers that cache address translations, and far too slow and power-hungry for an L1d.

_Set-associative_ caches take the middle course, with four to sixteen comparators working in parallel so that several lines sharing an index can coexist. This also explains the odd-looking 48 KiB L1d found in many current cores. It has twelve ways, and 48 KiB divided by $12 times 64$ bytes is again 64 sets. The designers added ways and left the index bits alone, for a reason that appears once virtual addresses enter the lookup.

=== Conflict Misses and Replacement

Eight ways make collisions uncommon without ruling them out. In our example, any two addresses 4 KiB apart carry the same set index, because 64 sets of 64 bytes cover exactly 4 KiB. A loop that cycles through nine lines at that spacing asks one set to hold nine lines in eight ways. Under strict least-recently-used replacement, the line evicted is always the one needed next. Every access misses, although the loop uses 576 bytes of a 32 KiB cache.

Ordinary code runs into this when an array dimension is a power of two. Walk down one column of a row-major $512 times 512$ matrix of 8-byte doubles and consecutive elements lie 4,096 bytes apart. Padding each row to 520 doubles changes the stride to 4,160 bytes:

$ 4096 / 64 mod 64 = 0 quad "versus" quad 4160 / 64 mod 64 = 1 $

Both first cold traversals still fetch 512 distinct lines, yet padding matters as soon as the program revisits that column or touches neighboring columns on the same lines. At the first stride, all 512 lines fight over one set and only eight survive at a time. At the second, successive rows land in successive sets, spreading the 512 lines evenly at eight per set so the entire column stays resident. Larger caches have the same weakness at larger strides, although L3 slices hash their index bits to scatter such regular patterns.

When a line arrives and its set is full, one resident has to leave. Discarding the least recently used line (LRU) is the natural policy, but exact LRU over eight ways has to distinguish $8! = "40,320"$ possible orderings. That requires at least 16 bits per set, updated whenever an access hits a way other than the most recently used one. Many L1 caches settle for tree pseudo-LRU. Seven bits form a small binary tree over the eight ways, each pointing away from the half that was used most recently, and following them down from the root finds a line that has not been used lately, if not always the oldest one.

Larger caches add a guess about the future. _Re-reference interval prediction_ (RRIP) keeps a small counter per line, often 2 bits (values 0 through 3), estimating how soon the line will be needed again. Under static RRIP, new arrivals enter at 2 (close to eviction), hits promote a line to 0, and replacements look for a line at 3, incrementing every counter in the set until one qualifies. A streaming scan over cold data therefore replaces its own lines quickly before displacing hotter residents, although a long enough scan can still push hot lines out.

== Reads, Writes, Evictions, and Dirty Lines

A load that misses picks a victim and waits for the fill, and some designs forward the requested word before the rest of the line is in place. For a store, the hardware must also settle when the new value travels outward to memory and what to do about the bytes in the line that are not written.

=== Write-Back and Dirty Lines

A _write-through_ cache passes every store on to the next level immediately. The outer copy is never stale, but a loop that issues a million unmerged 8-byte stores to one counter sends a million updates downstream. A _write-back_ cache modifies only its own resident line, sets a _dirty_ bit on the line, and defers the rest. The same million increments then cost a single line transfer whenever the line finally leaves:

$ 10^6 times 8 "B" = 8 "MB" quad "versus" quad 64 "B" $

Mainstream processors use write-back throughout the data hierarchy, and the deferral has a side effect. Evicting a clean line requires no dirty-data write-back, because this cache has made no unrecorded changes to it. Evicting a dirty line requires a write, which waits in a small write-back buffer while the new line comes in. If that buffer fills up, new misses have to wait as well. A read-only loop can therefore run slowly when its misses force out dirty lines left behind by an earlier pass.

=== Read for Ownership

Suppose a store writes 8 bytes into a line that is not in the cache. The hardware cannot simply keep those 8 bytes, because validity is tracked per line and the other 56 would be garbage. It must also make sure that no other core goes on reading an old copy. A _read for ownership_ (RFO) takes care of both. It fetches the current contents of the line and invalidates every other cached copy. If the core already holds the line in a shared, read-only state, it needs only the permission and can skip the data transfer. Keeping track of those permissions is the job of cache coherence, which we take up later.

A cold store that misses therefore begins with a read, and the traffic adds up. Copying a 64 MiB buffer into a cold destination with ordinary write-allocate stores reads the source, reads the destination for ownership, and eventually writes the destination back. Assuming equal sustained bandwidth of 60 GB/s across reads and writes:

$ T_"copy" = (3 times 64 "MiB") / (60 "GB/s") approx 3.36 "ms" $

A third of that traffic fetches bytes that are about to be overwritten. Some processors can suppress redundant ownership reads when full-line writes are detected, and _non-temporal_ store instructions avoid them explicitly by assembling a full line in a write-combining buffer and sending it to memory without allocating in the caches, bringing the copy down to about 2.24 ms. They are a poor choice when the destination will be read again soon.#footnote[Vectorized `memcpy` implementations in glibc switch to non-temporal stores on x86-64 above a cache-size-dependent threshold that can also be tuned at runtime, one more reason not to hand-roll a copy loop.]

=== Inclusive and Non-Inclusive Hierarchies

An _inclusive_ L3 keeps its own copy of every line held in the private caches. The benefit is that a miss in the L3 proves that no core on the chip holds a copy. The drawback is that evicting a line from the L3 forces it out of the private caches too. Hits in an L1 are invisible to the L3, so a line that one core uses constantly can look idle from the outside and be thrown out.

Duplicates were cheap when each L2 held 256 KiB. On a 16-core processor with 2 MiB per core, the private caches alone add up to:

$ 16 times 2 "MiB" = 32 "MiB" $

An inclusive 32 MiB L3 could end up holding nothing but copies. Most current designs are therefore _non-inclusive_. A line may be in the L2, in the L3, or in both, and a separate directory records which cores hold what. Some run the L3 mainly as a _victim cache_, filled by lines evicted from the L2 instead of by fetches from memory.#footnote[Non-inclusive makes no promise in either direction. Only an _exclusive_ policy guarantees that a line is never held in two levels at once.] On such a machine, a thread can keep roughly its L2 plus its share of the L3 close by.

=== Three Kinds of Misses

Start with an empty cache. Against a demand-only, fully associative LRU baseline of equal capacity, misses fall into three classic categories. The first access to any line misses in every cache, making it a _compulsory_ miss. Access the line again right away and it hits. Return after touching more distinct lines than a fully associative cache of the same capacity can hold, and it misses for lack of _capacity_. Return after only eight other lines that all happened to share its set in an 8-way cache, and it is a _conflict_ miss, even though most of the cache sits unused.

The remedies differ. Compulsory misses shrink when every line carries more useful bytes, or when a prefetcher gets there first. Capacity misses call for smaller data, or for processing it in blocks that fit. Conflict misses can shrink when the stride or alignment changes. Once several cores write to shared data, a fourth kind appears when another core takes the line away.

Capacity misses are easy to observe from the outside. Link all the cache lines of a buffer into one random cycle, warm the traversal once so compulsory startup noise settles, and record the average time per link as the buffer grows. The result is a staircase. A link takes 4 or 5 cycles while the buffer fits in the L1d, about 15 up to the size of the L2, and 45 to 80 while it fits in the L3, after which the curve climbs toward 300. The treads sit at the latencies in Table 3.1 and the risers at its capacities, somewhat rounded because conflict misses begin before a level is full and because address translation adds steps of its own. Comparing the size of a program's hot data with those capacities is the quickest performance estimate available.

== Prefetching and Memory-Level Parallelism

The staircase experiment is deliberately cruel, because no link can be followed before the previous one arrives. Most programs give the hardware more room than that.

=== Overlapping Misses

An out-of-order core does not stop at a load that misses. It keeps fetching internal operations into a _reorder buffer_ (ROB), executes any whose inputs are ready, and retires them in program order. Large current cores hold roughly 450 to 600 entries this way (for instance, 448 on AMD Zen 5, 512 on Intel Redwood Cove, and 576 on Intel Lion Cove), which is still not enough to hide a trip to DRAM. Allocating four entries per cycle while retirement is blocked behind an unfinished load fills a 512-entry buffer after:

$ 512 / (4 "per cycle") = 128 "cycles" < 300 "cycles" $

Other execution queues can fill even sooner, and once any required queue is full the front end stalls behind that unfinished load. What the buffer does provide is a view of the next few hundred operations, and independent loads among them can start their own misses in the meantime. Having several misses outstanding at once is called _memory-level parallelism_ (MLP).

Each outstanding miss needs a record of which line was requested and which instructions are waiting for it. The cache keeps these records in _miss status holding registers_ (MSHRs), which some vendor manuals call line fill buffers. A second load to a line that is already on its way joins the existing entry instead of sending another request. A load to a different line takes a new entry, and once all entries are in use, further misses wait. Intel's Golden Cove core documents 16 L1d line fill buffers and 48 L2 miss-queue entries, while AMD's Zen 3 provides 24 L1 fill buffers.

The average number of misses in flight governs achieved bandwidth up to the channel's hardware ceiling. With $N$ lines of $B$ bytes outstanding in steady state and latency $L$, data arrives at $N B \/ L$. One miss at a time gives 64 bytes per 75 ns, or 0.85 GB/s. Sixteen at a time give:

$ (16 times 64 "B") / (75 "ns") approx 13.7 "GB/s" $

Run the formula backward and 60 GB/s of streaming requires roughly 70 lines in flight on average. A single core's L1d cannot hold that many entries, so saturating high-bandwidth channels typically draws on deeper L2 miss queues, hardware prefetchers, and multiple cores working together. The 128 banks of a dual-channel desktop can work on dozens of rows concurrently, provided that somebody asks.

=== Hardware Prefetchers

A _hardware prefetcher_ watches the addresses going by and requests the lines it expects to be needed next, before any load instruction asks. A _stream_ prefetcher notices accesses to successive lines and runs ahead of them. A _stride_ prefetcher remembers the distance between the last few addresses used by each load instruction, so it can follow a loop that reads one field from every 192-byte record (a fixed 3-line stride).

The prefetcher also has to run far enough ahead. If a miss takes 300 cycles and the loop consumes a new line every 12 cycles, it needs a lead of:

$ 300 / 12 = 25 "lines" $

A shorter lead hides only part of the wait. A much longer one, or a guess that turns out wrong, spends bandwidth on lines nobody uses and may evict something useful.

Many physical-address prefetchers next to the L2 stop at a 4 KiB page boundary, because the page that follows in the program's address space may sit anywhere in physical memory. A sequential stream gets $4096 \/ 64 = 64$ lines from each page before the prefetcher has to pick up the trail again, and a stride that covers most of a page leaves it almost nothing to work with.#footnote[Some recent cores prefetch across page boundaries using virtual addresses. A few data-memory-dependent prefetchers even follow loaded values that look like pointers, a feature that the Augury and GoFetch studies showed can leak data and cryptographic keys on Apple silicon through timing.] Random indices, as in `a[idx[i]]`, defeat both kinds of pattern detection, but those loads are still independent and the reorder buffer can overlap them on its own.

=== Why Pointer Chasing Is Slow

An irregularly scattered linked list defeats both mechanisms at once. The address of the next node is stored inside the node that is still on its way, so there is nothing for the reorder buffer to start early and no pattern for a prefetcher to learn. One MSHR is busy and the rest are idle.

#figure(
  align(center)[
    #box(width: 504pt, height: 150pt)[
      #set text(font: "Libertinus Serif", size: 8pt, fill: ink)
      #let x0 = 112pt
      #let k = 0.29pt // points per cycle
      // Light grid at 300-cycle intervals
      #for t in range(5) {
        place(top + left, dx: x0 + t * 300 * k, dy: 6pt, line(end: (0pt, 122pt), stroke: (paint: rule-muted, thickness: 0.5pt, dash: "dotted")))
        place(top + left, dx: x0 + t * 300 * k - 20pt, dy: 131pt, box(width: 40pt, align(center, text(size: 7.6pt, ("0", "300", "600", "900", "1,200").at(t)))))
      }
      #place(top + left, dx: x0, dy: 128pt, line(end: (1270 * k, 0pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: x0 + 1275 * k, dy: 131pt, text(size: 7.6pt, style: "italic")[cycles])

      // (a) Dependent chain: one MSHR busy
      #place(top + left, dx: 0pt, dy: 10pt, text(weight: "bold", size: 8.4pt)[Dependent chain])
      #place(top + left, dx: 0pt, dy: 21pt, text(font: "DejaVu Sans Mono", size: 6.6pt)[p = p->next])
      #place(top + left, dx: 74pt, dy: 16.3pt, box(width: 32pt, align(right, text(size: 7.6pt)[MSHR 0])))
      #for i in range(4) {
        wf-hex(x0 + i * 300 * k, 11pt, 300 * k, 16pt, [Node #(i + 1)], fill-col: mp-pastel-tan, text-size: 7.8pt)
      }

      // (b) Independent loads: four MSHRs overlapped, lines returning 10 cycles apart
      #place(top + left, dx: 0pt, dy: 49pt, text(weight: "bold", size: 8.4pt)[Independent loads])
      #place(top + left, dx: 0pt, dy: 60pt, text(font: "DejaVu Sans Mono", size: 6.6pt)[s += a[idx[i]]])
      #for i in range(4) {
        place(top + left, dx: 74pt, dy: 50.3pt + i * 19pt, box(width: 32pt, align(right, text(size: 7.6pt)[MSHR #i])))
        wf-hex(x0 + i * 10 * k, 45pt + i * 19pt, 300 * k, 16pt, [Line #(i + 1)], fill-col: mp-pastel-blue, text-size: 7.8pt)
      }
      // Completion of the overlapped group and the saving
      #place(top + left, dx: x0 + 330 * k, dy: 42pt, line(end: (0pt, 78pt), stroke: 0.8pt + mp-red))
      #place(top + left, dx: x0 + 330 * k + 5pt, dy: 47pt, box(fill: white, inset: (x: 2pt, y: 1pt), text(size: 7.8pt)[all four lines present at cycle 330]))
      #mp-harrow(x0 + 330 * k, 84pt, x0 + 1200 * k, col: mp-red, head: 4pt)
      #place(top + left, dx: x0 + 330 * k, dy: 88pt, box(width: 870 * k, align(center, text(weight: "bold", fill: mp-red, size: 8.2pt)[870 cycles saved])))
    ]
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Four Serialized Misses Compared with Four Overlapped Misses (300-Cycle DRAM Latency)],
) <fig-mlp-timing>

Figure 3.3 compares the two cases for four misses reaching DRAM. Dependent nodes take 300 cycles each, 1,200 in total. When four independent lines return over one DDR5-6400 sub-channel, the first complete line arrives at cycle 300 and subsequent 2.5 ns (10-cycle) bursts occupy consecutive slots, so all four are present after:

$ 300 + 3 times 10 = 330 "cycles" $

With sixteen misses the comparison becomes 4,800 cycles against 450, a factor of more than ten.

Removing the dependence means changing the data structure. When a working set exceeds the L3 (such as $2^20$ scattered nodes on a desktop with a 32 MiB L3), splitting the nodes into eight separate lists and advancing all eight in the same loop keeps eight misses in flight, giving an ideal overlap bound of roughly 9.8 ms instead of 78.6 ms. Storing the elements in an array does better still, because then the prefetchers can help.#footnote[A freshly built list hides the problem, because an allocator working on a clean heap hands out neighboring nodes one after another and the prefetcher sees a stream. After repeated insertions, deletions, and allocator reuse, nodes scatter across the heap and the same traversal loses its accidental spatial locality.]

=== Conclusions

Do not worry if the tag arithmetic and the MSHR counts seem like a lot to carry around. Nobody tunes a program by counting comparators, and four points are enough to follow the rest of this paper:

1. Memory is paid for by the 64-byte line. Count how many distinct lines a loop touches and how much of each one it uses.
2. Every cache level has a capacity beyond which access times jump. Keep hot data inside the smallest level you can, and remember that SMT siblings and neighboring cores may be sharing it.
3. A cold store that misses under write-allocate reads the line first and writes it back later, so filling a large cold buffer moves roughly twice as many bytes as reading one.
4. Misses that overlap cost a fraction of misses that wait for each other. Arrays and independent indices allow overlap, and pointer chains prevent it.

Every lookup in this section started from a physical address, yet programs hold only virtual ones, and the tables that map one to the other are too large to keep anywhere but in main memory. Done naively, a 4-cycle L1 hit would have to wait for several memory accesses just to learn which address to look up. Virtual memory becomes affordable by combining two ideas we now have, a small associative cache and a hierarchy searched level by level. Recent translations live in a cache of their own, and the table behind it is a tree.
