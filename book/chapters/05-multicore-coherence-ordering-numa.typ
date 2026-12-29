#import "../template.typ": (
  ink, ink-muted, heading-blue, rule-black, rule-mid, rule-muted,
  mp-cpu, mp-cache, mp-ctrl, mp-ctrl-dark, mp-ram, mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-red,
  mp-block, mp-harrow, mp-varrow, mp-head, ckt-dot,
)

= Multicore Coherence, Memory Ordering, and NUMA

Two cores each hold a copy of the same cache line, and in it a counter that reads 7. Core 0 stores an 8. If nothing else happened, Core 1 could keep reading 7 from its own L1d for as long as the line stayed resident, and no instruction it executed would show that anything was wrong. Mainstream processors rule this out in hardware. Once a core owns a private line, repeated stores need no further coherence messages; coherence becomes expensive when several cores keep writing the same lines, which is one reason why adding threads can make a program slower.

== Keeping Caches Coherent Across Cores

The hardware enforces one rule for every line. At any moment, either one core's private cache may write the line while no other core holds a valid private copy, or any number of cores may read it and none may write. A core that wants to write must obtain permission first, and obtaining it removes every other core's private copy. Caches that follow this rule are called _coherent_. All cores then agree on the order in which values were written to any single location, even if some learn of a write a little later than others.

=== Four States for Every Line

The permission is stored beside the tag, as a state that extends the valid and dirty bits we already know. The most widely taught protocol has four of them, whose initials give it the name _MESI_. A _Modified_ line is the only valid private copy and is newer than the next coherent level of memory. An _Exclusive_ line is also the only valid private copy, and still matches that level. A _Shared_ line may have copies in other private caches, and none of them may be written. An _Invalid_ slot holds nothing usable.

#figure(
  align(center)[
    #box(width: 240pt, height: 196pt)[
      #set text(font: "Libertinus Serif", size: 7.2pt, fill: ink)
      #set par(leading: 0.32em, justify: false)
      #let loc = heading-blue
      #let rem = mp-red
      #let bw = 52pt
      #let bh = 31pt
      #let by = 38pt // top of the M, S, E row
      #let iy = 142pt // top of the Invalid bar
      #let cm = 38pt
      #let cs = 120pt
      #let ce = 202pt
      #let dash = (paint: rem, thickness: 0.9pt, dash: (3pt, 2pt))
      #let lbl(x, y, w, a, col, body) = place(top + left, dx: x, dy: y, box(width: w, align(a, text(size: 7pt, fill: col, body))))

      // States
      #place(top + left, dx: cm - bw / 2, dy: by, mp-block(bw, bh, mp-cpu, [Modified\ (M)], sub: [only copy, dirty], font-size: 7.6pt))
      #place(top + left, dx: cs - bw / 2, dy: by, mp-block(bw, bh, mp-pastel-blue, [Shared\ (S)], sub: [read only], font-size: 7.6pt))
      #place(top + left, dx: ce - bw / 2, dy: by, mp-block(bw, bh, mp-pastel-green, [Exclusive\ (E)], sub: [only copy, clean], font-size: 7.6pt))
      #place(top + left, dx: cm - bw / 2, dy: iy, mp-block(ce - cm + bw, 25pt, rgb("#e5e7eb"), [Invalid (I)], sub: [no usable copy in this cache], font-size: 7.6pt))

      // E -> M over the top: silent local write
      #place(top + left, dx: ce, dy: 17pt, line(end: (0pt, by - 17pt), stroke: 0.9pt + loc))
      #place(top + left, dx: cm, dy: 17pt, line(end: (ce - cm, 0pt), stroke: 0.9pt + loc))
      #mp-varrow(cm, 17pt, by, both: false, col: loc, stroke-w: 0.9pt)
      #lbl(cm, 5.5pt, ce - cm, center, loc)[write (silent, no message)]

      // S -> M upgrade, M -> S remote read
      #mp-harrow(cs - bw / 2, by + 9pt, cm + bw / 2 + 2pt, both: false, col: loc, stroke-w: 0.9pt)
      #lbl(cm + bw / 2 - 4pt, by - 11pt, cs - cm - bw + 8pt, center, loc)[write\ (upgrade)]
      #place(top + left, dx: cm + bw / 2 + 2pt, dy: by + 22pt, line(end: (cs - cm - bw - 5pt, 0pt), stroke: dash))
      #mp-head(cs - bw / 2, by + 22pt, "right", col: rem)
      #lbl(cm + bw / 2 - 4pt, by + 25pt, cs - cm - bw + 8pt, center, rem)[remote\ read]

      // E -> S remote read
      #place(top + left, dx: cs + bw / 2 + 5pt, dy: by + 22pt, line(end: (ce - cs - bw - 5pt, 0pt), stroke: dash))
      #mp-head(cs + bw / 2 + 2pt, by + 22pt, "left", col: rem)
      #lbl(cs + bw / 2 - 4pt, by + 25pt, ce - cs - bw + 8pt, center, rem)[remote\ read]

      // I -> {M, S, E} local requests (left arrow), {M, S, E} -> I remote invalidation (right arrow)
      #for (c, body, rbody) in (
        (cm, [write\ (RFO)], [remote\ RFO]),
        (cs, [read,\ others\ hold it], [remote\ RFO or\ upgrade]),
        (ce, [read,\ no other\ holder], [remote\ RFO]),
      ) {
        mp-varrow(c - 11pt, iy, by + bh + 2pt, both: false, col: loc, stroke-w: 0.9pt)
        lbl(c - 43pt, 96pt, 27pt, right, loc, body)
        place(top + left, dx: c + 11pt, dy: by + bh + 2pt, line(end: (0pt, iy - by - bh - 5pt), stroke: dash))
        mp-head(c + 11pt, iy, "down", col: rem)
        lbl(c + 14pt, 96pt, 28pt, left, rem, rbody)
      }

      // Legend
      #mp-harrow(12pt, 187pt, 34pt, both: false, col: loc, stroke-w: 0.9pt)
      #lbl(38pt, 183.5pt, 90pt, left, ink)[request by this core]
      #place(top + left, dx: 122pt, dy: 187pt, line(end: (19pt, 0pt), stroke: dash))
      #mp-head(144pt, 187pt, "right", col: rem)
      #lbl(148pt, 183.5pt, 92pt, left, ink)[snoop from another core]
    ]
  ],
  kind: image,
  caption: [MESI States of One Line in One Cache],
) <fig-mesi>

Figure 5.1 draws the transitions. Eviction also takes any valid state to Invalid; a Modified line must first supply its dirty data. Starting again from a cold line holding our familiar physical address `0x123456A9C`, Core 0 loads from it first, and because no other core holds a private copy, it arrives Exclusive. Core 0 then stores to it. Nobody else needs to be told, so the line becomes Modified without a message leaving the core. Without Exclusive, even a private line first fetched for reading would need an upgrade request on its first store; once in Modified, subsequent stores by the same core are already silent.

Core 1 now loads the same address. The lower level is stale, so the request has to reach Core 0, which supplies the line and keeps a copy, and both caches end up Shared. When Core 1 then stores to its copy, it has the right bytes already and lacks only the permission. It sends an _upgrade_ request, Core 0 marks its copy Invalid and acknowledges, and Core 1 moves to Modified with no data transferred. Had Core 1 held nothing, a read for ownership would have fetched the contents and the permission together.#footnote[The four letters describe a line at rest. While messages are in flight, cache controllers use many more transient states, such as "was Shared, still waiting for acknowledgments".]

=== Owned and Forward

Plain MESI has a wasteful step in this story. Shared copies are supposed to match the next coherent level (whether a shared L3 or DRAM), so when Core 0 handed over its Modified line, the line also had to be written back there. If two cores take turns updating and reading, every turn adds a write-back whose contents are about to be replaced. _MOESI_, the protocol AMD documents for its processors, adds an _Owned_ state. Core 0 moves from Modified to Owned, Core 1 receives a Shared copy, and the lower level stays stale. The owner still owes the write-back when it evicts the line, and it must regain exclusive permission before it writes again.

Intel's QuickPath _MESIF_ protocol handles a different case. When several caches hold a clean line, one designated clean supplier (the _Forward_ copy) can answer the next reader. The line then comes from a nearby cache instead of DRAM, and the other holders stay silent. Because a Forward line is clean, the state saves memory reads and does nothing for write-backs. A large shared L3 helps with those, since a dirty line can be written there and go no farther.

=== Finding the Other Copies

On a chip with few cores, a request can be broadcast. Every cache _snoops_ on every miss and checks its own tags. In a simple broadcast model on a 64-core chip, every miss triggers 63 remote tag lookups, nearly all of them wasted.

Large processors keep a record instead, and this is the directory that sits beside a non-inclusive L3. For each line held in some private cache, it stores a state and the set of cores that might have a copy, so that an invalidation goes to those cores alone. Spending one bit per core on a 64-core chip would add:

$ (64 "bits") / (64 times 8 "bits") = 12.5% $

to the size of every tracked line, so larger designs often record groups of cores. A _snoop filter_ is a relative of the directory that only has to rule out caches that cannot hold the line. Either structure may err on the safe side. A private cache can drop a clean line without telling anyone, and an invalidation will then occasionally visit a core that no longer has it. On some processors, evicting a directory entry invalidates the private copies it was tracking, the same side effect we saw with inclusive caches.

=== Coherence Misses and Their Cost

When Core 0 next loads from its line, it misses. The line was not evicted for lack of space. Core 1 took it away. This is the fourth kind of miss, a _coherence miss_, and a larger or more associative cache does nothing to prevent it.

It is also slower than an ordinary L3 hit. In a directory-based design, the request travels to the L3 slice responsible for the address, learns from the directory that Core 1 has the line Modified, and is forwarded to Core 1, which sends the data. On one die, such a handoff takes an illustrative 80 to 280 cycles, against 45 to 80 for an L3 hit. Between chiplets or sockets, the messages have farther to go, and the handoff can cost more than a DRAM access.

That is still cheap beside a TLB shootdown, for which we charged every interrupted core 2,000 cycles. An invalidation goes only to caches that may hold the line, and no core stops running its program to answer it, so the hardware can afford to send one for an ordinary store.

== True Sharing, False Sharing, and Atomic Contention

Suppose two threads each count their own events. The counters are unrelated, neither thread reads the other's, and the program is correct. It can still run many times slower than it should, depending on where eight bytes were placed.

=== Two Counters on One Line

Declare the counters side by side, as in the `packed` structure below, and start it on a line boundary. Both then fall on one line, as in the upper half of Figure 5.2. Coherence state is kept per line, so the hardware cannot tell that the threads use different bytes. When Core 0 increments `counter_a`, it needs the line Modified, and Core 1 loses its copy. When Core 1 increments `counter_b`, it takes the line back. Unrelated stores to different offsets repeatedly transfer exclusive ownership of the same line between the two cores. This is _false sharing_.#footnote[In a small test, an optimizing compiler may keep each count in a register and store it once at the end, which hides the effect. Programs that perform other work between updates generally have to write the value back to memory.]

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
      #place(top + left, dx: 0pt, dy: 0pt, text(size: 8pt, style: "italic")[Packed: one line, two writers])
      #place(top + left, dx: 4pt, dy: 14pt, mp-block(80pt, 25pt, mp-cpu, [Core 0], sub: [increments a], font-size: 8pt))
      #place(top + left, dx: 156pt, dy: 14pt, mp-block(80pt, 25pt, mp-cpu, [Core 1], sub: [increments b], font-size: 8pt))
      #mp-harrow(87pt, 21pt, 154pt, both: false, col: mp-red, stroke-w: 0.9pt)
      #mp-harrow(156pt, 33pt, 88pt, both: false, col: mp-red, stroke-w: 0.9pt)
      #place(top + left, dx: 84pt, dy: 11pt, box(width: 72pt, align(center, text(size: 7pt, fill: mp-red)[RFO, RFO, RFO])))
      #place(top + left, dx: 84pt, dy: 36pt, box(width: 72pt, align(center, text(size: 7pt, fill: mp-red)[ownership bounces])))
      #cells(lx, 67pt, 8, cw, ("0": (mp-pastel-tan, [a]), "1": (mp-pastel-blue, [b])))
      #place(top + left, dx: lx, dy: 67pt, rect(width: 8 * cw, height: 17pt, stroke: 1.1pt + mp-red))
      #mp-varrow(lx + cw / 2, 41pt, 67pt, both: false)
      #place(top + left, dx: 196pt, dy: 41pt, line(end: (0pt, 14pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: lx + 1.5 * cw, dy: 55pt, line(end: (196pt - lx - 1.5 * cw, 0pt), stroke: 0.8pt + rule-black))
      #mp-varrow(lx + 1.5 * cw, 55pt, 67pt, both: false)
      #for (i, t) in ((0, [0]), (1, [8]), (2, [16]), (8, [64])) {
        place(top + left, dx: lx + i * cw - 10pt, dy: 87pt, box(width: 20pt, align(center, text(size: 6.8pt, t))))
      }
      #place(top + left, dx: lx + 3 * cw, dy: 87pt, box(width: 4 * cw, align(center, text(size: 6.8pt)[byte offset in one 64 B line])))

      #place(top + left, dx: 0pt, dy: 105pt, line(length: 240pt, stroke: (paint: rule-muted, thickness: 0.5pt, dash: "dashed")))

      // (b) padded
      #place(top + left, dx: 0pt, dy: 112pt, text(size: 8pt, style: "italic")[Padded: two lines, one writer each])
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
      #place(top + left, dx: 110pt, dy: 192pt, box(width: 20pt, align(center, text(size: 6.8pt)[64])))
      #place(top + left, dx: 218pt, dy: 192pt, box(width: 22pt, align(right, text(size: 6.8pt)[128])))
      #place(top + left, dx: 0pt, dy: 205pt, box(width: 240pt, align(center, text(size: 7pt)[blank cells are padding or unrelated bytes])))
    ]
  ],
  kind: image,
  caption: [False Sharing of a 64-Byte Line and Its Remedy],
) <fig-false-sharing>

The `padded` structure gives each counter a line of its own. Each line settles into the Modified state in one L1d, and an increment costs a few cycles again. The structure grows from 16 bytes to 128, and code that later sums many padded counters fetches one line per value, so padding is best kept for the few variables under contention.#footnote[Sixty-four bytes is sometimes too little. Some Intel prefetchers fetch lines in aligned 128-byte pairs even though coherence still operates on individual 64-byte lines, and Apple M-series cores pair 64-byte L1 lines with 128-byte L2 lines. Some concurrency libraries therefore choose 128-byte spacing conservatively.]

One writer is enough to cause trouble. A configuration flag that every thread reads and nobody changes sits Shared in every cache and is as fast as private data. Put a busy statistics counter beside it, and a subsequent update invalidates any copies the readers have fetched again. The readers then pay coherence misses for a value that has not changed. Fields that are written often belong on different lines from fields that are mostly read.

=== Sharing the Same Counter

When both threads increment the same counter, no layout can help, because they compete for the value itself. This is _true sharing_, and the remedy is to share less often. Each thread can count in a variable of its own and add its subtotal to the shared one after every 1,000 events, which cuts atomic updates to the shared variable by a factor of 1,000 and reduces ownership transfers correspondingly. A reader sees a slightly outdated total, which most statistics tolerate.

=== What Atomic Instructions Cost

At the hardware level, an increment is a load, an add, and a store. Two cores that interleave those instructions can both load 7 and both store 8, and one event is lost; in C or C++, a concurrent non-atomic write is a data race with undefined behavior even before hardware interleaving enters the picture. Coherence does not prevent lost updates either, because each individual load and store is legal on its own. An _atomic read-modify-write_ instruction makes the three steps indivisible. On x86-64, `LOCK XADD` obtains the line with write permission and holds on to it until the sum is stored, and any other core asking for the line waits those few cycles.#footnote[An atomic operand spanning two cache lines cannot be handled by holding a single line. Such a _split lock_ on x86-64 can require a bus lock, disrupting memory traffic on other cores, and Linux can also trap such operations. Naturally aligned scalar operands no larger than a cache line never straddle a boundary.]

ARM64 originally offered a pair of instructions instead, known as _load-linked/store-conditional_ (LL/SC). The load records a reservation whose granularity depends on the implementation, and the store succeeds only while that reservation remains valid; interrupts, cache evictions, or unrelated traffic on the same granule can clear it even without another writer. On failure the thread retries. The later Large System Extensions (LSE) added single instructions such as `LDADD` and `CAS`, and an implementation may carry them out at the shared cache, without moving the line to the core that asked. RISC-V's A extension supplies both load-reserved/store-conditional (LR/SC) and atomic memory operations (AMOs), while a single-instruction compare-and-swap requires the Zacas extension.

On a line that is already Modified in the core's own L1d, an atomic add takes an illustrative 20 cycles, or 5 ns. Now let 32 cores on one die increment the same counter without pause, and assume 240 cycles (60 ns) elapse between successive completed increments, including the ownership transfer. Only one L1d at a time can hold the line Modified, so the increments happen one after another:

$ "1 core:" quad 1 / (5 "ns") &= "200 million/s" \ "32 cores:" quad 1 / (60 "ns") &approx "16.7 million/s" $

The second figure is the total for all 32 cores, a twelfth of what one core manages alone. With a line for each core's counter, the same cores could reach 6.4 billion increments per second. Letting a core finish several updates per turn, as some processors do, raises the total, which still stops growing as cores are added.

A _compare-and-swap_ (CAS) loop does worse under contention. The thread loads the old value, computes a new one, and asks the hardware to store it only if the current value equals the expected value (so an intervening change that later restores the old value can escape detection). If another core changed the location first, the CAS fails, and the thread must retry, often after already paying to fetch the line or contend for ownership, depending on the implementation. An atomic add succeeds every time it executes, so prefer it wherever either would do. A contested lock word is updated by these same instructions and bounces in the same way.

== Store Buffers and Hardware Memory Ordering

Coherence makes its promise about one location at a time. It does not say in what order another core sees writes to two different locations, and programs that communicate through memory depend on that order.

=== Why Stores Wait in a Buffer

A store that needs an RFO or an upgrade must wait for other caches to acknowledge. If the whole core waited with it, a 240-cycle handoff would cost a four-wide core 960 potential instruction slots, all for a result the core itself does not need. Finished stores therefore go into a _store buffer_, a private queue of several dozen entries, and the core moves on. Each entry drains into the L1d once its line has arrived with write permission.

The L1d now lags behind the program. Code that stores 1 to `x` and loads `x` in the next instruction must get 1, so every load searches the store buffer as well as the L1d and takes the newest matching buffered bytes when forwarding applies. This is _store forwarding_, and it keeps a thread's view of its own work consistent. No other core can see into the buffer.

The receiving side may take a similar shortcut. In a common teaching model, a hypothetical core that is told to invalidate a line places the request in an _invalidation queue_, acknowledges it at once, and applies it to the L1d a little later. Until then, its own loads can still hit the outdated line. Architecture manuals leave such queues to the designers and specify only which results a program may observe.

=== Two Stale Zeros

In Figure 5.3, two relaxed atomic variables `x` and `y` (or machine-level memory locations) start at 0 on two different lines, and both cores hold both lines Shared. Core 0 stores 1 to `x` and then loads `y` into `r0`, while Core 1 stores 1 to `y` and then loads `x` into `r1`.

#figure(
  align(center)[
    #box(width: 240pt, height: 236pt)[
      #set text(font: "Libertinus Serif", size: 7.2pt, fill: ink)
      #set par(leading: 0.32em, justify: false)
      #let dash = (paint: mp-red, thickness: 0.85pt, dash: (3pt, 2pt))
      #for (x, core, st, ld, sb, inv, left-cell, right-cell) in (
        (0pt, [Core 0], [x = 1], [r0 = y], [x = 1], [inv. y], [x = 0], [y = 0]),
        (128pt, [Core 1], [y = 1], [r1 = x], [y = 1], [inv. x], [y = 0], [x = 0]),
      ) {
        // Program on the core
        place(top + left, dx: x, dy: 0pt, mp-block(110pt, 14pt, mp-cpu, core, font-size: 8pt, shadow: false))
        place(top + left, dx: x, dy: 14pt, rect(width: 55pt, height: 17pt, fill: mp-pastel-tan, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon)[#text(font: "DejaVu Sans Mono", size: 6.6pt, st)]))
        place(top + left, dx: x + 55pt, dy: 14pt, rect(width: 55pt, height: 17pt, fill: mp-pastel-tan, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon)[#text(font: "DejaVu Sans Mono", size: 6.6pt, ld)]))

        // Step 1: the store enters the buffer
        mp-varrow(x + 27pt, 31pt, 52pt, both: false)
        place(top + left, dx: x + 31pt, dy: 37pt, text(size: 7.2pt)[1])
        for r in range(3) {
          place(top + left, dx: x + 4pt, dy: 52pt + r * 11pt, rect(width: 46pt, height: 11pt, fill: if r == 2 { mp-cache } else { white }, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, if r == 2 { text(font: "DejaVu Sans Mono", size: 6.6pt, sb) } else { [] })))
        }
        place(top + left, dx: x + 4pt, dy: 88pt, box(width: 46pt, align(center, text(size: 7pt, weight: "bold")[Store Buffer])))

        // Step 2: the load reads the old copy
        mp-varrow(x + 82pt, 124pt, 31pt, both: false, col: heading-blue, stroke-w: 0.9pt)
        place(top + left, dx: x + 86pt, dy: 63pt, text(size: 7.2pt, fill: heading-blue)[2\ reads\ 0])

        // Step 3: the buffer drains later
        place(top + left, dx: x + 27pt, dy: 98pt, line(end: (0pt, 23pt), stroke: dash))
        mp-head(x + 27pt, 124pt, "down", col: mp-red)
        place(top + left, dx: x + 31pt, dy: 105pt, text(size: 7.2pt, fill: mp-red)[3 later])

        // L1d with both lines still Shared (ordered to match each core's store/load columns)
        place(top + left, dx: x, dy: 124pt, rect(width: 110pt, height: 13pt, fill: mp-cache, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, text(weight: "bold", size: 7.6pt)[L1d])))
        place(top + left, dx: x, dy: 137pt, rect(width: 55pt, height: 15pt, fill: mp-pastel-blue, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon)[#text(font: "DejaVu Sans Mono", size: 6.6pt, left-cell) #h(1pt) (S)]))
        place(top + left, dx: x + 55pt, dy: 137pt, rect(width: 55pt, height: 15pt, fill: mp-pastel-blue, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon)[#text(font: "DejaVu Sans Mono", size: 6.6pt, right-cell) #h(1pt) (S)]))

        // Invalidation queue between the interconnect and the L1d
        place(top + left, dx: x + 82pt, dy: 155pt, line(end: (0pt, 13pt), stroke: dash))
        mp-head(x + 82pt, 152pt, "up", col: mp-red)
        for r in range(2) {
          place(top + left, dx: x + 59pt, dy: 168pt + r * 11pt, rect(width: 46pt, height: 11pt, fill: if r == 0 { mp-pastel-green } else { white }, stroke: 0.55pt + rule-black, inset: 0pt, align(center + horizon, if r == 0 { text(size: 7pt, inv) } else { [] })))
        }
        place(top + left, dx: x + 6pt, dy: 172pt, box(width: 49pt, align(right, text(size: 7pt, weight: "bold")[Invalidation\ Queue])))
        place(top + left, dx: x + 82pt, dy: 193pt, line(end: (0pt, 14pt), stroke: dash))
        mp-head(x + 82pt, 190pt, "up", col: mp-red)
      }
      #place(top + left, dx: 0pt, dy: 207pt, mp-block(238pt, 22pt, mp-ctrl-dark, [Coherent Interconnect and Directory], text-color: white, font-size: 8pt))
    ]
  ],
  kind: image,
  caption: [Store Buffers Letting Both Loads Read 0],
) <fig-store-buffer>

Interleave the four operations one at a time in any order that respects each program. Whichever load comes last runs after both stores, so at least one of the results has to be 1. Yet x86-64 permits both loads to finish with 0, and repeated runs can expose that outcome. Store buffering alone produces it: each store waits in its buffer for permission while each load hits in its own L1d, and both loads finish before either store is visible to the other core. In the teaching model, an invalidation still waiting in a queue would hold the same window open a little longer.

Coherence was never violated. Every core agrees that `x` went from 0 to 1, and likewise `y`. What broke is the assumption that a core's store to one location is visible before its next load from another. Dekker's algorithm, a classic way to build a lock from ordinary loads and stores, relies on that assumption. Each thread raises its own flag and then checks the other's. With both stores still buffered, both threads enter the critical section.

=== What Each Architecture Allows

x86-64 permits this one reordering and no other among ordinary loads and stores to normal cached memory. Under its model, _Total Store Order_ (TSO), stores become visible in program order and loads appear to execute in program order, but a load may complete before an older store to a different address. ARM64 and RISC-V are weaker. When two ordinary accesses go to different addresses and neither depends on the other, both architectures allow other cores to observe them in either order.#footnote[RISC-V also defines an optional extension, Ztso, whose default ordering is TSO. Its base model is called RVWMO.]

The difference shows up when one thread hands data to another through a flag. Assume `ready` is a C11 `atomic_int` initialized to zero (`<stdatomic.h>`), and the producer publishes the message once:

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

Replace the atomic operations with plain accesses, and the program has a C data race with undefined behavior. Even setting language rules aside, on ARM64 the flag may become visible before the message or the consumer may load the message before checking the flag, while on any architecture (including x86-64) an optimizing compiler may rearrange plain accesses or hoist the flag read out of the loop.

=== Acquire, Release, and Full Fences

C11, C++, and Rust let the program state which order it needs, and the compiler emits whatever the target requires. A _release_ store cannot become visible before the accesses that precede it in the program. An _acquire_ load orders subsequent memory accesses after it. If the acquire load reads the value written by the release store, the consumer also sees everything the producer wrote before that store.

On x86-64, both compile to an ordinary `MOV`, because TSO already provides the order and only the compiler has to be restrained. ARM64 has dedicated instructions, `STLR` for release and `LDAR` for acquire. The base RISC-V mapping puts a fence before the store and another after the load. A _relaxed_ atomic preserves atomicity and a single modification order for that variable alone, while imposing no publication order on unrelated data, which suits an event counter that publishes nothing else. It still pays the same coherence or far-atomic contention cost when many cores update the same counter.

In C11 and C++, release and acquire operations do not rule out the two stale zeros when neither acquire observes the other thread's release. Ruling them out portably takes a _full fence_ between the store and the load in each thread (`MFENCE` on x86-64, `DMB ISH` on ARM64, or `fence rw,rw` on RISC-V), constraining the observable order so neither load can precede the visibility of the thread's own store. Sequentially consistent atomics, the default in C11 and C++, have the same effect here, because all threads must agree on a single total order of such operations.#footnote[On ARM64, an `STLR` followed by `LDAR` happens to forbid the two-zero outcome in hardware, whereas the weaker `LDAPR` load-acquire instruction does not. Portable code should rely on the language memory model rather than a stricter target mapping.] x86-64 compilers usually turn a sequentially consistent store into `XCHG`, which is implicitly locked and waits for the store buffer to drain. The wait is a few tens of cycles when the buffered lines are at hand, and hundreds when one of them is Modified in another core.

Few programs need to spell any of this out. Locking a mutex is an acquire and unlocking it is a release, so data protected by a mutex is always handed over in order.#footnote[The `volatile` keyword of C and C++ is no substitute. It stops the compiler from removing accesses to a variable and provides neither atomicity nor ordering between threads.]

== Chiplets, Multi-Socket Servers, and CXL NUMA

Until now, a DRAM access has cost a flat 300 cycles whichever core asked. On a server, the cost depends on where the core and the memory sit relative to each other. Table 5.1 extends our earlier cache-latency table past the edge of the chiplet. Even local DRAM is often slower on a large server than the 75 ns we have assumed, because each request has more of the package to cross.

#figure(
  {
    set text(size: 8pt)
    table(
      columns: (1fr, auto, auto, auto, auto),
      inset: (x: 3.4pt, y: 3.2pt),
      align: (left, right, right, right, left),
      table.header(
        [*Line Found In*], [*ns*], [*Cycles*], [*GB/s*], [*Per*],
      ),
      [Local L1d], [1–1.3], [4–5], [256–512], [core],
      [Local L3], [11–20], [45–80], [20–120], [core],
      [Dirty, same die], [20–70], [80–280], [0.9–3.2], [line],
      [Dirty, other chiplet], [80–150], [320–600], [0.4–0.8], [line],
      [Dirty, other socket], [150–250], [600–1,000], [0.3–0.4], [line],
      [Local DDR5], [75–120], [300–480], [300–600], [socket],
      [Remote-socket DDR5], [140–220], [560–880], [100–250], [direction],
      [CXL.mem expander], [180–350], [720–1,400], [32–64], [direction],
    )
  },
  caption: [Illustrative 2026 Server Memory Tiers (4 GHz Core)],
) <tab-numa-latency>

These entries are illustrative ranges across server designs rather than measurements of a single machine: local cache rows show peak per-core throughput, dirty rows show serialized single-line turnaround (64 bytes divided by handoff time), and DDR5 and CXL rows show aggregate socket or unidirectional raw link rates (PCIe 5.0 ×8 to ×16 for CXL).

=== Nodes Inside One Socket

The twelve chiplets of the EPYC 9654 all connect to a central I/O die, which also drives the twelve DDR5 channels. Some channels are closer to a given chiplet than others. Firmware can hide the difference by spreading consecutive addresses over all twelve channels (NPS1, for one node per socket) or expose it by dividing the socket into two or four nodes (NPS2 and NPS4). Under NPS4, each node has a quarter of the cores and three channels, so local accesses take a shorter path but have only three channels to draw on. Another setting presents every L3 as a node, which helps the scheduler keep cooperating threads on one chiplet. Intel offers a similar division called _sub-NUMA clustering_. The number of nodes Linux reports therefore need not match the number of sockets or of chiplets.

=== Remote Memory and First Touch

Linux describes the layout as a matrix of distances, printed by `numactl --hardware`. For two sockets with a CXL memory expander attached to the first, the rows for the two sockets might read:

$ D = mat(delim: "[", 10, 21, 24; 21, 10, 34) $

The row is the node of the core and the column is the node of the memory. A local access is 10 by convention, and the rest are the firmware's estimates relative to it, not nanoseconds.

Bandwidth can hurt more than distance, because the link between sockets carries less than the local channels do. Suppose threads on two sockets scan a 256 GiB array, half each. Each socket has twelve channels of DDR5-4800 with a peak of 460.8 GB/s, and the link carries an assumed 200 GB/s in each direction. Ignoring protocol overhead and assuming peak bandwidth gives ideal lower bounds. When each half sits on its reader's socket, each socket serves 128 GiB locally. When the whole array sits on node 0, node 0's local channels must serve all 256 GiB while 128 GiB also crosses the inter-socket link:

$ T_"split" &>= (128 "GiB") / (460.8 "GB/s") approx 0.30 "s" \ T_"node 0" &>= max((256 "GiB") / (460.8 "GB/s"), (128 "GiB") / (200 "GB/s")) approx 0.69 "s" $

converting binary GiB ($2^30$ bytes) against decimal GB/s. At peak channel rate the 200 GB/s link sets the floor, because 0.69 s exceeds 0.60 s; at the 65 to 85 percent sustained DRAM efficiency assumed earlier, node 0's own channels bind tighter at 0.70 to 0.92 s. Either way, placing the whole array on one socket more than doubles scan time.

The second placement is usually an accident of lazy allocation. By default on Linux, a fresh anonymous page receives its frame on the first write from the node of the core doing the writing, subject to memory policy, thread placement, and free frames on that node. This is the _first-touch_ policy. A program that fills its array before starting its other threads has put everything on one node. If each thread initializes its own part, the pages are local.

Good placement can also be lost. The scheduler may move a thread to the other socket while its pages stay behind. Servers therefore often pin threads to a node, or let the kernel's NUMA balancing migrate pages toward the threads that use them. When a node runs short, allocations fall back to others.

=== Memory over CXL

_Compute Express Link_ (CXL) carries memory traffic over PCI Express wiring. A Type 3 expander is a module with its own DRAM and controller. Cores reach it through the `CXL.mem` protocol with ordinary loads and stores and cache its lines like any others.#footnote[A second protocol, `CXL.io`, handles discovery and configuration. A third, `CXL.cache`, works in the opposite direction and lets a capable device cache the host's memory.]

Latencies along the path add up, and the slowest segment sets the bandwidth. Take an illustrative 60 ns on the host side, 90~ns for the link and its controllers, and 50 ns in the device's DRAM, with a 16-lane PCIe 5.0 link in front of two DDR5-4800 channels:

$ L &= 60 + 90 + 50 = 200 "ns" = "800 cycles" \ B_"raw" &<= min(64, 76.8) = 64 "GB/s" $

Here 64 GB/s is the raw unidirectional link rate; 128b/130b encoding trims that ceiling to 63.0 GB/s even before protocol headers and controller overhead, and measured CXL 2.0 expanders typically sustain roughly 18 to 52 GB/s. That is roughly twice the latency of local server DRAM and a seventh of its raw bandwidth, yet still some fifty times faster than a 10 µs read from flash. Expanders therefore suit data that is too big for local DRAM and is not in constant use. When configured as system RAM, an expander can appear in Linux as a memory-only NUMA node with no cores, and the kernel sorts nodes into performance tiers using tables from the firmware and the device. If those tables are incomplete, a CXL node can end up in the same tier as local DRAM, so the assignment needs checking.

=== Conclusions

Everyday multithreaded code rarely requires tracing transient coherence states, and depends on four working rules:

1. Shared reads scale across caches, while concurrent writes to the same line serialize on ownership transfers; adding cores cannot speed up a single contended line.
2. Keep frequently written fields on separate cache lines from mostly read fields and from variables updated by other threads. Where updates still target one logical counter, batching into per-thread copies before folding back avoids most transfers.
3. Plain loads and stores make no ordering or race-freedom promises between threads. Use a mutex, or acquire and release atomics where lock overhead dominates, and let the compiler emit the target instructions.
4. Physical pages stay on the NUMA node where they were allocated unless migrated. Let the threads that will work on a buffer initialize their own slices, and keep them on the same node afterward.

Nearly everything in this section happened in hardware, except that the kernel chooses physical frames and schedules the threads that use them. Besides choosing the node a frame comes from, the kernel decides when a frame is handed out at all, what to take back when memory runs short, and which frames hold copies of file blocks from an NVMe drive. So far, a page fault has been an exception that hands the kernel an address. What the kernel does next can take a microsecond, or it can take as long as the drive needs to answer.
