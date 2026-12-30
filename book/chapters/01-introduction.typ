#import "../memfig.typ": *

= Introduction

Every programming language encourages the same convenient lie: memory is a flat, uniform array of bytes where reading any address costs roughly as much as reading any other. On early computers, that abstraction held closely because fetching a word from RAM took about as long as adding two numbers.

Today, that mental model breaks down fast. Processor execution width, clock speed, and core count have scaled far faster than the round trip to main memory, so waiting on bytes dominates run time whenever a memory-intensive program outgrows its on-chip caches, hops across scattered heap objects, or lets two cores write near each other.

== Why memory became the bottleneck <sec-memory-bottleneck>

A single load that misses every on-chip cache and reaches main memory costs a 4 GHz core 300 processor cycles at our reference latency of 75 ns. On a core able to start four instructions per cycle, up to 1,200 instruction issue slots pass before that one value returns.

Main memory is built from dynamic random-access memory (DRAM), whose access latency has improved far more slowly than processor throughput or memory capacity. Over a multi-decade span of commodity double data rate (DDR) generations, chip capacity grew roughly 64 times and transfer rates grew roughly 16 times, while basic row activation and precharge timing barely moved: DDR3-1600J specified 12.5 ns where DDR4-2133P specified 14.06 ns @chang-dram-2016. Meanwhile, processors added wider vector pipelines and dozens of cores that all draw from the same off-chip channels @drepper-2007.

Whether those 1,200 issue slots sit idle depends on data dependencies. When later instructions do not depend on the missing value, an out-of-order core can execute independent work and start additional loads while the first load is in flight. When the next instruction needs the returned word to compute the next address, such as walking a linked list or probing a binary tree, the pipeline drains and stalls until DRAM responds. In our timing model, suppose a loop spends 50 ns on arithmetic and 75 ns waiting on memory per element, or 125 ns in total. Doubling arithmetic speed cuts that model total to 100 ns, so doubling compute throughput trims run time by only 20 percent.

Flash storage attached through Non-Volatile Memory Express (NVMe) is orders of magnitude slower, taking tens to a hundred microseconds per random read. Even a 10 µs read spans 40,000 cycles at 4 GHz, long enough for the operating system to suspend the waiting thread and schedule another, while keeping recently read file blocks in a main-memory page cache. A 75 ns DRAM read is far too brief for kernel intervention because saving and restoring thread state would cost more than the memory wait itself.

Hardware therefore hides DRAM latency on its own. Small on-chip caches built from static random-access memory (SRAM) hold copies of recently accessed lines a few cycles from the execution units. Multiple memory channels widen aggregate transfer rates, and direct memory access (DMA) lets network cards and drives transfer data into DRAM without occupying CPU cores.

Building all of main memory out of SRAM would shrink the gap between core and RAM, though wire delay in multi-gigabyte SRAM arrays would still force a hierarchy (@sec-cache-hierarchy), and each SRAM bit spends six transistors against one transistor and one capacitor in DRAM (@sec-sram-dram). Putting tens of gigabytes of six-transistor cells on a processor die or memory module would multiply chip area, standby leakage, and cost beyond what general-purpose machines can afford. Caches instead give fast access to programs that reuse a small working set or walk memory sequentially, while offering little relief to programs whose hot working set exceeds cache capacity or follows unpredictable pointers across gigabytes of DRAM.

== Capacity, bandwidth, and latency <sec-three-quantities>

Reading 64 MiB from main memory takes 1.12 ms in our reference model when streamed sequentially, whereas the same 64 MiB takes 78.6 ms when each load supplies the address of the next. Every memory subsystem trades three distinct quantities against one another, and diagnosing a slow program starts with identifying which one sets the ceiling @bakhvalov-2024.

_Capacity_ is the volume of data a level can hold within its silicon area and cost budget. _Latency_ is the elapsed time from issuing a memory request until the data arrives at the consumer. _Bandwidth_ is the rate at which bytes move per second once transfers are underway. On-chip registers and L1, L2, and L3 SRAM caches sit closest to the core with small capacities and low latency; off-chip DRAM holds gigabytes at tens of nanoseconds; NVMe flash holds terabytes at tens of microseconds.

Adding parallel channels raises bandwidth far more easily than physics allows shrinking latency. Widening a memory bus from two channels to twelve multiplies the bytes delivered per second by six, yet a lone uncached load still has to cross the controller, pins, and DRAM sensing circuits before returning. On an Intel Core i7-1260P with dual-channel DDR4-2400, idle pointer-chase latency measured 12.5 ns inside a 10 MiB cache-resident buffer and climbed to 90 ns at 500 MB in DRAM @bakhvalov-2024.

To see the gap between latency and bandwidth on identical data, consider reading $2^20$ distinct 64-byte cache lines, or 64 MiB in total, on our reference CPU at 75 ns DRAM latency and #box[60 GB/s] sustained bandwidth. Throughout this book, capacities and buffer sizes use binary units where $1 "MiB" = 2^20$ bytes and $1 "GiB" = 2^30$ bytes, whereas transfer rates and device specifications use decimal units where $1 "MB" = 10^6$ bytes and $1 "GB" = 10^9$ bytes. Converting 64 MiB gives 67,108,864 bytes, or 67.1 MB.

First, arrange the $2^20$ lines as a randomized pointer chain so load $k + 1$ cannot issue until load $k$ completes. Only one 64-byte request is ever in flight, so the waits add end to end:

$ T_"chase" = 2^20 times 75 "ns" = 78.6 "ms" $

Dividing 64 bytes by 75 ns yields #box[0.85 GB/s], barely 1.4 percent of the memory system's sustained #box[60 GB/s]. Now lay the same 64 MiB contiguously in an array so the core and hardware prefetcher keep many independent reads active at once. Sustained bandwidth governs the duration:

$ T_"stream" = (67.1 "MB") / (60 "GB/s") = 1.12 "ms" $

The contiguous array finishes 70 times faster even though both loops read identical bytes from identical DRAM at 75 ns per load. Little's Law ($L = lambda W$) explains the gap @little-1961. In steady state, saturating a #box[60 GB/s] memory system across a 75 ns round trip requires #box[60 GB/s] $times$ 75 ns = 4,500 bytes, or roughly 70 cache lines of 64 bytes in flight simultaneously across the machine.#footnote[A single core often hits its own per-core miss-slot limit below 60 GB/s, as @sec-littles-law shows; the 1.12 ms figure is a system-wide memory ceiling.] Higher memory bandwidth speeds up only loops that expose enough independent requests to keep that queue full; a serialized pointer chase gains almost nothing from wider channels.

That split hits everyday application code far outside C, in two distinct degrees. In a linked list, `order = order.next` must finish before the processor knows the next address, pinning the walk near #box[0.85 GB/s]. A Python `list` of heap objects or a Java `ArrayList<Order>` gives the hardware more freedom because the references sit side by side in a contiguous array, letting a JIT-compiled loop overlap several object fetches at once, though CPython's interpreter loop largely serializes them and scattered heap objects still pull full 64-byte lines for a few hot fields while defeating the hardware prefetcher. Packing those fields into flat value arrays such as NumPy or Apache Arrow columns, a Rust `Vec<Order>`, or a Go `[]Order` slice removes the extra indirection so the prefetcher streams contiguous lines at full channel speed.

Three diagnostic clues separate those limits. If run time jumps abruptly as the working set crosses a cache or memory size boundary, suspect a capacity, translation, or set-conflict limit first. If launching more independent request streams raises throughput while total memory traffic sits far below the channel ceiling, latency dominates. If adding still more parallel streams leaves aggregate transfer rate flat and only stretches per-request wait time, the memory channels are saturated (@sec-is-it-memory).

== Three machines, and how to read their numbers <sec-three-machines>

Memory hardware in 2026 clusters around three physical layouts (@fig-three-machines), differing in where DRAM sits and which interconnect sits between a compute engine and its bytes.

#figure(
  mf-canvas(504pt, 152pt)[
    // Panel dividers
    #place(top + left, line(start: (168pt, 4pt), end: (168pt, 148pt), stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt))))
    #place(top + left, line(start: (336pt, 4pt), end: (336pt, 148pt), stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt))))

    // === Panel (a): Two-Socket NUMA Server (x = 0..162) ===
    #mf-at(0pt, 2pt, box(width: 162pt, align(center, text(size: 7.8pt, weight: "bold")[(a) Two-socket NUMA server])))
    #mf-at(4pt, 18pt, mf-node(62pt, 26pt, [Socket 0], sub: [Cores · L1/L2/L3], font-size: 7.4pt))
    #mf-at(96pt, 18pt, mf-node(62pt, 26pt, [Socket 1], sub: [Cores · L1/L2/L3], font-size: 7.4pt))
    #mf-ortho(66pt, 31pt, 96pt, 31pt, arrow: "both", accent: true)
    #mf-at(66pt, 15pt, box(width: 30pt, align(center, text(size: 6.2pt, weight: "bold", fill: mf-accent)[200 GB/s])))
    #mf-at(4pt, 60pt, mf-node(62pt, 22pt, [Local DDR5], sub: [460.8 GB/s], neutral: true, font-size: 7.2pt))
    #mf-at(96pt, 60pt, mf-node(62pt, 22pt, [Local DDR5], sub: [460.8 GB/s], neutral: true, font-size: 7.2pt))
    #mf-ortho(35pt, 44pt, 35pt, 60pt, arrow: "both")
    #mf-ortho(127pt, 44pt, 127pt, 60pt, arrow: "both")
    #mf-at(20pt, 98pt, mf-node(122pt, 22pt, [PCIe I/O (NVMe · Network)], sub: [DMA into local/remote RAM], font-size: 7pt))
    #mf-ortho(35pt, 82pt, 35pt, 98pt, arrow: "both")
    #mf-ortho(127pt, 82pt, 127pt, 98pt, arrow: "both")
    #mf-at(0pt, 126pt, box(width: 162pt, align(center, text(size: 6.5pt, fill: mf-muted)[Narrowest path: inter-socket link])))

    // === Panel (b): Unified-Memory Laptop (x = 174..330) ===
    #mf-at(174pt, 2pt, box(width: 156pt, align(center, text(size: 7.8pt, weight: "bold")[(b) Unified-memory laptop])))
    #mf-at(178pt, 18pt, mf-node(46pt, 24pt, [CPU], sub: [L1 · L2], font-size: 7.4pt))
    #mf-at(229pt, 18pt, mf-node(46pt, 24pt, [GPU], sub: [SRAM], font-size: 7.4pt))
    #mf-at(280pt, 18pt, mf-node(46pt, 24pt, [Neural], sub: [SRAM], font-size: 7.4pt))
    #mf-at(178pt, 58pt, mf-node(148pt, 20pt, [Shared Fabric & Cache], neutral: true, font-size: 7.2pt))
    #mf-ortho(201pt, 42pt, 201pt, 58pt, arrow: "both")
    #mf-ortho(252pt, 42pt, 252pt, 58pt, arrow: "both")
    #mf-ortho(303pt, 42pt, 303pt, 58pt, arrow: "both")
    #mf-ortho(252pt, 78pt, 252pt, 96pt, arrow: "both", accent: true)
    #mf-at(178pt, 96pt, mf-node(148pt, 24pt, [Shared LPDDR5 Pool], sub: [150 GB/s (Host A published)], accent: true, font-size: 7.2pt))
    #mf-at(174pt, 126pt, box(width: 156pt, align(center, text(size: 6.5pt, fill: mf-muted)[No host copy; shared bandwidth])))

    // === Panel (c): Discrete GPU Server (x = 342..504) ===
    #mf-at(342pt, 2pt, box(width: 162pt, align(center, text(size: 7.8pt, weight: "bold")[(c) Discrete GPU])))
    #mf-at(346pt, 52pt, mf-node(48pt, 26pt, [Host CPU], sub: [L1 · L2 · L3], font-size: 7.1pt))
    #mf-at(346pt, 94pt, mf-node(48pt, 24pt, [Host RAM], sub: [DDR5], neutral: true, font-size: 7.1pt))
    #mf-ortho(370pt, 78pt, 370pt, 94pt, arrow: "both")
    #mf-ortho(394pt, 66pt, 434pt, 66pt, arrow: "both", accent: true)
    #mf-at(394pt, 45pt, box(width: 40pt, align(center)[
      #text(size: 6.3pt, weight: "bold", fill: mf-accent)[PCIe 5.0]
      #linebreak()
      #text(size: 6.2pt, fill: mf-accent)[64 GB/s]
    ]))
    #mf-at(434pt, 18pt, mf-node(66pt, 24pt, [GPU Cores], sub: [Regs · SRAM], font-size: 7.2pt))
    #mf-at(434pt, 56pt, mf-node(66pt, 20pt, [GPU L2], neutral: true, font-size: 7.2pt))
    #mf-at(434pt, 94pt, mf-node(66pt, 24pt, [HBM Stacks], sub: [3 TB/s model], font-size: 7.2pt))
    #mf-ortho(467pt, 42pt, 467pt, 56pt, arrow: "both")
    #mf-ortho(467pt, 76pt, 467pt, 94pt, arrow: "both")
    #mf-at(342pt, 126pt, box(width: 162pt, align(center, text(size: 6.5pt, fill: mf-muted)[Narrowest path: host-to-GPU link])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Three 2026 memory topologies, with the narrowest bottleneck link accented in each: (a) inter-socket link in a two-socket NUMA server, (b) shared LPDDR5 pool in a unified-memory laptop, and (c) PCIe host link feeding a discrete GPU.],
) <fig-three-machines>

In a multi-socket server, each processor socket owns its own DDR5 memory controllers and local DRAM, while a coherent link connects the sockets @intel-opt. Any core can address all memory, yet a load crossing the inter-socket link pays higher latency and contends on a narrower path, #box[200 GB/s] each way against #box[460.8 GB/s] per local socket in our server model, an arrangement called Non-Uniform Memory Access (NUMA). A unified-memory laptop places CPU cores, GPU cores, and a neural accelerator behind one shared pool of soldered low-power DRAM (LPDDR5): passing a buffer between CPU and GPU requires zero copying, yet heavy traffic from one engine steals bandwidth from the other. A discrete GPU attaches its own High Bandwidth Memory (HBM) stacks delivering terabytes per second directly beside the compute units, separated from host DRAM by a much narrower Peripheral Component Interconnect Express (PCIe) link @nvidia-cuda. Copying a 16 GiB array, 17.18 GB, across a #box[64 GB/s] host link takes 0.27 s in our model, whereas reading that array once at #box[3 TB/s] in HBM takes 5.7 ms, a 47-to-1 transfer ratio. Moving data onto a discrete card therefore pays off only when the GPU reuses those bytes enough times to amortize the PCIe copy against what a unified host could have finished in place, a break-even threshold derived in @sec-host-links-uma.

To keep every claim reproducible without pretending one machine speaks for all hardware, each number in this book carries one of three explicit labels. _Model arithmetic_ uses fixed reference machines so calculations stay transparent across chapters: a 4 GHz CPU with 64-byte lines, 75 ns DRAM latency, and #box[60 GB/s] sustained bandwidth; a two-socket server with #box[460.8 GB/s] per socket and #box[200 GB/s] inter-socket links; an NVMe drive at 900,000 reads/s and 100 µs; and a discrete GPU with 100 compute units sharing #box[3 TB/s] of HBM behind a #box[64 GB/s] host link. _Measured on Host A_ reports live CSV benchmarks from an Apple M3 Pro testbed detailed in @app-testbeds.#footnote[Host A is an ARM64 Apple M3 Pro running macOS with 5 performance cores, 6 efficiency cores, 16 KiB base pages, and 18 GiB of unified LPDDR5 rated at #box[150 GB/s]; exact probed values appear in @tab-testbeds.] _Published with a citation_ quotes measurements or architectural parameters from hardware manuals, standards, or peer-reviewed studies for x86-64 cores, Linux internals, discrete GPUs, NUMA servers, Compute Express Link (CXL) expanders, and hardware memory security.

You do not need to write C for a living to use this book.#footnote[The title echoes David Goldberg's "What Every Computer Scientist Should Know About Floating-Point Arithmetic" and Ulrich Drepper's 2007 "What Every Programmer Should Know About Memory" @drepper-2007.] Short C snippets appear because C exposes memory layout with almost no curtain in front of it, while the same physical laws govern Python objects, Go slices, Rust vectors, Java heaps, and GPU tensors alike. Operating-system interfaces describe Linux unless noted otherwise. Chapters 2 through 9 build the stack from DRAM capacitors to compiler aliasing, Chapter 10 turns those rules into four worked optimization studies, Chapter 11 maps symptoms to profilers, and Chapter 12 covers hardware memory tagging, confidential computing, and emerging memory tiers.
