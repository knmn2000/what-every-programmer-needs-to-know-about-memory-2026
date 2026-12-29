#import "../template.typ": (
  ink-muted, mp-cpu, mp-cache, mp-ctrl, mp-ctrl-dark,
  mp-block, mp-harrow, mp-varrow,
)

= Introduction

High-level code treats memory as a flat array of bytes: ask for an address, get back a value, and move on to the next step. Early computers worked much like that, because reading from memory took roughly as long as doing arithmetic.

Modern machines no longer work that way. Processors have gained faster clocks, wider arithmetic units, and dozens of cores, while the time required to fetch a single piece of data from main memory has barely changed. Hardware designers spend a large part of every chip hiding that gap with small on-chip caches and parallel memory paths, so small programs rarely notice it. Once a program works on large data sets, follows pointers across memory, or shares data across cores, the hiding stops working and waiting for memory dominates run time.

== Why memory became the bottleneck

Main memory is built from dynamic random-access memory (DRAM). Fetching one value from DRAM takes roughly 50 to 100 ns on commodity hardware; this paper uses 75 ns as its working figure, paired with a core running at 4 GHz. At that clock rate, 75 ns is 300 processor cycles. A core that can start four instructions per cycle lets up to 1,200 instruction slots pass during one uncached read.

If the core has independent work ready, it can execute other instructions while the read is in flight. If the next step depends on the value being fetched, such as following a pointer to the next element of a list, the core stalls until the data returns. Consider a loop that spends 50 ns computing and 75 ns waiting on memory for each item, or 125 ns in total. Doubling the speed of its arithmetic trims the total to 100 ns, so a processor twice as fast finishes only 20 percent sooner. This imbalance is called the _memory wall_.

Storage is slower still, yet software can hide most of its delay. A random read from a flash drive attached through Non-Volatile Memory Express (NVMe) takes tens of microseconds. Even an optimistic 10 µs is 40,000 cycles, which gives the operating system time to run another thread while the drive works. The system also keeps copies of recently used file blocks in main memory, called the _page cache_, and a read that finds its block there never waits for the drive.

A 75 ns load is too short for that approach. Handling it in the kernel would usually take longer than the load itself, so the hardware has to do the work. Small caches on the processor chip keep copies of recently used data, and a load that finds its data there avoids DRAM. Several memory channels, each a separate path to its own DRAM chips, carry data at the same time. Direct memory access (DMA) lets drives and network cards read and write main memory while the cores do other work.

Of these, only the caches shorten the wait for an individual load. Extra channels and DMA raise the amount of data the machine can move per second.

== Capacity, bandwidth, and latency

The fastest on-chip caches answer in a few processor cycles, but a main memory built the same way would cost far too much. Every memory design trades three quantities against one another. _Capacity_ is the number of bytes that fit in a given chip area and budget. _Latency_ is the time from issuing a request until its first byte arrives. _Bandwidth_ is the number of bytes delivered per second once data is flowing.

Caches are made of static random-access memory (SRAM), which spends six transistors on each bit. DRAM spends one transistor and one tiny capacitor. The smaller cell makes tens or hundreds of GiB of DRAM affordable, while a processor carries tens to a few hundred MiB of SRAM.#footnote[Memory and cache capacities in this paper use powers of two: $1 "MiB" = 2^20$ bytes and $1 "GiB" = 2^30$ bytes. Transfer rates and storage sizes use powers of ten: $1 "GB" = 10^9$ bytes.] DRAM is also slower to read, and its contents have to cross the circuit board to reach the processor.

Machines therefore combine the two in a _memory hierarchy_. Closest to the arithmetic are the core's registers, followed by SRAM caches numbered L1, L2, and L3 by distance from the core, then DRAM, then flash storage. Each level holds more than the one before it and takes longer to answer.

Bandwidth is easier to add than latency is to remove. Widening a road from two lanes to sixteen lets eight times as many trucks arrive each hour, but one car on an empty road still needs its thirty minutes. Adding memory channels works the same way. The machine moves more bytes per second, and an isolated load still takes 75 ns.

A loop's running time depends heavily on which of the two limits it. Suppose a program reads $2^20$ blocks of 64 bytes, or 64 MiB in total. A 64-byte block is called a _cache line_, and it is the unit in which data moves between DRAM and the caches. Assume that each load from DRAM takes 75 ns and that the memory can sustain 60 GB/s.

First, let the blocks be nodes of a linked list scattered through memory, each holding the address of the next. The core cannot request node $k + 1$ until node $k$ arrives, so the waits add up:

$ T_"chase" = 2^20 times 75 "ns" approx 78.6 "ms" $

This loop receives about 0.85 GB/s, less than 2 percent of what the memory could deliver. Now put the same 64 MiB in one contiguous array. The hardware can predict the coming addresses and keep dozens of requests in flight, so bandwidth sets the time:

$ T_"stream" = (64 "MiB") / (60 "GB/s") approx 1.12 "ms" $

The array finishes about 70 times sooner. Both loops read the same number of bytes from the same DRAM, and each load has the same latency. They differ in how many requests overlap.

The 60 GB/s here is a sustained rate. Data sheets advertise a higher peak, and this paper assumes that a streaming loop reaches 65 to 85 percent of it.

== Memory across today's machines

This paper refers to three machine layouts. They differ in where the DRAM sits and what a request crosses to reach it, which determines when data must be copied and which loads take a longer path.

=== Multi-core CPUs and NUMA

Figure 1.1 shows a server whose cores are divided into two groups. Each core has private L1 and L2 caches, and the cores in a group share an L3 cache. Each group also has its own DRAM, here fifth-generation double data rate memory (DDR5), and its own memory controller, the circuit that turns loads and stores into DRAM commands. A desktop processor usually has one such group and two memory channels. A server socket has eight to twelve channels.

#figure(
  align(center)[
    #box(width: 222pt, height: 112pt)[
      // Node 0: cores and caches above their memory controller
      #place(top + left, dx: 42pt, dy: 4pt, mp-block(62pt, 24pt, mp-cpu, [CPU Node 0], sub: [Cores · L1/L2/L3], font-size: 7.4pt))
      #place(top + left, dx: 42pt, dy: 31pt, mp-block(62pt, 15pt, mp-ctrl, [Memory Ctrl], font-size: 7.2pt))
      // Node 1
      #place(top + left, dx: 124pt, dy: 4pt, mp-block(62pt, 24pt, mp-cpu, [CPU Node 1], sub: [Cores · L1/L2/L3], font-size: 7.4pt))
      #place(top + left, dx: 124pt, dy: 31pt, mp-block(62pt, 15pt, mp-ctrl, [Memory Ctrl], font-size: 7.2pt))

      // Link between nodes
      #mp-harrow(104pt, 16pt, 124pt, both: true)

      // DRAM attached to each node
      #mp-harrow(29pt, 38.5pt, 42pt, both: true)
      #place(top + left, dx: 0pt, dy: 33pt, text(font: "Libertinus Serif", size: 8.2pt, weight: "bold")[DDR5])
      #mp-harrow(186pt, 38.5pt, 199pt, both: true)
      #place(top + left, dx: 201pt, dy: 33pt, text(font: "Libertinus Serif", size: 8.2pt, weight: "bold")[DDR5])

      // Device links below both nodes
      #mp-varrow(73pt, 46pt, 66pt, both: true)
      #mp-varrow(155pt, 46pt, 66pt, both: true)
      #place(top + left, dx: 56pt, dy: 66pt, mp-block(116pt, 22pt, mp-cache, [PCIe Device Links], sub: [Direct memory access (DMA)], font-size: 7.3pt))

      // Drives and network cards
      #mp-harrow(41pt, 77pt, 56pt, both: true)
      #place(top + left, dx: 15pt, dy: 71.5pt, text(font: "Libertinus Serif", size: 8pt, weight: "bold")[NVMe])
      #mp-harrow(172pt, 77pt, 187pt, both: true)
      #place(top + left, dx: 190pt, dy: 71.5pt, text(font: "Libertinus Serif", size: 8pt, weight: "bold")[Network])

      #place(top + left, dx: 31pt, dy: 97pt, box(width: 166pt, align(center, text(font: "Libertinus Serif", size: 7.3pt, style: "italic", fill: ink-muted)[NUMA: remote DRAM is reached over the node link])))
    ]
  ],
  kind: image,
  caption: [Two-node server with DRAM attached to each node.],
) <fig-cpu-numa>

Any core can load from any of this DRAM. When a core in node 0 reads DRAM attached to node 1, the request crosses the link between the nodes, which adds latency and uses the link's limited bandwidth. This arrangement is called _Non-Uniform Memory Access_ (NUMA), and each group of cores with its nearby DRAM is a _NUMA node_. A thread that moves from one node to the other can slow down with no change to its code or data.

Drives and network cards attach through Peripheral Component Interconnect Express (PCIe) and use DMA to move data to and from the same DRAM.

=== Unified-memory systems

Phones, tablets, and many laptops put CPU cores, GPU cores, and a neural accelerator on one chip, behind a shared cache and a single pool of DRAM (Figure 1.2). The DRAM is usually a low-power type soldered close to the processor.

#figure(
  align(center)[
    #box(width: 218pt, height: 112pt)[
      // Compute engines on one chip
      #place(top + left, dx: 22pt, dy: 4pt, mp-block(52pt, 22pt, mp-cpu, [CPU Cores], sub: [L1 · L2], font-size: 7.3pt))
      #place(top + left, dx: 83pt, dy: 4pt, mp-block(52pt, 22pt, mp-cpu, [GPU Cores], sub: [SRAM], font-size: 7.3pt))
      #place(top + left, dx: 144pt, dy: 4pt, mp-block(52pt, 22pt, mp-cpu, [Neural], sub: [SRAM], font-size: 7.3pt))

      // Every engine reaches memory through the same cache
      #mp-varrow(48pt, 26pt, 39pt, both: true)
      #mp-varrow(109pt, 26pt, 39pt, both: true)
      #mp-varrow(170pt, 26pt, 39pt, both: true)
      #place(top + left, dx: 22pt, dy: 39pt, mp-block(174pt, 18pt, mp-cache, [Shared Cache], font-size: 7.6pt))

      // Memory controllers
      #mp-varrow(109pt, 57pt, 69pt, both: true)
      #place(top + left, dx: 22pt, dy: 69pt, mp-block(174pt, 16pt, mp-ctrl-dark, [Memory Controllers], text-color: white, font-size: 7.3pt))

      // Soldered DRAM packages forming one pool
      #mp-varrow(58pt, 85pt, 98pt, both: true)
      #mp-varrow(160pt, 85pt, 98pt, both: true)
      #place(top + left, dx: 14pt, dy: 100pt, box(width: 88pt, align(center, text(font: "Libertinus Serif", size: 7.8pt, weight: "bold")[Low-Power DRAM])))
      #place(top + left, dx: 116pt, dy: 100pt, box(width: 88pt, align(center, text(font: "Libertinus Serif", size: 7.8pt, weight: "bold")[Low-Power DRAM])))
    ]
  ],
  kind: image,
  caption: [Unified-memory chip with one pool of DRAM.],
) <fig-soc-uma>

A CPU thread can fill a buffer in this pool and hand the GPU its address, with no copy in between. The CPU and GPU also share the pool's bandwidth, so heavy use by one slows the other. Capacity is usually fixed when the machine is built. A workload that outgrows it has to shrink its data, process it in pieces, or move to a larger machine.

=== Discrete GPUs and accelerators

A discrete GPU has memory of its own (Figure 1.3). Data-center models usually use High Bandwidth Memory (HBM), stacks of DRAM placed beside the processor and joined to it by thousands of short wires. That connection carries terabytes per second, enough to feed a hundred or more compute blocks working in parallel.

#figure(
  align(center)[
    #box(width: 222pt, height: 98pt)[
      // Host CPU and its RAM
      #place(top + left, dx: 10pt, dy: 38pt, mp-block(56pt, 26pt, mp-cpu, [Host CPU], sub: [Memory Ctrl], font-size: 7.4pt))
      #mp-varrow(38pt, 64pt, 80pt, both: true)
      #place(top + left, dx: 14pt, dy: 82pt, box(width: 48pt, align(center, text(font: "Libertinus Serif", size: 8.2pt, weight: "bold")[Host RAM])))

      // Narrow link between host and accelerator
      #mp-harrow(66pt, 51pt, 104pt, both: true)
      #place(top + left, dx: 67pt, dy: 31pt, box(width: 36pt, align(center, text(font: "Libertinus Serif", size: 6.8pt, weight: "bold")[PCIe or])))
      #place(top + left, dx: 67pt, dy: 39pt, box(width: 36pt, align(center, text(font: "Libertinus Serif", size: 6.8pt, weight: "bold")[Host Link])))

      // Accelerator chip
      #place(top + left, dx: 104pt, dy: 8pt, mp-block(70pt, 24pt, mp-cpu, [Compute Cores], sub: [Registers · SRAM], font-size: 7.2pt))
      #mp-varrow(139pt, 32pt, 43pt, both: true)
      #place(top + left, dx: 104pt, dy: 43pt, mp-block(70pt, 16pt, mp-cache, [Shared L2 Cache], font-size: 7.2pt))
      #mp-varrow(139pt, 59pt, 70pt, both: true)
      #place(top + left, dx: 104pt, dy: 70pt, mp-block(70pt, 15pt, mp-ctrl, [Memory Ctrl], font-size: 7.2pt))

      // Stacked memory beside the accelerator
      #mp-harrow(174pt, 77.5pt, 189pt, both: true)
      #place(top + left, dx: 191pt, dy: 71.5pt, text(font: "Libertinus Serif", size: 8.3pt, weight: "bold")[HBM])
    ]
  ],
  kind: image,
  caption: [Discrete GPU with HBM and a link to the host.],
) <fig-gpu-hbm>

Data in the host's DRAM has to cross a much narrower link first. Suppose the GPU needs a 16 GB array, the PCIe link carries 64 GB/s, and HBM delivers 3 TB/s. The copy takes 0.25 s, while one pass over the array in HBM takes about 5 ms. The copy costs as much as 47 passes, so moving the work to the GPU pays off only when it saves more than that quarter of a second, usually by reusing the data many times. Some servers replace PCIe with a faster link that shortens the copy, although it remains several times slower than HBM.

== Document structure and scope

This paper is for people who write software and can read a little C. It assumes no background in hardware.

The discussion starts with memory chips and the caches that hide their delay, then explains how the addresses a program uses are mapped to physical memory. It goes on to what changes when several cores share data, how the operating system manages memory and files, and how GPUs differ from CPUs. The longest part applies those ideas to data layout, loops, allocation, and concurrency. Readers who want the software techniques first can begin there (Section 8) and look up the hardware as they need it. The last part covers tools that measure where a running program waits.

Operating-system details describe Linux. The hardware behaves the same under other systems, but their system calls, defaults, and tools differ.

Numbers such as the 75 ns load and the 4 GHz core are assumptions chosen to keep the arithmetic easy to follow. Real machines vary, so measure yours before relying on a specific value.#footnote[The title follows David Goldberg's "What Every Computer Scientist Should Know About Floating-Point Arithmetic" and Ulrich Drepper's 2007 "What Every Programmer Should Know About Memory". This paper was written from scratch for 2026 hardware and Linux.]
