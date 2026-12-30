#import "../memfig.typ": *

= Memory Performance Tools

The earlier chapters explained why a program might wait for memory. Showing that a particular program does wait, and finding the load, record, or allocation responsible, takes measurement. Host A runs macOS and lacks the Linux tools described here, so apart from one result repeated from @sec-false-sharing, the numbers in this chapter come from published studies, the reference models, and compile-time layouts.

== Is it memory? <sec-is-it-memory>

Suppose a profiler reports 400 million last-level cache misses. On the reference machine, that count is consistent with 30 seconds of waiting and also with less than half a second. If each miss supplies the address of the next, they run one at a time at 75 ns apiece, which adds up to 30 s. If they are independent and enough of them overlap to fill the #box[60 GB/s] memory system (@sec-littles-law), the same 25.6 GB arrives in 0.43 s, and a prefetcher that requests the lines early can hide much of that as well. The miss rate per load says even less, because extra loads that hit in L1 improve it while adding work.

A raw miss count therefore tells you almost nothing about time. Start from the issue slots the core lost, and use miss counts only to explain a stall you have already found. They are still useful for comparing two layouts of the same loop, where the amount of overlap stays roughly the same and only the number of misses changes.

The reference core can issue four micro-operations per cycle, so every cycle offers four slots, and a 300-cycle DRAM load that stops the core costs 1,200 of them. Yasin's Top-Down method assigns each slot to one of four categories @yasin-2014. A slot that issued an operation counts as Retiring if the operation completed and as Bad Speculation if it was discarded, together with the slots lost while the core recovers from a wrong guess. An empty slot counts as Backend Bound if the core had no room to accept an operation, and as Frontend Bound if it had room but nothing arrived. Backend Bound then divides into Core Bound, where execution units or long operations set the pace, and Memory Bound, where loads and stores do (@fig-stall-diagnosis).

#figure(
  mf-canvas(240pt, 154pt)[
    #let note(x, y, w, body) = mf-at(x, y, box(width: w, text(size: 6.8pt, fill: mf-muted, body)))
    #let two(a, b) = [#a \ #b]

    // Level 0
    #mf-at(66pt, 0pt, mf-node(108pt, 18pt, [Every issue slot]))

    // Level 1 connectors: neutral branches first, accent path last
    #mf-ortho(120pt, 28pt, 26pt, 38pt)
    #mf-ortho(120pt, 28pt, 89pt, 38pt)
    #mf-ortho(120pt, 28pt, 151pt, 38pt)
    #mf-ortho(120pt, 18pt, 120pt, 28pt, arrow: false, accent: true)
    #mf-ortho(120pt, 28pt, 214pt, 38pt, accent: true)

    #mf-at(0pt, 38pt, mf-node(52pt, 34pt, [Retiring], sub: [kept]))
    #mf-at(63pt, 38pt, mf-node(52pt, 34pt, two[Bad][speculation], sub: [discarded], font-size: 7.6pt))
    #mf-at(125pt, 38pt, mf-node(52pt, 34pt, two[Frontend][bound], sub: [no supply]))
    #mf-at(188pt, 38pt, mf-node(52pt, 34pt, two[Backend][bound], sub: [no room], accent: true))

    // Level 2
    #mf-ortho(214pt, 82pt, 122pt, 92pt)
    #mf-ortho(214pt, 72pt, 214pt, 92pt, accent: true)
    #mf-at(90pt, 92pt, mf-node(64pt, 22pt, [Core bound]))
    #mf-at(168pt, 92pt, mf-node(72pt, 22pt, [Memory bound], accent: true))
    #note(0pt, 94pt, 82pt)[Levels 1 and 2: \ share of issue slots]

    // Level 3
    #mf-ortho(214pt, 114pt, 214pt, 132pt, accent: true)
    #mf-at(90pt, 132pt, mf-node(150pt, 22pt, [L1, L2, L3, DRAM, or store], accent: true))
    #note(0pt, 134pt, 82pt)[Level 3: share of \ cycles or stalls]
  ],
  kind: image,
  caption: [Top-Down analysis sorts every issue slot into four categories and then divides the largest one; the accent follows a program that waits for memory @yasin-2014 @intel-tma-adl.],
) <fig-stall-diagnosis>

Start with the largest branch and drill down there first, while checking overall work per second. A deep node means something only if every node above it is also large, and only siblings can be compared @yasin-2014. Yasin's example is a loop that divides numbers read from DRAM: its Divider value may look alarming, but Core Bound above it is small, so the divider is not the limit.

The units change on the way down too. The first two levels count slots, whereas deeper ones may count cycles or stalls @bakhvalov-2024, so percentages from different levels must never be added. Names also vary by generation. The 2014 paper had nodes called External Memory Bound and Stores Bound, and Intel's current metrics for its Golden Cove cores divide Memory Bound into L1, L2, L3, DRAM, and Store Bound @intel-tma-adl. @app-pmu-map lists the nearest equivalents on AMD and Arm.

@lst-topdown shows the first two steps on a hybrid Intel processor. The option `--cputype core` selects the counters of the P-cores but does not keep the program on one, so `taskset` has to pin it separately. Requesting more events than the core has counters makes `perf` rotate them and scale up each partial count, and the percentage printed beside an event is the share of the run during which it was really counted @perf-docs. If that share is low, ask for fewer events and run the program again.

#figure(
  mf-code(
    ```sh
    # Which CPU numbers are P-cores?
    cat /sys/devices/cpu_core/cpus

    # Level 2, pinned to one P-core
    taskset -c 0 perf stat --topdown \
      --td-level 2 --cputype core ./gather

    # Then only the children of Memory Bound
    taskset -c 0 perf stat \
      -M tma_memory_bound_group \
      --cputype core ./gather
    ```,
  ),
  kind: raw,
  caption: [Two short runs that follow one branch need fewer counters than one run that requests every level.],
) <lst-topdown>

Memory Bound still covers two problems that need opposite repairs. A loop that chases pointers waits for one line at a time and leaves most of the bandwidth idle, so it needs more misses in flight (@sec-case-lookups) or a shorter chain. Loops that stream arrays on every core run close to the measured bandwidth ceiling, where another request only lengthens the queue, and their repair is to move fewer bytes. A prefetch hint can rescue the first kind of loop and slow down the second.

Achieved bandwidth usually separates the two, provided the ceiling comes from a streaming benchmark on the same machine rather than a data sheet.#footnote[Keep units aligned: a payload copy benchmark reports bytes copied per second, whereas bidirectional DRAM traffic counts both reads and writes.] @tab-one-knob gives a second test, which is to change one thing and watch throughput. Pin the threads and fix the clock frequency before trying it, because a processor that lowers its clock as more cores wake up will bend a scaling curve on its own.

#figure(
  {
    set text(size: 8.4pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (90pt, 46pt, 58pt, 46pt),
      align: (left, left, left, left),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([One change], [Latency-bound], [Bandwidth-bound], [Core-bound]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Shrink the data to fit in L2], [rises], [rises], [same],
      [Lower the core clock by 20%], [about the same], [about the same], [falls by 20%],
      [Add threads with their own data], [rises], [flat], [rises],
      [Overlap more loads in each thread], [rises], [flat], [same],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Expected change in elements processed per second when a loop is limited by DRAM latency, DRAM bandwidth, or the core itself.],
) <tab-one-knob>

Top-Down describes one core, while the memory channels may be full of another program's traffic. Gregg's USE method covers that gap with a checklist: for every resource, look at utilization, at saturation, meaning demand that had to wait, and at errors @gregg-use. Memory belongs on the list twice. Its capacity saturates when threads have to wait for the kernel to reclaim or swap pages, which pressure stall information reports (@sec-cgroups-psi). A channel saturates when requests queue for it, and that can happen while most of the memory is free, so adding capacity fixes the first problem and leaves the second alone.

High Retiring can mislead in the opposite direction, because it shows a busy core rather than useful work. Yasin points out that scalar code with high Retiring may simply need vectorizing @yasin-2014. Spin-waiting offers a drier joke at the profiler's expense. A thread polling a flag in its own L1 hits every time and predicts its branch cleanly, retiring instructions at full tilt while accomplishing nothing, so a contended spin-lock looks like the cleanest tight loop in your service. Locks that wait with a `pause` instruction look different, since Intel's newer metrics report `pause` stalls separately @intel-tma-adl. Always read Retiring beside application throughput, such as requests or elements per second, and check which function holds those slots.

A case published by Bakhvalov shows the whole procedure. His benchmark reads a 200 MiB array at 100 million random positions, with other work before each read, on an Intel Core i5-8259U with 16 GB of DDR4-2400. Backend Bound took 53.39% of the slots and Memory Bound 44.59%, and a deeper run reported DRAM Bound at 47.11%, larger than its own parent because it is a share of stalls instead of slots @bakhvalov-2024. The program knows each address before the other work begins, so a prefetch hint placed there lets the miss and the work overlap. The hint cut the cycles stalled on L3 misses from about 19 billion to 2 billion, or 89.5%, yet the run time fell only from 8.5 s to 6.5 s, or 23.5%. A stall counter can confirm why a change helped, but only elapsed time says by how much.

== Which level, and which line? <sec-which-line>

The loop in `gather` adds `x[idx[i]]` to a sum, so one line of source contains two loads. The indices are consecutive 4-byte integers that a prefetcher follows easily, whereas the elements of `x` are scattered across memory. DRAM Bound says that something in the loop is waiting, and an ordinary time profile may charge the wait to neither load.

Such a profile sets a counter to overflow every so many events and interrupts the core when it does. By the time the interrupt arrives, an out-of-order core has moved on, and the recorded address belongs to a later instruction, often the addition that needed the loaded value. This displacement is called skid. The `precise_ip` field of `perf_event_open(2)` states how much of it a tool will accept: 0 allows any amount, 1 requires a constant amount, 2 requests none, and 3 insists on none @perf-docs. Removing skid takes hardware that follows one operation and records its details, and each vendor builds that differently (@tab-sampling-facilities).

#figure(
  {
    set text(size: 8.2pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (70pt, 78pt, 92pt),
      align: (left, left, left),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Facility], [What a sample holds], [Limits]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Processor Event-Based Sampling (PEBS), Intel],
      [exact instruction, data address, data source, latency],
      [skips loads faster than a threshold; latency includes time queued in the pipeline],

      [Instruction-Based Sampling (IBS Op), AMD],
      [one micro-op, its cache and TLB results, data source, latency],
      [filters depend on the model; `perf c2c` does not support Zen 3],

      [Statistical Profiling Extension (SPE), Arm],
      [one operation, its address, data source, latency],
      [samples dropped in collisions; source codes vary by core],

      [Last Branch Record (LBR), Intel],
      [recent branches and their targets],
      [follows control flow only, so it has no load addresses],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  placement: auto,
  caption: [Hardware sampling facilities behind Linux `perf`, the first three of which attach a data address to a load @perf-docs.],
) <tab-sampling-facilities>

The differences matter when reading a report. On Intel, `perf` by default samples only loads that take at least 30 cycles, so a loop full of L1 hits can produce a report made entirely of slow ones. The latency it prints also includes any time the load spent queued inside the core, which makes it an upper bound on the time the memory system took @perf-docs. AMD and Arm select from micro-operations or instructions in general, and then filter. A percentage from one vendor's machine therefore cannot be set against a percentage from another's.

#figure(
  mf-code(
    ```sh
    # Which load events does this CPU offer?
    perf mem record -e list

    # One thread: which level, which address?
    perf mem record ./gather
    perf mem report --stdio

    # Two threads: which line, which offsets?
    perf c2c record ./counters
    perf c2c report --stdio
    ```,
  ),
  kind: raw,
  caption: [Load sampling answers the first question, and grouping the samples by cache line answers the second.],
) <lst-perf-lines>

In @lst-perf-lines, `perf mem report` weights each sample by its latency, so a few slow loads outrank thousands of fast ones @perf-docs. Its data-source column can be read as a map of the hierarchy (@tab-data-source). When `x` is much larger than L3, samples from `x` should come from DRAM. Sixteen indices share each line of `idx`, so most of its loads are too quick to be sampled on Intel, and the rest should name L1 or a line already on its way. An array on the heap has no symbol for the report to print. Have the program print where `x` and `idx` begin, and compare those ranges with the sampled addresses that `perf mem report -D` lists one per line.

#figure(
  {
    set text(size: 8.4pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (88pt, 152pt),
      align: (left, left),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Data source], [What it says about the load]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [L1], [no miss; look elsewhere for the stall],
      [Line fill buffer], [an earlier miss or prefetch had already requested the line],
      [L2 or L3], [the line was on the chip; compare the array's size with each level],
      [Local DRAM], [a full miss; overlap it or avoid it],
      [Remote DRAM], [the page sits on another socket (@sec-numa-cxl)],
      [Another core, modified], [another core just wrote the line; run #box[`perf c2c`]],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  placement: auto,
  caption: [Reading the data source of a sampled load as a position in the hierarchy.],
) <tab-data-source>

The last row needs a different grouping. In `struct packed` (@lst-packed-padded), one thread increments the counter at offset 0 and another the counter at offset 8, and each source line looks cheap when read alone. Yasin's false-sharing test appeared under Stores Bound @yasin-2014, so a large Store Bound value in a program with several threads is a good reason to run `perf c2c`. It collects samples by cache line and ranks the lines by loads that found the data modified in another core's cache, which `perf` abbreviates as HITM. For each line it then lists the offsets touched, with the thread and code address behind each @perf-docs.

#figure(
  mf-canvas(240pt, 148pt)[
    #let title(y, body) = mf-at(0pt, y, text(size: 7.6pt, weight: "bold", body))
    #let repair(y, body) = mf-at(150pt, y, box(width: 90pt, text(size: 7pt, fill: mf-muted, body)))
    #let line-row(y, b-hot) = {
      mf-at(92pt, y, mf-node(36pt, 18pt, [a], sub: [offset 0], accent: true))
      mf-at(128pt, y, mf-node(36pt, 18pt, [b], sub: [offset 8], accent: b-hot))
      mf-at(164pt, y, mf-node(76pt, 18pt, text(weight: "regular", size: 7pt)[rest of the line], neutral: true))
    }

    // Two offsets
    #title(0pt)[Two offsets in one line: false sharing]
    #line-row(31pt, true)
    #mf-at(0pt, 13pt, mf-node(50pt, 16pt, [Thread 0], font-size: 7.4pt))
    #mf-at(0pt, 51pt, mf-node(50pt, 16pt, [Thread 1], font-size: 7.4pt))
    #mf-ortho(50pt, 21pt, 110pt, 31pt)
    #mf-ortho(50pt, 59pt, 146pt, 49pt)
    #repair(16pt)[move `b` to offset 128]

    // One offset
    #title(80pt)[One offset, two threads: true sharing]
    #line-row(111pt, false)
    #mf-at(0pt, 93pt, mf-node(50pt, 16pt, [Thread 0], font-size: 7.4pt))
    #mf-at(0pt, 131pt, mf-node(50pt, 16pt, [Thread 1], font-size: 7.4pt))
    #mf-ortho(50pt, 101pt, 110pt, 111pt)
    #mf-ortho(50pt, 139pt, 110pt, 129pt)
    #repair(96pt)[one counter per thread]
  ],
  kind: image,
  caption: [`perf c2c` lists the offsets touched in a contended line (accented); two offsets call for padding, and one offset calls for a different algorithm.],
) <fig-c2c-offsets>

The offsets decide the repair (@fig-c2c-offsets). Two threads at different offsets are sharing falsely, and `struct padded`, which places the counters at 0 and 128, should remove the line from the report. Two threads at the same offset are really sharing the value. Padding cannot help them, and the update itself has to be split, as with the sharded counters of @sec-false-sharing. The counts are samples and miss many transfers, so compare lines within one report and do not read a total as the number of handoffs. Two options change what is grouped or ranked: `--double-cl` treats a pair of adjacent lines as one, which suits processors that prefetch lines in pairs, and on Arm the report ranks by snoops answered by a peer cache unless told otherwise @perf-docs.

macOS has no equivalent of `perf mem` or of the HITM report. Its Instruments application does offer a guided form of Top-Down on Apple Silicon, in which the CPU Counters instrument shows the share lost to each kind of bottleneck and suggests the mode to record next. For a loop limited by its loads, that path ends in a mode that samples L1 data-cache misses, and the CPU Profiler and Time Profiler instruments add the call tree @apple-instruments-2025. False sharing has to be shown by experiment instead. Change only the padding and run the program again: on Host A, moving two counters from 8 bytes apart to 128 raised each thread's throughput 3.8 times in `b6-line-pingpong` (@sec-false-sharing). If padding changes nothing, the experiment found no measurable line contention under those conditions.

== Layout, heap, and GPU evidence <sec-layout-heap-gpu>

Some problems show up without running the program at all. Compile a file with `-g` for the application binary interface (ABI) it will ship on, and #box[`pahole -C quote layout.o`] reads the debug information and prints the offset of every field and the size of every hole @pahole-man. When `pahole` is not installed on the build host, Clang's #box[`-Xclang -fdump-record-layouts`] prints the exact same byte offsets directly during compilation (@lst-quote-layout). On x86-64, `struct quote` spends 40 bytes on 23 bytes of fields (@fig-quote-holes). It has a 7-byte hole after `live`, a 6-byte hole after `venue`, and 4 unused bytes at the end, because each field has to start at a multiple of its own alignment and the whole record at a multiple of eight @sysv-abi.

#figure(
  mf-code(
    ```text
    $ clang -target x86_64-linux-gnu \
        -Xclang -fdump-record-layouts \
        -c quote.c
    *** Dumping AST Record Layout
             0 | struct quote
             0 |   uint8_t live
             8 |   uint64_t time
            16 |   uint16_t venue
            24 |   double price
            32 |   uint32_t key
               | [sizeof=40, align=8]
    *** Dumping AST Record Layout
             0 | struct compact
             0 |   uint64_t time
             8 |   double price
            16 |   uint32_t key
            20 |   uint16_t venue
            22 |   uint8_t live
               | [sizeof=24, align=8]
    ```,
  ),
  kind: raw,
  caption: [Deterministic Clang 18.1.3 ABI layout dump for `struct quote` (40 bytes) and `struct compact` (24 bytes) on x86-64 System V.],
) <lst-quote-layout>

#figure(
  mf-canvas(240pt, 118pt)[
    #let hole = text(weight: "regular")[hole]
    #let tail = text(weight: "regular")[tail]
    #mf-at(0pt, 0pt, text(size: 7.6pt, weight: "bold")[`struct quote`: 40 bytes, 17 of them unused])
    #mf-at(0pt, 12pt, mf-bytefield(
      (
        (name: [live], hi: 0, lo: 0),
        (name: hole, hi: 7, lo: 1, accent: true),
        (name: [time], hi: 15, lo: 8),
        (name: [venue], hi: 17, lo: 16),
        (name: hole, hi: 23, lo: 18, accent: true),
        (name: [price], hi: 31, lo: 24),
        (name: [key], hi: 35, lo: 32),
        (name: tail, hi: 39, lo: 36, accent: true),
      ),
      unit: "byte",
      min-width: 26pt,
    ))
    #mf-at(0pt, 65pt, text(size: 7.6pt, weight: "bold")[`struct compact` with one new 4-byte field: 32 bytes])
    #mf-at(0pt, 77pt, mf-bytefield(
      (
        (name: [time], hi: 7, lo: 0),
        (name: [price], hi: 15, lo: 8),
        (name: [key], hi: 19, lo: 16),
        (name: [venue], hi: 21, lo: 20),
        (name: [live], hi: 22, lo: 22),
        (name: hole, hi: 23, lo: 23, accent: true),
        (name: [new], hi: 27, lo: 24),
        (name: tail, hi: 31, lo: 28, accent: true),
      ),
      unit: "byte",
      min-width: 26pt,
    ))
  ],
  kind: image,
  caption: [Unused bytes (accented, not to scale) in `struct quote`, and in `struct compact` after a 4-byte field is appended, under the x86-64 alignment rules @sysv-abi.],
) <fig-quote-holes>

`struct compact` holds the same five fields in 24 bytes with one to spare (@sec-play-layout). Suppose a later change appends a 4-byte field. The spare byte cannot hold it, so it starts at offset 24, and rounding brings the record to 32 bytes. Every scan of the array now reads a third more memory, and no functional test fails. A static assertion turns that silent growth into a compile error, and a second one protects the padding between the two counters (@lst-static-assert).

#figure(
  mf-code(
    ```c
    _Static_assert(sizeof(struct compact) == 24,
        "compact grew: check its layout");
    _Static_assert(
        offsetof(struct padded, b) == 128,
        "a and b share a 128-byte block");
    ```,
  ),
  kind: raw,
  caption: [Two layout rules that the compiler checks on every build, for the ABI it is compiling.],
) <lst-static-assert>

Heap profiles need two numbers for each allocation site: how much it has allocated since the program started, and how much is still live. Go's heap profile holds both, in objects and in bytes, as `alloc_objects` and `alloc_space` against `inuse_objects` and `inuse_space` @go-pprof-heap.

Suppose a graph service builds a new array of 16 four-byte indices for `gather` at each of $2^20$ vertices. That site allocates 1,048,576 objects and 64 MiB, yet only 64 bytes are live at any moment, so the default view of a Go heap profile, which shows live bytes, barely registers it. Asking for the other view with #box[`go tool pprof -top`] #box[`-sample_index=alloc_space heap.pb.gz`] puts it at the top (@lst-pprof-alloc).#footnote[Captured on our Linux build host under stock Go 1.22.2; @sec-gc-scan used Go 1.26.9 for its deterministic heap-scan accounting.] A site that allocates far more than it keeps is a candidate for a reused buffer (@sec-play-allocation), and in Go it also sets how often the collector runs (@sec-gc-scan) @go-gc-guide. The profile aggregates sampled allocations at Go's default 512 KiB rate, reporting 61.50 MB for 64 MiB of churn and exposing hot sites without tracking individual lifetimes. Other ecosystems expose the same split between churn and retention: Java Flight Recorder records allocation rate alongside live heap dumps, Python's `tracemalloc` compares allocation snapshots by traceback, and Rust's `dhat` separates total allocated bytes from peak live bytes.

#figure(
  mf-code(
    ```text
    $ go tool pprof -top \
        -sample_index=inuse_space heap.pb.gz
    Type: inuse_space
    Showing nodes accounting for 0,
      0% of 0 total
       flat flat% sum%     cum cum%

    $ go tool pprof -top \
        -sample_index=alloc_space heap.pb.gz
    Type: alloc_space
    Showing nodes accounting for 61.50MB,
      100% of 61.50MB total
       flat flat% sum%     cum cum%
    61.50MB  100% 100% 61.50MB 100% main.gatherBuf
          0    0% 100% 61.50MB 100% main.main
          0    0% 100% 61.50MB 100% runtime.main
    ```,
  ),
  kind: raw,
  caption: [Stock Go 1.22.2 heap profile of 1,048,576 16-element `uint32` slice allocations (whitespace tightened to column width): `inuse_space` is empty while `alloc_space` isolates `main.gatherBuf`.],
) <lst-pprof-alloc>

Removing allocations can also make a program slower. Bakhvalov ran the Stockfish chess engine under Heaptrack on an Intel Core i7-1260P and counted 10,614 allocations, 4,800 of them temporary, meaning freed right after they were made @bakhvalov-2024. Peak heap was 204 MB, of which a single site held 182 MB. Most of the temporary allocations came from the scratch buffer inside `std::stable_sort`, and replacing it with a stable sort that works in place got rid of them. The program then ran 8% slower, so he discarded the change. Time every allocation fix with the profiler detached before keeping it.

On a GPU, first check whether copies and kernels overlap at all. A pipeline with two buffers should transfer the next batch while the current one computes (@sec-host-links-uma), and a table of total copy time and total kernel time looks the same whether it does or not. Only the start time and duration of each event can settle the question, which is what the `cuda_gpu_trace` report in @lst-gpu-profile prints @nvidia-nsight. `rocprofv3` records the same timeline on AMD hardware @amd-rocm.

#figure(
  mf-code(
    ```sh
    # NVIDIA: do copies and kernels overlap?
    nsys profile -o run ./pipeline
    nsys stats --report cuda_gpu_trace \
      run.nsys-rep

    # NVIDIA: sectors per request, by kernel
    ncu --list-sections
    ncu --section MemoryWorkloadAnalysis_Tables \
      --print-summary per-kernel ./pipeline

    # AMD: the same timeline
    rocprofv3 --kernel-trace \
      --memory-copy-trace -- ./pipeline
    ```,
  ),
  kind: raw,
  placement: auto,
  caption: [Collect the timeline first, and then the memory counters of the kernels that fill it.],
) <lst-gpu-profile>

Once a kernel dominates the timeline, find the roof it is under. Nsight Compute can draw separate ceilings for L1, L2, and device memory (@sec-roofline), and ROCm Compute Profiler measures the ceilings of the installed AMD GPU and plots each kernel against them @nvidia-nsight @amd-rocm. A kernel on the device-memory slope has to move fewer bytes, for example by fusing two passes over the same input (@sec-case-gpu-pipeline).

For a kernel far below every roof, look at two other counters. Occupancy reports how many warps were resident, and too few cannot cover the latency of each load (@sec-warps-occupancy). Sectors per request shows how well the lanes coalesced: with 32 active lanes reading consecutive, aligned elements, the figure should be 4 for 32-bit elements, 8 for 64-bit, and 16 for 128-bit @nvidia-nsight. A kernel that loads 32-bit floats and reports 32 has every lane in its own sector, so 1,024 bytes move to deliver 128, an efficiency of 12.5% (@sec-sectors-scratchpad).

Each of these findings can come back with the next change unless a check guards it (@tab-finding-checks). Struct sizes, field offsets, and the presence of packed instructions in a compiled function (@sec-restrict-mut) come out the same on every build, so test them in the normal build and let a violation fail it. Run time does not behave that way. On a shared build machine, a tight threshold fires on noise and a loose one lets real regressions through. Reserve timing checks for controlled hardware, repeat each run, and set the threshold from the spread between runs of an unchanged program.

#figure(
  {
    set text(size: 8.4pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (84pt, 60pt, 96pt),
      align: (left, left, left),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Finding], [Found with], [Kept fixed by]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [A record grew], [`pahole`], [assertion on its size],
      [Two threads write one line], [`perf c2c`], [assertion on the offsets],
      [A loop went scalar], [disassembly], [search for packed instructions],
      [A site churns the heap], [`pprof`], [allocations per operation in a test],
      [A loop stalls on DRAM], [`perf stat`, \ `perf mem`], [repeated timing on fixed hardware],
      [A GPU kernel wastes sectors], [`ncu`], [repeated timing on fixed hardware],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [The first four checks give a repeatable answer and can fail an ordinary build; the last two need a controlled machine.],
) <tab-finding-checks>

Every counter in this chapter assumes the hardware lets a load proceed as soon as its address resolves. Modern CPUs and cloud racks increasingly pause that path to enforce isolation: checking pointer tags on each load, copying I/O packets across encrypted guest boundaries, or crossing a switched fabric to reach pooled memory. Chapter 12 measures what those boundaries add, beginning with tagged memory in @sec-tagging-isolation.
