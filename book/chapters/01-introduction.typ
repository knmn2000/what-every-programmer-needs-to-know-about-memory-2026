#import "../template.typ": (
  ink, ink-muted, rule-black, mp-cpu, mp-cache, mp-ctrl, mp-ctrl-dark,
  mp-block, mp-harrow, mp-varrow,
)

= Introduction

In the early decades of computing, the major components of a general-purpose machine ran on comparable timescales. Processors, memory boards, and peripheral interfaces were often designed together, and reading an integer from `items[i]` in main memory took roughly the same time as evaluating `x + 1` inside the processor. Beginning programmers still form that flat mental model today because source code gives both operations the same visual weight.

That balance is gone. Arithmetic units are cheap and cores are abundant, yet most non-trivial programs spend a large fraction of their execution time stalled, waiting for bytes to arrive from another part of the machine. Hardware architects have added multi-level on-chip caches, out-of-order execution pipelines, and wide memory controllers to hide those delays. Those mechanisms work well when software accesses memory predictably, and they break down rapidly when data structures scatter related values behind chains of pointers or bounce shared state across cores. Understanding how the memory subsystem is organized is often the difference between a program that stalls on RAM and one that runs ten times faster on the same machine.

== Why Memory Became the Bottleneck

Once basic computer interfaces standardized, hardware teams optimized individual subsystems independently. Whenever one component improves tenfold while another improves by half, the slower component governs system speed.

Mass storage fell behind processor speed first, and operating systems absorbed most of the gap in software. Because mechanical disks took milliseconds to seek, the kernel had ample time to maintain a page cache of hot file blocks in main memory. Solid-state NVMe flash drives later cut random storage access times from milliseconds down to tens of microseconds, and storage controllers carry volatile write and read buffers of their own.#footnote[Using volatile caches inside storage devices speeds up transfers transparently, though kernels and databases must still issue explicit flush commands to guarantee durability across power loss, a trade-off we revisit when examining the operating-system page cache and NVMe I/O path.] Even at ten microseconds, a storage read spans tens of thousands of CPU cycles, leaving plenty of room for operating-system software to schedule I/O and manage cached pages.

Removing main memory from the critical path proved much harder. Over the past twenty-five years, transistor scaling allowed designers to raise processor clock rates, widen vector and matrix execution units to process dozens of operands per instruction, and place sixteen to more than a hundred cores on a server package. Graphics and machine-learning accelerators pushed raw arithmetic throughput further still.

Main-memory capacity and bulk transfer rates also grew by orders of magnitude over that period, yet the latency of fetching a single uncached word from dynamic random-access memory (DRAM) barely changed. Requesting one unexpected address from main memory still takes roughly 50 to 100 nanoseconds on commodity hardware. On a 4 GHz superscalar core capable of retiring four instructions per cycle (0.25 ns per cycle), a single 75 ns main-memory wait spans:

$ 75 "ns" times 4 "cycles/ns" = 300 "cycles" space ("1,200 instruction slots") $

Multiply that demand across thirty-two or sixty-four active cores on one chip, and off-chip memory becomes the primary bottleneck, commonly called the _memory wall_. Unlike a storage stall, a 75 ns DRAM access is far too short for the operating system to intercept in software on every load; entering the kernel alone would take longer than the memory read itself. Addressing the main-memory bottleneck therefore required changes in hardware:

- high-speed, multi-channel DRAM designs capable of wide parallel bursts,
- memory controllers integrated directly onto the processor package to cut hop latency and reorder queued requests,
- multiple levels of fast on-chip CPU caches, and
- direct memory access (DMA) engines allowing storage, network, and accelerator devices to read and write RAM without routing data through a CPU core.

The rest of this paper examines how these four mechanisms work and where they fail. Hardware prefetchers and out-of-order controllers predict future addresses from recent ones, which works well on contiguous arrays and stalls on dependent pointer chains, especially when background DMA traffic competes for the same channels.

== Capacity, Bandwidth, and Latency

A natural first question is why computer architects bother with slow main memory at all when on-chip cache memory already responds in less than a nanosecond. The reason is physical cost and die area. No semiconductor memory technology simultaneously offers huge _capacity_ (total bytes within a chip area and dollar budget), low _latency_ (elapsed time from issuing one request until the first byte arrives), and high _bandwidth_ (sustained transfer rate in bytes per second once a stream is underway).

We look inside the underlying transistor and capacitor cells when we turn to physical RAM, so one brief comparison suffices here. Fast on-chip caches are built from static RAM (SRAM), which uses six transistors per bit. Six transistors take up substantial silicon area and draw continuous static power; on many modern processors, SRAM caches occupy a third to nearly half of the compute die area just to hold tens to a few hundred MiB.#footnote[Storage and networking specifications typically use decimal prefixes ($1 "GB" = 10^9$ bytes), whereas memory modules, cache geometries, and page tables divide space strictly in powers of two ($1 "MiB" = 2^20$ bytes, $1 "GiB" = 2^30$ bytes). Throughout this paper we use KiB, MiB, and GiB for binary memory capacities and standard GB/s or TB/s for transfer rates.] Main memory uses DRAM, shrinking each bit down to one transistor and one tiny capacitor. That density makes tens or hundreds of GiB affordable, at the cost of slower analog sensing and several centimeters of board wiring between the processor and the memory chips. Every mainstream machine therefore arranges storage as a _memory hierarchy_: core registers, L1 through L3 SRAM caches on the package, off-chip DRAM, and NVMe flash storage, trading latency for capacity at each step outward.

Interpreting hardware specifications and profiling results also requires keeping latency and bandwidth distinct. Consider a thirty-mile road across a city. Widening that road from two lanes to sixteen multiplies its bandwidth by eight, letting eight times as many trucks arrive per hour once traffic flows bumper to bumper. Widening the road does not shorten the latency of a lone car driving across town at midnight, which still takes thirty minutes at the speed limit. Hardware designers find it much easier to double memory bandwidth, by adding memory channels or widening data buses, than to cut nanoseconds from the round-trip latency of an isolated read.

A simple two-case calculation illustrates how much that distinction affects software. Suppose main memory has a 75 ns round-trip latency, transfers data in 64-byte cache lines, and sustains 60 GB/s of streaming bandwidth, while a loop reads $2^20$ cache lines (64 MiB, or 67.11 MB, in total). If those lines sit in a randomly scattered linked list where each node holds the pointer to the next, load $k + 1$ cannot even start until load $k$ returns:

$ T_"chase" = 2^20 times 75 "ns" approx 78.6 "ms" quad (approx 0.85 "GB/s") $

Over 98 percent of the machine's memory bandwidth sits idle because only one request is in flight at a time. If the same 64 MiB lives in a contiguous array where addresses are known ahead of time, hardware prefetchers and memory controllers keep dozens of requests in flight concurrently across all memory channels:

$ T_"stream" = (64 "MiB") / (60 "GB/s") approx 1.12 "ms" $

Touching the same volume of data finishes roughly 70 times faster.#footnote[Advertised peak bandwidth numbers on hardware data sheets assume uninterrupted bursts with zero protocol turnaround gaps. Sustained bandwidth on compiled loops usually reaches 65 to 85 percent of the theoretical pin ceiling.] Once a program streams smoothly enough to hide individual read latencies and saturate the bus, execution time reduces to whichever takes longer: the time required by the arithmetic units to process each batch of bytes, or the time required by the memory links to deliver the next batch. Later, when we analyze accelerator memory hierarchies and tune data-intensive loops, that ratio of arithmetic work to bytes moved becomes the roofline ceiling governing both CPU and GPU kernels.

== Memory Across Today's Machines

Understanding memory performance requires a clear picture of how modern commodity systems connect compute cores, caches, memory controllers, and devices. While hardware ships in many configurations, more than ninety percent of the machines programmers target in 2026 follow one of three mainstream topologies.

=== Multi-Core CPUs and NUMA

Conventional desktops, workstations, and cloud servers integrate caches and memory controllers directly onto the processor package. On older PCs, all CPU sockets shared a single external Front Side Bus leading to an off-chip Northbridge memory controller, which serialized inter-processor traffic with RAM and device DMA traffic. Modern processors place the Integrated Memory Controller (IMC) and PCI Express root ports directly on the CPU package, driving two DDR5 channels on a standard desktop and eight to twelve channels per socket on a server.

#figure(
  align(center)[
    #box(width: 222pt, height: 112pt)[
      // Left Socket / Node 0
      #place(top + left, dx: 42pt, dy: 4pt, mp-block(62pt, 24pt, mp-cpu, [CPU Node 0], sub: [Cores · L1/L2/L3], font-size: 7.4pt))
      #place(top + left, dx: 42pt, dy: 31pt, mp-block(62pt, 15pt, mp-ctrl, [IMC], font-size: 7.2pt))
      // Right Socket / Node 1
      #place(top + left, dx: 124pt, dy: 4pt, mp-block(62pt, 24pt, mp-cpu, [CPU Node 1], sub: [Cores · L1/L2/L3], font-size: 7.4pt))
      #place(top + left, dx: 124pt, dy: 31pt, mp-block(62pt, 15pt, mp-ctrl, [IMC], font-size: 7.2pt))

      // Inter-node NUMA link
      #mp-harrow(104pt, 16pt, 124pt, both: true)

      // DDR5 left and right
      #mp-harrow(29pt, 38.5pt, 42pt, both: true)
      #place(top + left, dx: 0pt, dy: 33pt, text(font: "Libertinus Serif", size: 8.2pt, weight: "bold")[DDR5])

      #mp-harrow(186pt, 38.5pt, 199pt, both: true)
      #place(top + left, dx: 201pt, dy: 33pt, text(font: "Libertinus Serif", size: 8.2pt, weight: "bold")[DDR5])

      // PCIe / I/O bridge connected below Node 0 & Node 1
      #mp-varrow(73pt, 46pt, 66pt, both: true)
      #mp-varrow(155pt, 46pt, 66pt, both: true)
      #place(top + left, dx: 56pt, dy: 66pt, mp-block(116pt, 22pt, mp-cache, [PCIe / I/O Root Fabrics], sub: [Direct Memory Access (DMA)], font-size: 7.3pt))

      // External NVMe & NIC DMA links
      #mp-harrow(36pt, 77pt, 56pt, both: true)
      #place(top + left, dx: 5pt, dy: 71.5pt, text(font: "Libertinus Serif", size: 8pt, weight: "bold")[NVMe])

      #mp-harrow(172pt, 77pt, 192pt, both: true)
      #place(top + left, dx: 195pt, dy: 71.5pt, text(font: "Libertinus Serif", size: 8pt, weight: "bold")[NIC])

      #place(top + left, dx: 42pt, dy: 96pt, box(width: 144pt, align(center, text(font: "Libertinus Serif", size: 7.3pt, style: "italic", fill: ink-muted)[Cross-node memory access traverses node link])))
    ]
  ],
  kind: image,
  caption: [Multi-Core Server with Integrated Memory Controllers],
) <fig-cpu-numa>

Figure 1.1 shows a two-node server built this way. Within each node, cores own private L1 instruction, L1 data, and L2 caches and share a last-level L3 cache. Because a hundred cores and twelve memory channels cannot economically fit on a single monolithic silicon die, server processors split cores and memory controllers across multiple chiplets inside one package or across multiple sockets on a board. All physical RAM remains addressable from every core, preserving a shared-memory model, yet a core on Node 0 reading DRAM attached to Node 1 must cross the inter-node link and incur higher latency and link contention. Architects call this _Non-Uniform Memory Access_ (NUMA), and its cross-node hop penalties combine directly with cache-coherence traffic whenever threads share mutable data across chiplets or sockets. High-speed NVMe storage drives and network interface cards (NICs) also stream data directly into node DRAM over PCIe via DMA, competing with CPU cores for memory controller bandwidth under heavy I/O.

=== Unified-Memory SoCs

Phones, tablets, and a large share of laptops and compact workstations follow a different integration path, illustrated in Figure 1.2. Two decades ago, sharing system RAM with integrated graphics was a low-cost compromise that forced the GPU to compete with the CPU over a narrow desktop memory bus. Modern unified-memory system-on-a-chip (SoC) designs avoid that bottleneck by placing CPU cores, GPU shader blocks, and neural or media accelerators on one die behind a shared system-level cache, wired to wide multi-channel low-power DRAM (LPDDR5X) soldered millimeters away on the same package.

#figure(
  align(center)[
    #box(width: 218pt, height: 112pt)[
      // Top row: CPU, GPU, NPU
      #place(top + left, dx: 22pt, dy: 4pt, mp-block(52pt, 22pt, mp-cpu, [CPU Cores], sub: [L1 · L2], font-size: 7.3pt))
      #place(top + left, dx: 83pt, dy: 4pt, mp-block(52pt, 22pt, mp-cpu, [GPU Cores], sub: [SRAM], font-size: 7.3pt))
      #place(top + left, dx: 144pt, dy: 4pt, mp-block(52pt, 22pt, mp-cpu, [NPU / Media], sub: [SRAM], font-size: 7.3pt))

      // Arrows down to shared SLC
      #mp-varrow(48pt, 26pt, 39pt, both: true)
      #mp-varrow(109pt, 26pt, 39pt, both: true)
      #mp-varrow(170pt, 26pt, 39pt, both: true)

      // Shared System-Level Cache
      #place(top + left, dx: 22pt, dy: 39pt, mp-block(174pt, 18pt, mp-cache, [Shared System-Level Cache], font-size: 7.6pt))

      // Arrow to wide LPDDR controllers
      #mp-varrow(109pt, 57pt, 69pt, both: true)
      #place(top + left, dx: 22pt, dy: 69pt, mp-block(174pt, 16pt, mp-ctrl-dark, [Wide On-Package LPDDR5X Controllers], text-color: white, font-size: 7.3pt))

      // Left and right soldered LPDDR5X banks
      #mp-varrow(58pt, 85pt, 98pt, both: true)
      #mp-varrow(160pt, 85pt, 98pt, both: true)
      #place(top + left, dx: 14pt, dy: 100pt, box(width: 88pt, align(center, text(font: "Libertinus Serif", size: 7.8pt, weight: "bold")[LPDDR5X Pool])))
      #place(top + left, dx: 116pt, dy: 100pt, box(width: 88pt, align(center, text(font: "Libertinus Serif", size: 7.8pt, weight: "bold")[LPDDR5X Pool])))
    ]
  ],
  kind: image,
  caption: [Unified-Memory SoC Sharing On-Package LPDDR5X],
) <fig-soc-uma>

Because all compute engines address the same physical memory pool at hundreds of gigabytes per second, a CPU thread can parse input into a buffer and pass its pointer directly to a GPU kernel or neural engine with zero copying across an expansion bus. The trade-off is fixed capacity: soldering DRAM packages onto the substrate leaves no DIMM slots to upgrade when a workload outgrows the 16 to 192 GiB installed at manufacture.

=== Discrete GPUs and Accelerators

Workloads that demand maximum parallel arithmetic and multi-terabyte-per-second memory bandwidth, including neural-network training and inference, scientific simulation, and dense 3D rendering, rely on discrete GPUs and accelerators, sketched in Figure 1.3. Where a CPU spends most of its silicon budget on branch predictors, out-of-order schedulers, and deep caches to minimize single-thread latency, an accelerator packs more than a hundred parallel compute units designed for throughput, each holding a large register file and an explicitly managed on-chip SRAM scratchpad.

#figure(
  align(center)[
    #box(width: 222pt, height: 98pt)[
      // Left: Host CPU + DDR5 aligned with GPU Shared L2 host interface
      #place(top + left, dx: 10pt, dy: 38pt, mp-block(56pt, 26pt, mp-cpu, [Host CPU], sub: [L1–L3 · IMC], font-size: 7.4pt))
      #mp-varrow(38pt, 64pt, 80pt, both: true)
      #place(top + left, dx: 14pt, dy: 82pt, box(width: 48pt, align(center, text(font: "Libertinus Serif", size: 8.2pt, weight: "bold")[Host DDR5])))

      // Narrow PCIe / C2C bridge arrow entering Shared L2 Cache squarely at y = 51pt
      #mp-harrow(66pt, 51pt, 104pt, both: true)
      #place(top + left, dx: 66pt, dy: 39pt, box(width: 38pt, align(center, text(font: "Libertinus Serif", size: 6.8pt, weight: "bold")[PCIe / C2C])))

      // Right: Discrete GPU die + Stacked HBM
      #place(top + left, dx: 104pt, dy: 8pt, mp-block(70pt, 24pt, mp-cpu, [GPU SMs / CUs], sub: [Regs · Scratch SRAM], font-size: 7.2pt))
      #mp-varrow(139pt, 32pt, 43pt, both: true)
      #place(top + left, dx: 104pt, dy: 43pt, mp-block(70pt, 16pt, mp-cache, [Shared L2 Cache], font-size: 7.2pt))
      #mp-varrow(139pt, 59pt, 70pt, both: true)
      #place(top + left, dx: 104pt, dy: 70pt, mp-block(70pt, 15pt, mp-ctrl, [Wide HBM Ctrl], font-size: 7.2pt))

      // On-interposer HBM stacks on far right
      #mp-harrow(174pt, 77.5pt, 189pt, both: true)
      #place(top + left, dx: 191pt, dy: 71.5pt, text(font: "Libertinus Serif", size: 8.3pt, weight: "bold")[HBM])
    ]
  ],
  kind: image,
  caption: [Discrete Accelerator with HBM Across a Host Link],
) <fig-gpu-hbm>

Feeding all of those parallel execution units requires dedicated memory mounted millimeters from the accelerator die on a silicon interposer, such as 3D-stacked High Bandwidth Memory (HBM) on data-center accelerators or wide GDDR arrays on graphics cards. Local HBM bandwidth reaches multiple terabytes per second, roughly twenty to fifty times the bandwidth of the PCIe expansion link connecting the card back to the host CPU's DDR5 memory.#footnote[Tightly coupled CPU-GPU server boards replace standard PCIe slots with coherent chip-to-chip links operating at several hundred gigabytes per second, narrowing the host transfer penalty while still running several times slower than local HBM.] Shuttling small buffers back and forth between host RAM and device HBM leaves the accelerator stalled behind the host interconnect.

== Document Structure and Scope

This paper is written for software developers rather than hardware engineers. It does not cover analog circuit layout or board signal-integrity engineering in the depth a chip designer requires. Hardware mechanisms are discussed in just enough detail to build an accurate cost model for writing and debugging software, starting at the bottom of the hierarchy and showing how each layer solves a bottleneck created by the layer below it.

That progression begins inside physical random-access memory, where the silicon trade-off between six-transistor SRAM latches and single-capacitor DRAM cells forces main memory into two-dimensional row buffers, interleaved banks, periodic refresh pauses, and burst-oriented DDR5 and LPDDR5X channels. Those circuit constraints explain why sequential bursts run fast and scattered reads stall, though readers eager to move past cell physics can read the concluding summaries of physical RAM first and return for protocol timings later. Because crossing package pins to off-chip DRAM still costs tens of nanoseconds even on an open row, processors interpose a hierarchy of on-die SRAM caches that slice addresses into tags and set indices, exploit spatial and temporal locality across 64-byte cache lines, and overlap misses through hardware prefetching and out-of-order execution. Programs never address physical DRAM rows or cache sets directly, so the next layer introduces virtual memory, combining cache-style lookup buffers (Translation Lookaside Buffers, or TLBs) with multi-level page tables and huge pages to map isolated process address spaces onto physical RAM.

Once multiple cores cache and translate memory concurrently, independent caches can disagree on the contents of a shared 64-byte line. Resolving that conflict brings in cache-coherence protocols, false sharing, per-core store buffers, memory-ordering rules across x86-64, ARM64, and RISC-V, and the cross-node hop penalties of chiplet, multi-socket, and CXL NUMA topologies. Beneath user space, the operating system manages physical frames and bridges the gap to fast NVMe flash through lazy demand paging, the file page cache, memory-mapped versus asynchronous I/O, transparent huge pages, compressed swap, and container memory limits. We then contrast the CPU's latency-minimizing cache hierarchy with throughput-oriented GPUs and accelerators, which hide hundreds of High Bandwidth Memory (HBM) cycles by switching across thousands of active warp threads, coalescing wide vector loads, and staging reusable tiles inside programmer-managed SRAM scratchpads.

All of these hardware and kernel mechanics come together in the software design and optimization part of the paper, which accounts for roughly a third of its total length. Armed with the cost of row conflicts, cache misses, TLB walks, coherence invalidations, and host-device transfers, we turn directly to code: sizing working sets, packing structures, replacing pointer chains with contiguous containers, blocking loops for cache reuse, working with modern heap allocators, choosing huge pages and I/O paths, scaling NUMA-aware concurrency, and fusing accelerator passes. A very impatient reader can jump straight to that software optimization discussion (Section 8) and consult the earlier hardware concepts whenever an unfamiliar mechanism comes up. The paper closes with profiling and diagnostic tools, pairing hardware performance counters, cache-to-cache false-sharing and NUMA monitors, struct and heap inspectors, and GPU roofline profilers with those code techniques so bottlenecks inside large codebases are measured rather than guessed.#footnote[The title and two-column monograph structure of this paper pay homage to David Goldberg's classic "What Every Computer Scientist Should Know About Floating-Point Arithmetic" and Ulrich Drepper's 2007 "What Every Programmer Should Know About Memory", written from scratch for 2026 hardware and Linux.]

When operating-system mechanisms or diagnostic tools enter the discussion, this paper exclusively describes Linux. The hardware mechanics of physical DRAM, CPU caches, virtual address translation, multicore coherence, and GPU memory apply regardless of what kernel boots on the machine, and other operating systems implement virtual memory along similar principles, yet qualifying every system call and kernel heuristic across four operating systems would bury the mechanism under caveats. Linux runs the overwhelming majority of production servers, containers, and accelerator clusters where developers hunt memory bottlenecks, and its open-source kernel allows any claim to be verified directly in source.#footnote[Readers working on FreeBSD, macOS, or Windows can apply the hardware discussions directly and consult their platform documentation for local equivalents to Linux virtual-memory system calls, container limits, and profiling tools.]

One final note before we step down into physical RAM. You will encounter qualifiers such as "usually", "typically", and "on most mainstream processors" throughout this paper. Memory hardware ships in many variations across vendors, form factors, and chip generations, so unconditional statements about cache inclusivity, channel width, or page geometry almost always have an exception somewhere. Focusing on mainstream 2026 designs covers roughly ninety-five percent of the hardware programmers meet in practice without turning every paragraph into a list of edge cases.
