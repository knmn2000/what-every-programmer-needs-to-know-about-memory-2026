#import "../memfig.typ": *

= Memory Performance Tools

The earlier chapters explained why a program might wait for memory. Showing that a particular program does wait, and finding the load, record, or allocation responsible, takes measurement. Host A runs macOS and lacks the Linux tools described here, so apart from one result repeated from @sec-false-sharing, the numbers in this chapter come from published studies, the reference models, compile-time layouts, and one Go heap profile captured on our Linux build host.

== Is it memory? <sec-is-it-memory>

Suppose a profiler reports 400 million last-level cache misses. On the reference machine, that count fits both 30 seconds of waiting and under half a second. If each miss supplies the next address, they run one at a time at 75 ns apiece, adding up to 30 s.

If the misses are independent and overlap enough to fill the #box[60 GB/s] memory system (@sec-littles-law), those same 25.6 GB arrive in 0.43 s, and a prefetcher requesting lines early can hide much of that too. The miss rate per load says even less, because extra loads hitting in L1 improve it while adding work.

A raw miss count tells you almost nothing about time. Start from the issue slots the core lost, and use miss counts only to explain a stall you already found. They stay useful when comparing two layouts of the same loop, where overlap stays roughly constant and only the miss count changes.

The reference core can issue four micro-operations per cycle, offering four slots every cycle, so a 300-cycle DRAM load that stalls the core costs 1,200 slots. Yasin's Top-Down method assigns each slot to one of four categories @yasin-2014.

An issue slot counts as Retiring if its operation completes and retires. Bad Speculation includes slots that issued discarded operations and slots lost while the core recovers from a wrong guess. An empty slot counts as Backend Bound when the core had no room to accept an operation, and Frontend Bound when it had room yet nothing arrived. Backend Bound then splits into Core Bound, where execution units or long operations set the pace, and Memory Bound, where loads and stores do (@fig-stall-diagnosis).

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

The units change on the way down too. The first two levels count slots, whereas deeper ones may count cycles or stalls @bakhvalov-2024, so never add percentages from different levels.

Names also shift by generation. The 2014 paper had nodes called External Memory Bound and Stores Bound; Intel's current Golden Cove metrics divide Memory Bound into L1, L2, L3, DRAM, and Store Bound @intel-tma-adl. @app-pmu-map lists the nearest equivalents on AMD and Arm.

@lst-topdown shows the first two steps on a hybrid Intel processor. The flag `--cputype core` picks P-core counters without pinning your program there, so `taskset` must pin it separately. Requesting more events than the core has counters makes `perf` rotate them and scale up each partial count. The percentage printed beside an event is the share of the run during which it was really counted @perf-docs; if that share is low, request fewer events and rerun.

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

Memory Bound still covers two problems that need opposite fixes. A loop chasing pointers waits on one line at a time and leaves most bandwidth idle, so it needs more misses in flight (@sec-case-lookups) or a shorter chain. Loops streaming arrays on every core run near the measured bandwidth ceiling, where another request only lengthens the queue, so their fix is moving fewer bytes. A prefetch hint can rescue the first loop and slow down the second.

Achieved bandwidth usually separates the two, provided the ceiling comes from a streaming benchmark on the same machine rather than a data sheet.#footnote[Keep units aligned: a payload copy benchmark reports bytes copied per second, whereas bidirectional DRAM traffic counts both reads and writes.] @tab-one-knob gives a second test: change one thing and watch throughput. Pin threads and fix the clock frequency first, because a processor that lowers its clock as more cores wake up bends a scaling curve on its own.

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

Top-Down describes one core, while memory channels may be full of another program's traffic. Gregg's USE method covers that gap with a checklist: for every resource, check utilization, saturation (demand that had to wait), and errors @gregg-use.

Memory belongs on that list twice. Capacity saturates when threads wait for the kernel to reclaim or swap pages, reported by pressure stall information (@sec-cgroups-psi). A channel saturates when requests queue for it, which can happen while most RAM sits free, so adding capacity fixes the first problem and leaves the second untouched.

High Retiring can mislead in the opposite direction, showing a busy core rather than useful work. Yasin notes that scalar code with high Retiring may simply need vectorizing @yasin-2014.

A thread spinning on a contended lock can retire instructions at full speed without completing a request if every poll hits in L1 and the core predicts the branch correctly. Locks that wait with a `pause` instruction look different, since Intel's newer metrics break out `pause` stalls separately @intel-tma-adl. Always read Retiring beside application throughput, such as requests or elements per second, and check which function holds those slots.

In one benchmark, the program reads a 200 MiB array at 100 million random positions, with other work before each read. The test ran on an Intel Core i5-8259U with 16 GB of DDR4-2400 @bakhvalov-2024. Backend Bound took 53.39% of slots and Memory Bound 44.59%; a deeper run reported DRAM Bound at 47.11%, larger than its parent because it measures a share of stalls instead of slots.

Because the program knows each address before the other work starts, a prefetch hint there can overlap the miss with that work @bakhvalov-2024. The hint cut cycles stalled on L3 misses from about 19 billion to 2 billion (89.5%), yet run time fell only from 8.5 s to 6.5 s (23.5%). A stall counter can help explain a speedup, but only elapsed time tells you how much faster the program ran.

== Which level, and which line? <sec-which-line>

The loop in `gather` adds `x[idx[i]]` to a sum, packing two loads into one line of source. Consecutive 4-byte indices let a prefetcher follow `idx` easily, while elements of `x` sit scattered across memory. DRAM Bound says something in the loop is waiting, yet an ordinary time profile may charge the wait to neither load.

Such a profile sets a counter to overflow every so many events and interrupts the core when it does. By the time the interrupt arrives, an out-of-order core has moved on, and the recorded address belongs to a later instruction, often the addition needing the loaded value.

That displacement is skid. The `precise_ip` field of `perf_event_open(2)` sets how much skid a tool accepts: 0 allows any amount, 1 requires a constant amount, 2 requests none, and 3 insists on none @perf-docs. Removing skid takes hardware that follows one operation and logs its details, and each vendor builds it differently (@tab-sampling-facilities).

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

On Intel, the default load event in `perf mem` samples only loads taking at least 30 cycles, so a loop full of L1 hits can produce a report made solely of slow ones. The printed latency also includes time queued inside the core, making it an upper bound on memory-system time @perf-docs. AMD and Arm sample from micro-operations or instructions in general and then filter, so a percentage from one vendor's machine cannot be compared directly against one from another's.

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

In @lst-perf-lines, `perf mem report` weights each sample by latency, so a few slow loads outrank thousands of fast ones @perf-docs. The data-source column identifies the level that supplied each sampled load (@tab-data-source). When `x` is much larger than L3, you should see mostly DRAM accesses among the samples from `x`.

Sixteen indices share each line of `idx`, so most index loads should be too fast for the default Intel threshold. If prefetch keeps up, the remaining samples should show L1 or a line already in flight.

An array on the heap has no symbol for the report to print. Have your program print where `x` and `idx` start, and match those ranges against the sampled addresses listed one per line by `perf mem report -D`.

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

The last row points to a cache line that another core modified. In `struct packed` (@lst-packed-padded), one thread increments the counter at offset 0 and another increments the counter at offset 8. Each source line looks cheap on its own. Yasin's false-sharing test showed up under Stores Bound @yasin-2014, so a large Store Bound share in a multithreaded program is a clear reason to run `perf c2c`.

`perf c2c` groups samples by cache line and ranks lines by loads finding data modified in another core's cache, abbreviated HITM. For each reported line, you can match sampled offsets to the threads and instruction addresses that accessed them @perf-docs.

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

In this example, writes to separate counters in one line indicate false sharing (@fig-c2c-offsets). Moving the counters to offsets 0 and 128 in `struct padded` should remove the line from the report. Two threads at the same offset are really sharing the value: padding cannot help, and the threads must split the updates, as with the sharded counters in @sec-false-sharing.

Because the counts are samples and miss many transfers, compare lines within one report and do not read a total as the number of handoffs. Two options change grouping or ranking: `--double-cl` treats adjacent line pairs as one (for cores prefetching lines in pairs), and on Arm the report ranks by snoops answered by a peer cache unless told otherwise @perf-docs.

macOS has no equivalent of `perf mem` or the HITM report. Its Instruments application does provide a guided Top-Down workflow on Apple Silicon, where the CPU Counters instrument shows the share lost to each bottleneck class and points to the next mode to record. For a load-bound loop, that path ends in L1 data-cache miss sampling, while CPU Profiler and Time Profiler add the call tree @apple-instruments-2025.

On macOS, false sharing has to be shown by experiment instead. Change only the padding and rerun: on Host A, moving two counters from 8 bytes apart to 128 raised per-thread throughput 3.8 times in `b6-line-pingpong` (@sec-false-sharing). If padding changes nothing, the experiment found no measurable line contention under those conditions.

== Layout, heap, and GPU evidence <sec-layout-heap-gpu>

You can check a record for wasted space before running the program. Compile a file with `-g` for its target application binary interface (ABI), and #box[`pahole -C quote layout.o`] reads debug info to print every field's offset and every hole's size @pahole-man. Without `pahole`, Clang's #box[`-Xclang -fdump-record-layouts`] prints the same offsets during compilation (@lst-quote-layout).

On x86-64, `struct quote` spends 40 bytes on 23 bytes of fields (@fig-quote-holes). It has a 7-byte hole after `live`, a 6-byte hole after `venue`, and 4 unused bytes of tail padding. Each field must start at a multiple of its own alignment, and the record must start at a multiple of eight @sysv-abi.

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

`struct compact` fits the same five fields into 24 bytes with one to spare (@sec-play-layout). Suppose a later edit appends a 4-byte field: the spare byte cannot hold it, so it starts at offset 24 and rounding brings the record to 32 bytes. Every scan of the array now reads a third more memory, and no functional test fails. A static assertion turns that silent growth into a compile error, and a second one guards the padding between the two counters (@lst-static-assert).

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

Suppose a graph service builds a new array of 16 four-byte indices for `gather` at each of $2^20$ vertices. That site allocates 1,048,576 objects and 64 MiB, yet only 64 bytes stay live at once. Go's default heap view reports live bytes, and in this sample the count is zero.

Switching to #box[`go tool pprof -top`] #box[`-sample_index=alloc_space heap.pb.gz`] puts the site at the top (@lst-pprof-alloc).#footnote[Captured on our Linux build host under stock Go 1.22.2; @sec-gc-scan used Go 1.26.9 for its deterministic heap-scan accounting.]

A site that allocates far more than it keeps is a candidate for buffer reuse (@sec-play-allocation), and in Go it also sets how often the collector runs (@sec-gc-scan) @go-gc-guide. The profile aggregates sampled allocations at Go's default 512 KiB rate, reporting 61.50 MB for 64 MiB of churn and flagging hot sites without tracking individual lifetimes. Other ecosystems track churn and retention through separate views: you can compare Java Flight Recorder allocation rates with live heap dumps, and Rust's `dhat` separates total allocated bytes from peak live bytes. Python's `tracemalloc` compares live allocation snapshots by traceback.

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

Removing allocations can also make a program slower. Profiling the Stockfish chess engine with Heaptrack on an Intel Core i7-1260P, Bakhvalov counted 10,614 allocations, including 4,800 temporary ones freed right after allocation @bakhvalov-2024. One site accounted for 182 MB of the 204 MB peak heap. Most temporary allocations came from `std::stable_sort`'s scratch buffer; replacing it with an in-place stable sort removed them and made Stockfish 8% slower, so Bakhvalov discarded the change @bakhvalov-2024. Time every allocation fix with the profiler detached before keeping it.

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

Once one kernel dominates the timeline, its throughput relative to each bandwidth ceiling tells you where to look for a limit. Nsight Compute can draw separate ceilings for L1, L2, and device memory (@sec-roofline), and ROCm Compute Profiler measures the ceilings of the installed AMD GPU and plots each kernel against them @nvidia-nsight @amd-rocm. A kernel on the device-memory slope has to move fewer bytes, for example by fusing two passes over the same input (@sec-case-gpu-pipeline).

A kernel far below every roof may have too few resident warps or issue too many memory transactions. Occupancy reports how many warps were resident, and too few cannot cover the latency of each load (@sec-warps-occupancy). Sectors per request shows how well the lanes coalesced: with 32 active lanes reading consecutive, aligned elements, the figure should be 4 for 32-bit elements, 8 for 64-bit, and 16 for 128-bit @nvidia-nsight. A kernel that loads 32-bit floats and reports 32 has every lane in its own sector, so 1,024 bytes move to deliver 128, an efficiency of 12.5% (@sec-sectors-scratchpad).

Each of these findings can return with the next change unless a check guards it (@tab-finding-checks). Struct sizes, field offsets, and the presence of packed instructions in a compiled function (@sec-restrict-mut) come out the same on every build, so test them in the normal build and let a violation fail it.

Run times vary on a shared build machine. A tight threshold flags noise while a loose one lets real regressions through. Reserve timing checks for controlled hardware, repeat each run, and set the threshold from the spread between runs of an unchanged program.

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

On a tagged mapping, the processor can compare the pointer tag with the allocation tag before completing a load (@sec-tagging-isolation). Copying a packet into encrypted guest memory adds work on the I/O path, while fetching a line from a switched memory pool adds distance; Chapter 12 collects published measurements of what those boundaries add.
