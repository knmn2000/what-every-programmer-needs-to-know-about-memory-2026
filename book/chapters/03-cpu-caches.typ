#import "../template.typ": (
  ink, heading-blue, rule-black, rule-muted, mp-cpu, mp-cache,
  mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-red,
  mp-block, mp-harrow, mp-varrow, wf-hex,
)

= CPU Caches

With 32 MiB of SRAM on the CPU and 32 GiB of DRAM, only one byte in 1,024 can have a copy in SRAM. Who chooses which bytes to keep?

== Locality and the cache hierarchy

A processor can give its fast SRAM a fixed range of addresses and let software copy data in and out. This arrangement, called a _scratchpad_, works well when the programmer knows which data the next calculation will reuse and how much SRAM the processor has.

A library routine faces a harder problem. It has to run on machines with different amounts of SRAM, and its caller may already occupy much of that space. To borrow the space, the routine may have to save the caller's data in DRAM and copy it back on return.

A general-purpose CPU manages the SRAM as a _cache_. The program uses the same address whether the data is in the cache or in DRAM. On a load, the hardware looks for a copy on the chip. If it finds one, the load _hits_. If the load _misses_, the hardware fetches the data and keeps a copy for later use.

=== What a loop reuses

Consider the instructions and data the CPU needs to sum an array.

```
long sum = 0;
for (size_t i = 0; i < n; i++)
    sum += a[i];
```

The same few instructions run on every iteration. Reusing an address after a short interval is _temporal locality_. The loop reads each element of `a` only once, but each read touches a neighbor of the previous element. This is _spatial locality_.

Keeping the loop instructions in the cache exploits temporal locality. To exploit spatial locality, the cache fetches a whole _cache line_ on a miss. We use 64-byte lines, each starting at a multiple of 64 bytes. One burst from a DRAM subchannel fills one line.

Suppose `a` starts on a line boundary and holds 4-byte integers. Each line contains 16 integers. For now, let the CPU fetch lines only on demand and wait for each load before starting the next. If the first load takes 300 cycles to fetch a line from DRAM, the next 15 hit in the first-level cache in 4 cycles apiece. The mean latency is

$ (300 + 15 times 4) / 16 = 22.5 "cycles per element." $

Change the loop to read every sixteenth integer. It still fetches the same lines, but now each load waits 300 cycles for one integer.

=== Which cores share a cache

Longer wires make a large SRAM array slower to read. A CPU can keep a small, fast cache next to each core and use a larger one to catch its misses. Figure 3.1 shows three levels. The first level has separate instruction and data caches so the loop can fetch instructions and array elements at the same time. We use L1 for the first-level data cache unless we specify otherwise.

#figure(
  align(center)[
    #box(width: 240pt, height: 131pt)[
      #set text(font: "Libertinus Serif", size: 7.6pt, fill: ink)
      #for (x, name) in ((2pt, [Core 0]), (124pt, [Core 1])) {
        place(top + left, dx: x, dy: 1pt, mp-block(112pt, 17pt, mp-cpu, name))
        for (dx, w, label) in ((0pt, 62pt, [L1 instruction]), (68pt, 44pt, [L1 data])) {
          let mid = x + dx + w / 2
          mp-varrow(mid, 32pt, 20pt, both: dx > 0pt, head: 3.4pt)
          place(top + left, dx: x + dx, dy: 32pt, mp-block(w, 21pt, mp-cache, label, sub: [32 KiB], font-size: 7.7pt))
          mp-varrow(mid, 67pt, 55pt, both: dx > 0pt, head: 3.4pt)
        }
        place(top + left, dx: x, dy: 67pt, mp-block(112pt, 21pt, mp-cache, [Private L2], sub: [2 MiB for code and data]))
        mp-varrow(x + 56pt, 90pt, 103pt, head: 3.6pt)
      }
      #place(top + left, dx: 2pt, dy: 103pt, mp-block(234pt, 24pt, mp-cache, [Shared L3], sub: [32 MiB for both cores]))
    ]
  ],
  kind: image,
  placement: auto,
  caption: [Two cores with private L1 and L2 caches and a shared L3.],
) <fig-cache-hierarchy>

A miss in either first-level cache goes to that core's second-level cache, L2. If L2 misses, the core checks the third level, L3, which it shares with other cores. Table 3.1 gives the _load-to-use latency_ at each level, the time from issuing a load until an instruction can use its result. An L2 hit takes about 15 cycles in all, including the L1 lookup.

#figure(
  {
    set text(size: 8.3pt)
    table(
      columns: (1fr, auto, auto, auto, auto),
      inset: (x: 3.6pt, y: 3.2pt),
      align: (left, right, right, right, left),
      table.header(
        [*Level*], [*Capacity*], [*Cycles*], [*Time*], [*Scope*],
      ),
      [L1 data], [32–64 KiB], [4–5], [1–1.3 ns], [Private],
      [L2], [1–3 MiB], [14–17], [3.5–4.3 ns], [Private],
      [L3], [32–96 MiB], [45–80], [11–20 ns], [Shared],
      [DRAM], [16+ GiB], [300], [75 ns], [Shared],
    )
  },
  caption: [Cache capacities and load-to-use latencies at 4 GHz.],
) <tab-cache-levels>

On a CPU with two hardware threads per core, both threads use the same L1 and L2. Their _working sets_, the data each thread needs repeatedly, must fit together. Two threads that each reuse 24 KiB can displace each other's lines from a 32 KiB L1 even if either thread alone would fit.

The L3 capacity on a server data sheet can also mislead. A server advertising 384 MiB of L3 may be adding up twelve separate 32 MiB pools, one per chiplet. A thread shares only the 32 MiB pool on its own chiplet.

== How a cache finds a line

A 32 KiB cache holds 512 lines. Searching all 512 for each load would take hundreds of comparisons. Instead, the cache divides its storage into _sets_. Each address selects one set. Each slot in that set, called a _way_, can hold a line with that set index. With eight ways, the number of sets is

$ (32 "KiB") / (8 times 64 "bytes") = 64. $

=== From address to byte

Number the address bits from zero at the right. Bits 0 through 5 give the _line offset_, the position of the byte within its line. Bits 6 through 11 give the _set index_. The remaining 36 bits of a 48-bit physical address form the _tag_. Each way stores a tag beside its line to identify which of the many possible lines occupies the slot.

For a 4-byte load at physical address $A =$ `0x123456A9C`, these fields have the following values.

$ "offset" &= A mod 64 = 28 \ "set" &= floor(A \/ 64) mod 64 = 42 \ "tag" &= floor(A \/ 4096) = "0x123456" $

#figure(
  align(center)[
    #box(width: 504pt, height: 252pt)[
      #set text(font: "Libertinus Serif", size: 8pt, fill: ink)

      // Address register: tag 47..12, set index 11..6, line offset 5..0
      #for (ax, aw, col, lbl, hi, lo) in (
        (92pt, 214pt, mp-pastel-tan, [Tag = 0x123456], [47], [12]),
        (306pt, 78pt, mp-pastel-green, [Set index = 42], [11], [6]),
        (384pt, 78pt, mp-pastel-blue, [Offset = 28], [5], [0]),
      ) {
        place(top + left, dx: ax, dy: 12pt, rect(width: aw, height: 18pt, fill: col, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 8.2pt, lbl))))
        place(top + left, dx: ax + 3pt, dy: 2pt, text(size: 7.2pt, hi))
        place(top + left, dx: ax, dy: 2pt, box(width: aw - 3pt, align(right, text(size: 7.2pt, lo))))
      }
      #place(top + left, dx: 4pt, dy: 16.5pt, text(weight: "bold", size: 8.2pt)[Physical address])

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
      #place(top + left, dx: 24pt, dy: 66pt, rect(width: 22pt, height: 70pt, fill: mp-pastel-green, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, rotate(-90deg, reflow: true, text(weight: "bold", size: 8pt)[Set decoder]))))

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
      #place(top + left, dx: 70pt, dy: 206pt, rect(width: 362pt, height: 18pt, fill: mp-pastel-tan, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 8.2pt)[Select the line with the matching tag])))
      #mp-harrow(432pt, 215pt, 452pt, both: false, head: 3.8pt)
      #place(top + left, dx: 452pt, dy: 201pt, rect(width: 48pt, height: 28pt, fill: mp-pastel-blue, stroke: 0.7pt + rule-black, inset: 0pt, align(center + horizon)[#set par(leading: 0.3em); #text(weight: "bold", size: 7.8pt)[Select\ bytes]]))
      #place(top + left, dx: 423pt, dy: 30pt, line(end: (0pt, 16pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 423pt, dy: 46pt, line(end: (63pt, 0pt), stroke: 0.75pt + rule-black))
      #mp-varrow(486pt, 46pt, 201pt, both: false, head: 3.8pt)
      #mp-varrow(476pt, 229pt, 241pt, both: false, head: 3.8pt)
      #place(top + left, dx: 446pt, dy: 243pt, box(width: 58pt, align(center, text(size: 7.8pt)[4 bytes to core])))
      #mp-harrow(70pt, 215pt, 52pt, both: false, head: 3.8pt)
      #place(top + left, dx: 0pt, dy: 206pt, box(width: 50pt, align(right)[#set par(leading: 0.3em, justify: false); #text(size: 7.8pt)[Miss\ Check L2]]))
    ]
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [A 4-byte load from 0x123456A9C hits in way 1 of set 42 in a 32 KiB, 8-way L1 cache.],
) <fig-set-assoc>

In Figure 3.2 the cache reads all eight tags in set 42 at once. Way 1 holds a valid line with tag `0x123456`. The load takes bytes 28 through 31 of that line. If no valid tag matches, the cache requests the line from L2.

=== Why the number of ways matters

Keep the capacity at 32 KiB and reduce the number of ways to one. Each line now has a single possible slot in one of 512 sets. This _direct-mapped_ cache needs just one comparison. Loading a second line that maps to the same slot forces the first one out, or _evicts_ it. Alternating between those two lines misses on every access even if the other 511 slots stand empty.

A _fully associative_ cache has one set of 512 ways. Any line can occupy any slot, at the cost of comparing all 512 tags on a parallel lookup. The eight-way _set-associative_ cache in Figure 3.2 lets eight lines with the same index coexist for eight comparisons.

=== A column of a matrix

Consider a matrix of 512 rows and 512 columns of 8-byte doubles. The rows lie one after another in memory. Reading down a column advances $512 times 8 = 4096$ bytes at a time. That is 64 lines, exactly the number of sets in our L1. Every access selects the same set.

Read just the first nine rows of that column and repeat in the same order. The first eight lines fill the set. To admit the ninth, the cache must evict one of them. Under _least recently used_ (LRU) replacement it evicts the first. When the loop returns to the first line, LRU evicts the second. Every load misses, although the nine lines occupy just 576 bytes.

Now pad each row to 520 doubles. The distance between successive loads, the _stride_, grows by one line to 4,160 bytes. The change in set index per row is

$ 64 mod 64 = 0 quad "versus" quad 65 mod 64 = 1. $

The first trip down the whole column still fetches 512 lines. With padding, each set receives eight of them. If nothing else competes for the cache, all 512 loads hit on a second trip down the column. A neighboring column can reuse the lines too.

Hardware often approximates LRU, so the exact sequence of evictions varies. Many caches also protect frequently used data by evicting lines from a long scan before those the program keeps reusing.

== Writes, evictions, and misses

A store to a cached line can change the value in L1 while L2 still holds an older copy. How soon must the new value reach L2?

=== Writing back a dirty line

A _write-through_ cache sends each store to the next level. A _write-back_ cache updates its own copy and sets a _dirty_ bit to record that the next level needs the new data. A million 8-byte stores to one resident counter would send 8 MB through a write-through cache if it forwarded each store separately. A write-back cache can send one 64-byte line when it evicts the counter.

The cache can discard a clean line. To evict a dirty one it first puts the line in a write-back buffer, which lets the incoming line take its place. When that buffer fills, new misses may have to wait. Even a read-only pass can stall on writes if its loads displace dirty lines from an earlier pass.

=== Why a store can cause a read

Suppose a program stores 8 bytes into a line that the core lacks. A _write-allocate_ cache brings the line in on a store miss. The core needs the other 56 bytes and permission to change the line. An _ownership request_ obtains both and invalidates other cores' copies. If the core already has a read-only copy, it needs only permission.

Suppose `memcpy` copies 64 MiB between two buffers, both initially absent from the caches. If it uses ordinary stores, write allocation can cost three transfers per line. The CPU reads the source, reads the destination for ownership, then writes back the dirty destination. At 60 GB/s of combined read and write bandwidth, that traffic takes

$ (3 times 64 "MiB") / (60 "GB/s") approx 3.36 "ms." $

The copy overwrites every byte it just read from the destination. For large, aligned writes, _non-temporal stores_ can collect a full line in a buffer and send it to memory without fetching the old contents. Two transfers per line take about 2.24 ms at the same bandwidth. If the program reads the result soon afterward, ordinary stores have the advantage of leaving it in cache.

=== Which lines can stay in cache

An _inclusive_ L3 must reserve room for every line in the private caches. Sixteen cores with 2 MiB of L2 each could fill a 32 MiB L3 with copies alone. A _non-inclusive_ L3 lets a line reside in L2, L3, or both. A load that misses in L3 may still find the line in another core's cache.

=== Three causes of misses

Start with one core and an empty cache that fetches lines on demand. The first access to each line causes a _compulsory miss_. An aligned array of 1,024 records spans 512 lines at 32 bytes per record and 256 lines at 16 bytes. Shrinking the records halves the initial fills for a full scan. A loop that samples ten scattered records may still fetch ten lines in either layout.

For a later miss, ask whether a fully associative LRU cache of the same capacity would also miss. If so, the program has touched enough other lines since the last use to displace this one. Such _capacity misses_ call for a smaller working set. A loop can often finish all its work on one block of an array before moving to the next.

If the fully associative LRU cache would hit, the miss is a _conflict miss_. The nine lines from the matrix fit in the cache but compete for the same eight slots. Changing their spacing removes the conflict without reducing the working set.

=== Measuring the capacity steps

Put one pointer in each line of a buffer and link the lines into a single cycle in random order. Follow the pointers once to warm the cache, then time a second traversal. Each load supplies the address of the next, so the time per link measures latency.

As the buffer grows, the time per link rises in steps. Expect 4 or 5 cycles while the lines fit in L1, about 15 in L2, 45 to 80 in L3, and close to 300 in DRAM. Conflicts can start before the buffer reaches a cache's full capacity. Address translation can add steps of its own.

== Prefetching and overlapping misses

The loads in the array sum can start before the preceding loads finish. Even while the core waits for `a[i]`, it knows where to find `a[i+1]`.

=== How many misses can overlap?

An _out-of-order_ core executes operations as their inputs become available. A _reorder buffer_ tracks those operations so the core can commit their results in program order. With room for about 500 operations and four new entries per cycle, an empty buffer fills in about 125 cycles if a miss blocks the oldest entry. That gives the core time to start other loads during a 300-cycle wait.

Each distinct line on its way to L1 occupies a _miss slot_. The slot records the line address and which loads await it. Two loads of different integers on that line can share a slot. A core may have one or two dozen L1 miss slots. When they fill, a miss on another line has to wait.

By Little's Law, the average number of requests in progress equals the completion rate times the average time per request. At 75 ns per 64-byte line, one outstanding request delivers 0.85 GB/s. Sixteen deliver up to 13.7 GB/s. To sustain 60 GB/s, the memory system needs an average of

$ (60 "GB/s" times 75 "ns") / (64 "bytes per line") approx 70 "lines." $

That many requests exceed one core's L1 miss slots. Deeper queues in L2, prefetch requests and loads from other cores can keep more lines in flight.

=== Predicting the next line

A _prefetcher_ requests a line before the program asks for it. A sequential prefetcher sees the array sum reading successive lines and starts fetching the next ones. A stride prefetcher can learn that one load instruction reads the same field in every 192-byte record and request every third line.

If a loop consumes a line every 12 cycles and a fill takes 300 cycles, the prefetcher must run $300 \/ 12 = 25$ lines ahead to hide the wait. A late request hides only part of it. A wrong guess uses bandwidth and can evict a useful line.

Many prefetchers that work with physical addresses stop at a 4 KiB page boundary. The next page in the program may lie elsewhere in physical memory. A sequential scan gives the prefetcher 64 lines per page to work with. A stride of 4 KiB gives it one.

=== Why a pointer chain takes longer

With random indices, a loop that sums `a[idx[i]]` gives a stride prefetcher little to predict. Once the core has the indices, it can still issue several loads together. In a scattered linked list, the next address lies inside the node still on its way from memory.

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

      // (a) Dependent chain: one miss slot busy
      #place(top + left, dx: 0pt, dy: 10pt, text(weight: "bold", size: 8.4pt)[Dependent chain])
      #place(top + left, dx: 0pt, dy: 21pt, text(font: "DejaVu Sans Mono", size: 6.6pt)[`p = p->next`])
      #place(top + left, dx: 72pt, dy: 16.3pt, box(width: 35pt, align(right, text(size: 7.1pt)[Miss slot 0])))
      #for i in range(4) {
        wf-hex(x0 + i * 300 * k, 11pt, 300 * k, 16pt, [Node #(i + 1)], fill-col: mp-pastel-tan, text-size: 7.8pt)
      }

      // (b) Independent loads: four miss slots in use, lines returning 10 cycles apart
      #place(top + left, dx: 0pt, dy: 49pt, text(weight: "bold", size: 8.4pt)[Independent loads])
      #place(top + left, dx: 0pt, dy: 60pt, text(font: "DejaVu Sans Mono", size: 6.6pt)[`s += a[idx[i]]`])
      #for i in range(4) {
        place(top + left, dx: 72pt, dy: 50.3pt + i * 19pt, box(width: 35pt, align(right, text(size: 7.1pt)[Miss slot #i])))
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
  caption: [Four loads that miss in every cache. Each takes 300 cycles. The independent loads start 10 cycles apart.],
) <fig-overlapping-misses>

In Figure 3.3 four dependent misses take $4 times 300 = "1,200"$ cycles. Four independent loads issued 10 cycles apart finish in $300 + 3 times 10 = 330$ cycles. Each load still takes 300 cycles.

A program that searches several lists can advance one node in each before returning to the first. For $2^20$ scattered nodes at 75 ns apiece, the wait along one chain totals 78.6 ms. With eight equal, independent chains and perfect overlap, it falls to 9.8 ms.

=== Estimating the cost of a loop

1. Count the distinct 64-byte lines the loop touches and the bytes it uses in each.
2. Compare the working set with the cache capacity available to the thread after sharing.
3. For cold stores, count ownership reads as well as dirty write-backs.
4. Trace which loads supply addresses for later loads. Independent misses can overlap.

The cache lookup in Figure 3.2 started with a physical address. A program supplies a virtual address. How can the CPU translate every address without delaying a four-cycle L1 hit?
