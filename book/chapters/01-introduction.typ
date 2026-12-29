#import "../template.typ": envelope-calc, diag-box, diag-link, accent, accent-soft, accent-border, ink, ink-muted, rule-muted, surface-tint

= Introduction

When we first learn to program, memory looks flat and uniform. You ask the language runtime for an array or an object, you get a reference back, and reading `items[i]` looks no heavier on the screen than evaluating `x + 1`. In early computers, hardware did not stray far from that picture. Processors and memory boards ran on comparable clocks, so fetching a word from memory cost roughly the same time as adding two integers together.

That flat mental model is where most modern performance surprises start. Arithmetic is cheap now and processor cores are plentiful, yet real software spends much of its runtime stalled, waiting for bytes to arrive from somewhere else in the machine. Hardware engineers have added multi-level caches, out-of-order execution engines, and wide memory controllers to hide those delays, and those mechanisms work remarkably well when software cooperates. When a program scatters related records behind chains of pointers or bounces shared state across cores, none of that silicon can rescue it. Knowing how memory actually behaves is often what separates a service that barely keeps up from one that runs ten or twenty times faster on the exact same hardware.

== Why memory became the bottleneck

Once the basic structure of general-purpose computers stabilized, different hardware subsystems stopped evolving in lockstep. Processor teams, memory vendors, and storage manufacturers pushed their designs along separate engineering curves governed by very different cost and physics constraints. Whenever one part of a machine speeds up tenfold while a neighbor improves by half, the slower neighbor becomes the bottleneck.

Mass storage fell behind first, and software mostly absorbed the blow. Mechanical disks took milliseconds to seek, which gave operating-system kernels plenty of time to step in and cache hot file blocks inside main memory. Solid-state NVMe flash later cut random storage waits down to tens of microseconds, yet even ten microseconds represents tens of thousands of CPU cycles, still slow enough for kernel software to manage page caches and schedule I/O cleanly.

Main memory was a different story. Over the past quarter century, compute density climbed relentlessly. Smaller transistors allowed higher clock rates, wider vector and matrix execution units that crunch dozens of numbers per instruction, and dozens of cores on one processor package. Graphics processors and machine-learning accelerators pushed raw arithmetic capacity much further still.

Over that same period, main memory grew vastly larger and gained much higher bulk transfer rates, yet the round-trip wait to fetch a single uncached word from dynamic random-access memory, universally called DRAM, barely moved. Asking main memory for one unexpected address still costs around 50 to 100 nanoseconds on mainstream hardware. Two lines of arithmetic show what that pause means to a modern CPU core.

#envelope-calc(title: "Back of the envelope · What one main-memory wait costs a core")[
  At 4 GHz, one clock cycle lasts 0.25 ns, and a modern superscalar core can finish roughly 4 instructions per cycle, or 16 instructions per nanosecond. \
  A single 75 ns trip to main memory spans *300 clock cycles*, leaving roughly *1,200 instruction slots* idle while one value travels back from RAM.
]

Multiply that appetite across thirty-two or sixty-four cores sharing one processor package, and you hit what computer architects call the _memory wall_. Unlike a storage read, a 75-nanosecond DRAM stall is far too brief for the operating system to hide in software on every load; even entering the kernel would take longer than the memory read itself. Tackling the main-memory bottleneck therefore demanded hardware changes on four fronts:

- *Parallel DRAM designs* that transfer wide bursts of data across multiple independent memory channels.
- *Integrated memory controllers* pulled straight onto the processor package to cut chip-to-chip delays and reorder queued memory requests.
- *On-chip CPU caches* that automatically hold temporary copies of recently used code and data right beside the cores.
- *Direct memory access*, known as DMA, which lets network cards, storage controllers, and accelerators read and write main memory directly without routing every byte through a CPU core.

Most of this book explores how these hardware mechanisms interact, because none of them are magic. Automatic caches and hardware prefetchers work by predicting what your program will touch next based on what it touched a moment ago. Give the hardware compact, contiguous data and predictable loops, and its predictions succeed almost all the time. Feed it a tangle of small heap allocations scattered across gigabytes of RAM, while background DMA traffic competes for the same memory channels, and even the fastest processor on the market will spend most of its cycles waiting on data. Hardware engineers built the fast paths; software still has to walk on them.

== Capacity, bandwidth, and latency

A natural question follows. If the small cache memories sitting inside a processor can answer requests in less than a nanosecond, why not build all of a computer's memory out of that fast technology and skip main memory altogether?

The short answer is die area and cost. No memory circuit we know how to manufacture is large, cheap, frugal with power, and sub-nanosecond fast at the same time. Every layer of computer memory has to balance three distinct quantities:

1. *Capacity*, how many bytes fit inside your silicon area and dollar budget.
2. *Latency*, how long you wait from requesting one piece of data until that first piece arrives.
3. *Bandwidth*, how many bytes per second flow once transfers are underway.

Chapter 2 looks inside the circuits in detail, so one plain physical comparison is enough for now. On-chip processor caches are built from static RAM, called SRAM, which uses six transistors to hold each bit in an immediately readable state. SRAM responds in a handful of clock cycles, but six transistors per bit eat up silicon area fast and draw continuous power. On many modern processors, SRAM caches already take up half the chip just to store a few dozen MiB.#footnote[Storage and networking specs usually use decimal prefixes where a gigabyte is $10^9$ bytes, whereas memory modules, cache sizes, and page tables divide space in powers of two, where $2^20$ bytes is a mebibyte, written MiB, and $2^30$ bytes is a gibibyte, written GiB. In this book we use KiB, MiB, and GiB for binary memory capacities and standard GB/s or TB/s for transfer rates, matching industry convention.] Scaling SRAM up to 64 GiB would require a wafer-sized fortune.

Main memory uses DRAM, which shrinks each bit down to one transistor and one microscopic capacitor. That tiny cell footprint makes tens or hundreds of GiB affordable, at a real penalty in speed. Sensing and restoring tiny capacitor charges takes tens of nanoseconds, and putting billions of cells onto separate memory packages places centimeters of wiring between the processor cores and their data. Because no single memory technology can do both jobs, every modern computer arranges storage into a pyramid called the _memory hierarchy_: tiny registers inside each core, megabytes of L1, L2, and L3 SRAM caches on the processor package, gigabytes of off-chip DRAM, and terabytes of flash storage further out. Each step down buys far more capacity in exchange for a steeper wait.

Understanding that hierarchy requires keeping *latency* and *bandwidth* separate in your head. Mixing them up causes endless confusion when reading hardware specs or diagnosing slow code.

Picture a two-lane road running thirty miles across town. Widening that road to sixteen lanes multiplies its *bandwidth* by eight, allowing eight times as many delivery trucks to arrive per hour once traffic is moving bumper to bumper. Widening the road does nothing to improve the *latency* of a single trip at midnight: one lone car driving at the speed limit still takes the same thirty minutes to reach the other side. Hardware designers find it much easier to double memory bandwidth, by adding extra memory channels or wider buses, than to shave nanoseconds off the physical round-trip time of one isolated read.

Two lines of arithmetic show why two programs touching the exact same volume of memory on the same computer can run at wildly different speeds.

#envelope-calc(title: "Back of the envelope · Waiting on latency vs. saturating bandwidth")[
  Suppose main memory has a 75 ns round-trip latency, transfers data in 64-byte cache lines, and sustains 60 GB/s of bandwidth, while our program reads 1,000,000 lines, or 64 MiB in total. \
  *Case A: pointer chasing.* Each node holds the address of the next, so every read waits for the prior 75 ns trip to finish. Reading 1,000,000 nodes takes `1,000,000 × 75 ns = 75 ms`, using less than 0.9 GB/s and leaving *98.5% of memory bandwidth idle*. \
  *Case B: sequential array scan.* Every address is known up front, so hardware keeps dozens of reads in flight across all lanes at once, saturating 60 GB/s. Reading 64 MiB takes roughly *1.1 ms*, nearly *68 times faster* for the same bytes.
]

That contrast sits underneath half the advice in this book. When your code serializes memory requests so that load $k + 1$ cannot start until load $k$ comes back, advertised memory bandwidth does you almost no good; you pay full round-trip latency over and over. When your code exposes sequential or independent accesses, the hardware pipelines requests concurrently and hides individual latencies behind bulk throughput.#footnote[Even when your code streams sequentially, treat brochure bandwidth numbers with healthy skepticism. Peak figures on a spec sheet assume uninterrupted bursts with zero protocol turnaround gaps. Sustained bandwidth on real loops usually lands between 65 and 85 percent of the advertised peak.]

Once a program streams smoothly enough to hide latency and keep the memory lanes full, performance boils down to a race between two clocks: how long the cores need to finish arithmetic on each batch of bytes, and how long the memory bus takes to deliver the next batch. Whenever data delivery takes longer than the math, buying faster arithmetic units changes nothing; the cores simply finish early and wait. In Chapters 7 and 8 we will turn that race into a simple back-of-the-envelope ceiling that predicts whether a workload is bound by compute or by memory bandwidth.

== Memory across today's machines

Before we look inside individual memory chips and caches, we need a clear high-level map of how today's computers wire processors to RAM. Twenty years ago, one diagram of a desktop motherboard with an external memory-controller hub covered almost every machine most programmers targeted. In 2026, your code may run on a multi-socket cloud server, a developer laptop or phone built around a single system-on-a-chip, called an SoC, or a workstation and cluster node built around discrete GPUs.

Despite thousands of part numbers on the market, nearly all mainstream hardware follows one of the three memory topologies sketched side by side in @fig-topologies.

#figure(
  block(
    width: 100%,
    inset: (x: 8pt, y: 10pt),
    radius: 3pt,
    fill: white,
    stroke: 0.6pt + rule-muted,
  )[
    #grid(
      columns: (1fr, 1fr, 1fr),
      gutter: 10pt,
      // Panel A: Multi-core CPU
      block(
        width: 100%,
        inset: 7pt,
        radius: 2.5pt,
        fill: surface-tint,
        stroke: 0.5pt + rule-muted,
      )[
        #align(center)[
          #text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: ink)[(a) Multi-core CPU]
          #linebreak()
          #text(font: "DejaVu Sans", size: 6.7pt, fill: ink-muted)[Desktop & cloud server]
        ]
        #v(5pt)
        #grid(
          columns: (1fr, 1fr),
          gutter: 4pt,
          diag-box("Core 0", sub: "L1i/d · L2"),
          diag-box("Core N", sub: "L1i/d · L2"),
        )
        #diag-link(label: "on-die fabric")
        #diag-box("Shared L3 Cache", sub: "tens to hundreds of MiB")
        #diag-link(label: "request queues")
        #diag-box("Integrated Mem Ctrl", sub: "on-package · PCIe DMA", muted: true)
        #diag-link(label: "DDR5 channels", slow: true)
        #diag-box("Off-chip DDR5 RAM", sub: "modular DIMM slots", highlight: true)
      ],

      // Panel B: Unified-memory SoC
      block(
        width: 100%,
        inset: 7pt,
        radius: 2.5pt,
        fill: surface-tint,
        stroke: 0.5pt + rule-muted,
      )[
        #align(center)[
          #text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: ink)[(b) Unified-memory SoC]
          #linebreak()
          #text(font: "DejaVu Sans", size: 6.7pt, fill: ink-muted)[Laptop, tablet & phone]
        ]
        #v(5pt)
        #grid(
          columns: (1fr, 1fr, 1fr),
          gutter: 3pt,
          diag-box("CPU", sub: "L1 · L2", inset: (x: 3pt, y: 5pt)),
          diag-box("GPU", sub: "SRAM", inset: (x: 3pt, y: 5pt)),
          diag-box("NPU", sub: "SRAM", inset: (x: 3pt, y: 5pt)),
        )
        #diag-link(label: "SoC fabric")
        #diag-box("System-Level Cache", sub: "shared across engines")
        #diag-link(label: "wide bus")
        #diag-box("LPDDR Controllers", sub: "multi-channel low-power", muted: true)
        #diag-link(label: "package traces")
        #diag-box("Unified LPDDR5X Pool", sub: "shared RAM · zero-copy", highlight: true)
      ],

      // Panel C: Discrete GPU / Accelerator
      block(
        width: 100%,
        inset: 7pt,
        radius: 2.5pt,
        fill: surface-tint,
        stroke: 0.5pt + rule-muted,
      )[
        #align(center)[
          #text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: ink)[(c) Discrete accelerator]
          #linebreak()
          #text(font: "DejaVu Sans", size: 6.7pt, fill: ink-muted)[Workstation & AI/HPC GPU]
        ]
        #v(5pt)
        #diag-box("Host CPU + DDR5", sub: "separate host memory", muted: true)
        #diag-link(label: "PCIe / host link", slow: true)
        #grid(
          columns: (1fr, 1fr),
          gutter: 4pt,
          diag-box("Unit 0", sub: "Regs · SRAM"),
          diag-box("Unit M", sub: "Regs · SRAM"),
        )
        #diag-link(label: "crossbar")
        #diag-box("Shared L2 + HBM Ctrl", sub: "wide on-package interface")
        #diag-link(label: "1–8 TB/s bus")
        #diag-box("3D-Stacked HBM Pool", sub: "dedicated on-package RAM", highlight: true)
      ],
    )
  ],
  caption: [Three mainstream memory topologies in 2026. Shaded accent boxes mark primary DRAM pools, and bold accent connectors highlight off-chip links whose latency or bandwidth frequently limits software.],
) <fig-topologies>

*Multi-core CPUs with integrated memory controllers.* In desktops and cloud servers, shown in the left panel of @fig-topologies, each CPU core has fast private L1 and L2 SRAM caches, while groups of cores share a large L3 cache. The memory controller sits directly on the processor package and drives anywhere from two DDR5 channels on a desktop to twelve channels per socket on a server. Because high-core-count server chips cannot economically fit onto one giant piece of silicon, vendors build them from multiple smaller dies inside one package, or wire multiple sockets together across an interconnect. Every core can still address all the RAM in the server, yet reaching DRAM attached to a neighboring die or socket takes longer than reaching local DRAM. That distance penalty is called *Non-Uniform Memory Access*, or NUMA, and ignoring it on a large server gives back a surprising share of parallel speedup.

*Unified-memory SoCs.* Phones, tablets, and a large share of modern laptops use the middle panel of @fig-topologies. Years ago, sharing main memory with integrated graphics was strictly a budget shortcut that starved both processors on a narrow memory bus. Modern SoCs turned shared memory into an advantage by placing CPU cores, GPU cores, and neural or media engines on one chip behind a shared system cache, wired to wide channels of low-power DRAM, such as LPDDR5X, soldered right onto the package. Because every engine reads and writes the same physical memory pool at hundreds of gigabytes per second, CPU code can prepare a buffer and pass its pointer straight to a GPU shader or neural engine with zero copying. The catch is fixed capacity: soldered package memory cannot be upgraded when a workload outgrows the 16 or 128 GiB that shipped in the machine.

*Discrete GPUs and accelerators.* Heavy graphics workstations and AI or scientific clusters turn to the right panel of @fig-topologies. Where a CPU spends silicon on branch predictors and deep caches to run individual threads with minimal delay, an accelerator packs over a hundred parallel compute blocks designed for bulk throughput, each holding large register banks and a small programmer-controlled SRAM scratchpad. Feeding all those arithmetic units at once requires dedicated local memory mounted millimeters from the die, most notably 3D-stacked *High Bandwidth Memory*, shortened to HBM, reaching multiple terabytes per second of local bandwidth. That local river is roughly twenty to fifty times wider than the PCIe expansion link tying the card back to the host CPU's main memory.#footnote[Some tightly coupled CPU-GPU server boards replace standard PCIe slots with coherent chip-to-chip links running at several hundred gigabytes per second. That helps considerably, yet the host link still remains several times narrower than the accelerator's own HBM.] Treating host RAM and GPU memory as casually interchangeable, by shuttling small arrays back and forth between steps, leaves an expensive accelerator sitting idle behind the host link.

== Scope and how to read this book

This book is written for software developers, not circuit designers. It does not go nearly deep enough into transistor physics or board signal timing to help someone laying out a DRAM chip. Whenever we examine memory cells, cache tags, or coherence protocols, we do so only because those details surface directly in the runtime of real software. Still, before we can talk sensibly about writing memory-friendly code, we have to lay down some hardware groundwork:

- *Chapter 2, Main memory*, explains why computers split work between SRAM and DRAM, and how DRAM rows and banks reward sequential bursts while penalizing scattered reads. Readers eager to reach CPU behavior can skim Sections 2.1 and 2.4 first and come back for the timing details later.
- *Chapter 3, CPU caches*, is essential reading for everything that follows. It covers cache lines, set associativity, write-backs, hardware prefetching, and why independent loads overlap while pointer chains stall.
- *Chapter 4, Virtual memory*, shows how the processor translates virtual addresses into physical RAM locations on every access, why large scattered heaps can bog down in address translation, and when huge pages help.
- *Chapter 5, Multicore coherence, memory ordering, and NUMA*, looks at what happens when many cores share memory at once, covering cache-line contention, false sharing, hardware memory reordering, and multi-socket or multi-die NUMA systems.
- *Chapter 6, The operating system and storage boundary*, examines how the kernel manages physical pages behind the scenes, including page faults, the file page cache, memory-mapped files versus asynchronous I/O, swap reclaim, and container memory limits.
- *Chapter 7, GPU and accelerator memory*, unpacks how throughput processors hide latency across thousands of threads, organize HBM and on-chip scratchpads, and balance arithmetic against memory bandwidth.
- *Chapter 8, What programmers can do*, is the practical heart of this book, taking roughly a third of the total pages. It turns Chapters 2 through 7 into concrete coding techniques across struct layout, contiguous data structures, loop blocking, heap allocators, TLB usage, multicore scaling, and GPU memory traffic. Very impatient readers can jump straight to Chapter 8 after this introduction and flip back whenever an unfamiliar hardware concept comes up.
- *Chapter 9, Memory performance tools*, introduces the profilers needed to find real bottlenecks. Even when you understand the hardware cold, guessing which part of a non-trivial program is stalling on memory almost always misses the mark.

Two blunt ground rules are worth stating before we start. First, whenever operating-system mechanisms or diagnostic tools come up, this book covers *Linux* exclusively. The hardware behavior in Chapters 2 through 5 and Chapter 7 applies regardless of what operating system boots on the box, and other kernels solve virtual-memory problems along broadly similar lines. Trying to document four operating systems side by side just muddies the explanation, and Linux happens to run nearly every production server, container host, and GPU cluster where these problems get debugged.#footnote[Having open kernel source also means you never have to take a black-box claim on faith when a paging heuristic surprises you. Readers working on FreeBSD, macOS, or Windows can apply every hardware chapter directly and check their system documentation for the local equivalents of the Linux interfaces in Chapters 6 and 9.]

Second, you will see qualifiers like "usually", "typically", and "on most mainstream hardware" throughout the text. Hardware vendors ship an unruly zoo of cache layouts, memory controllers, and accelerator designs, so sweeping absolute statements about computer hardware are almost always wrong somewhere. Focusing on mainstream 2026 systems covers ninety-five percent of the machines you will meet in practice without turning every paragraph into a catalog of exceptions.
