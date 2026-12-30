#import "../memfig.typ": *

= GPU and Accelerator Memory

General-purpose CPUs spend most of their silicon budget hiding memory latency for a handful of threads through large caches, speculative execution, and deep reorder buffers. Graphics processors and AI accelerators invert that design, replacing large per-thread caches with massive register files and thousands of resident hardware threads that keep terabytes per second of stacked memory busy.

== Warps, occupancy, and hiding 400-cycle loads <sec-warps-occupancy>

A load that reaches High Bandwidth Memory (HBM) takes roughly 400 cycles in our reference GPU model, and published microbenchmarks measure 566 cycles on an NVIDIA A100 and 656 cycles on an H800 @luo-hopper-2025. Yet a GPU compute unit has no out-of-order reorder window large enough to hide hundreds of cycles for one thread; it hides latency by switching across dozens of ready thread groups on every clock cycle.

GPUs execute threads in lockstep groups executing one shared instruction stream across parallel lanes: 32-lane _warps_ on NVIDIA Streaming Multiprocessors (SMs) @nvidia-cuda and 64-lane _wavefronts_ on AMD CDNA compute units (32 or 64 lanes on RDNA) @amd-rocm. Unlike a CPU thread switch that spills registers to a stack in RAM, every resident warp keeps its entire live register state inside a huge on-chip register file for the lifetime of its thread block, so switching from a stalled warp to a ready warp costs zero cycles (@fig-warp-issue) @nvidia-cuda.

#figure(
  mf-canvas(240pt, 108pt)[
    // Lane labels
    #mf-at(2pt, 14pt, text(size: 7pt, weight: "bold")[Warp 0])
    #mf-at(2pt, 36pt, text(size: 7pt, weight: "bold")[Warp 1])
    #mf-at(2pt, 58pt, text(size: 7pt, weight: "bold")[Warp 2])
    #mf-at(2pt, 80pt, text(size: 7pt, weight: "bold", fill: mf-accent)[Warp 3])

    // Time axis header
    #mf-at(44pt, 0pt, box(width: 192pt, align(center, text(size: 6.8pt, fill: mf-muted)[Clock cycles on one compute unit (0-cycle warp switch)])))

    // Warp 0: load then long HBM wait
    #mf-at(44pt, 11pt, mf-node(36pt, 16pt, [LD], neutral: true, font-size: 6.5pt))
    #mf-at(80pt, 11pt, rect(width: 156pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.3pt, style: "italic", fill: mf-muted)[waiting on 400-cycle HBM load])))

    // Warp 1: load at cycle 1 then wait
    #mf-at(80pt, 33pt, mf-node(36pt, 16pt, [LD], neutral: true, font-size: 6.5pt))
    #mf-at(116pt, 33pt, rect(width: 120pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.3pt, style: "italic", fill: mf-muted)[waiting on HBM])))

    // Warp 2: load at cycle 2 then wait
    #mf-at(116pt, 55pt, mf-node(36pt, 16pt, [LD], neutral: true, font-size: 6.5pt))
    #mf-at(152pt, 55pt, rect(width: 84pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.3pt, style: "italic", fill: mf-muted)[waiting on HBM])))

    // Warp 3: ready compute filling execution units (accented)
    #mf-at(152pt, 77pt, mf-node(84pt, 16pt, [FMA / ALU ready], accent: true, font-size: 6.6pt))

    #mf-at(0pt, 98pt, box(width: 240pt, align(center, text(size: 6.3pt, fill: mf-muted)[All warps keep registers on chip; enough resident warps hide HBM latency])))
  ],
  kind: image,
  caption: [Zero-cost warp switching on one GPU compute unit: while Warps 0 through 2 wait on multi-hundred-cycle memory loads, Warp 3 (accented) issues arithmetic immediately from its on-chip registers @nvidia-cuda.],
) <fig-warp-issue>

Little's Law sets the exact concurrency required to saturate memory (@sec-littles-law) @little-1961. Our reference GPU pairs 100 compute units at 1.5 GHz with #box[3 TB/s] of HBM at 400 cycles (267 ns). Filling #box[3 TB/s] across 267 ns requires 800,000 bytes in flight chip-wide, or 8,000 bytes (roughly 63 warp loads of 128 bytes) per compute unit. Real hardware shifts the latency higher yet often needs fewer warps per SM because per-SM bandwidth is narrower: combining Luo et al.'s measured global-memory latencies and sustained bandwidths with boost clocks gives roughly 48 resident warps out of 64 on an H800 (374 ns), 41 of 64 on an A100 40 GB (401 ns), and 13 of 48 on an RTX 4090 (227 ns) @luo-hopper-2025.

Resident warps per compute unit are bounded by two fixed on-chip resources: the hardware warp slot cap (64 warps per SM on NVIDIA compute capabilities 8.0, 9.0, and 10.0; 48 warps on 8.6, 8.9, and Blackwell 12.x consumer parts such as the 70-SM RTX 5070 Ti @nvidia-cuda @nvidia-rtx-blackwell) and the fixed register file. Across listed NVIDIA compute capabilities, each SM holds 64K 32-bit registers (256 KiB total, capped at 255 registers per thread @nvidia-cuda; AMD MI300X provides a 512 KiB vector register file per compute unit @amd-rocm). Doubling register consumption per thread halves _occupancy_, the number of warps that fit simultaneously on each SM (@tab-occupancy).

#figure(
  {
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto),
      align: (right, right, right),
      stroke: none,
      inset: (x: 4pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Regs / thread], [Resident warps / SM], [Model bandwidth]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [32], [64], [3.00 TB/s],
      [64], [32], [1.54 TB/s],
      [128], [16], [0.77 TB/s],
      [256 (cap 255)], [8], [0.38 TB/s],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Reference GPU occupancy trade-off (256 KiB register file per SM, one 128-byte load in flight per warp, 62.5 warps required for 3.0 TB/s; real CUDA hardware caps threads at 255 registers @nvidia-cuda).],
) <tab-occupancy>

That fixed register file sets a sharp stopping rule for kernel fusion. Combining two simple memory-bound kernels, such as scaling an array and clipping it, eliminates writing and reading back the intermediate array, cutting memory traffic in half (from 341 µs to 171 µs in our model). Fusing deeper pipelines, however, keeps more intermediate values live in registers at once. Once register usage forces occupancy below the latency-hiding knee, or pushes the compiler (or `-maxrregcount`) to spill registers into thread-local memory, performance falls back: by default, local memory resides in device memory at full global-memory latency and bandwidth @nvidia-cuda (CUDA 13.0 introduced opt-in spilling into shared memory via `enable_smem_spilling`, disabled by default @nvidia-smem-spill). Fuse GPU kernels until registers limit occupancy, verify occupancy and spill counts after each merge, and stop before spilling trades one memory pass for another.

== Sectors, coalescing, and scratchpad banks <sec-sectors-scratchpad>

When a 32-lane warp reads 32 four-byte floats spaced 32 bytes apart, the program uses 128 bytes while device memory transfers 1,024 bytes, throwing away 87.5 percent of peak HBM bandwidth before the arithmetic units touch a single number.

NVIDIA GPUs transfer global memory in minimum 32-byte units: the CUDA Programming Guide calls them 32-byte memory transactions @nvidia-cuda, and Nsight Compute defines each 32-byte unit as one _sector_, with four sectors forming one 128-byte L1 or L2 cache line @nvidia-nsight. Why not fetch only the exact four bytes each lane requested? HBM and GDDR bursts transfer at least 32 bytes per transaction on the bus, and routing 32 independent 4-byte requests would multiply tag storage and crossbar area across every memory partition.

Hardware therefore combines all 32 lanes' addresses within one warp into the minimal set of touched 32-byte sectors, a step called _coalescing_ (@fig-coalescing):

- If all 32 lanes read the same 4-byte word, one 32-byte sector serves the entire warp.
- If 32 lanes read 32 consecutive, 128-byte-aligned floats, four sectors (128 bytes) serve the warp at 100 percent utilization; shifting that contiguous read off a 32-byte boundary touches five sectors instead @nvidia-cuda-bpg.
- If 32 lanes stride by 32 bytes or more (such as reading one field from a large array of structures), each lane hits a separate sector, moving 32 sectors (1,024 bytes) to deliver 128 useful bytes (12.5 percent efficiency) @nvidia-cuda.

#figure(
  mf-canvas(240pt, 118pt)[
    // Top: Coalesced (4 sectors = 128 B, 100% used)
    #mf-at(0pt, 0pt, text(size: 7.2pt, weight: "bold")[Coalesced: 32 lanes read consecutive floats (4 sectors = 128 B)])
    #for s in range(4) {
      let sx = 4pt + s * 58pt
      mf-at(sx, 13pt, rect(width: 54pt, height: 20pt, fill: mf-bg-neutral, stroke: 0.6pt + mf-stroke, align(center + horizon)[
        #text(size: 6.5pt, weight: "bold")[Sector #s]
        #linebreak()
        #text(size: 6pt, fill: mf-muted)[32 B · 8 lanes]
      ]))
    }
    #mf-at(4pt, 36pt, text(size: 6.3pt, fill: mf-muted)[128 bytes fetched, 128 bytes used (100% bus efficiency)])

    // Divider
    #place(top + left, line(start: (4pt, 50pt), end: (236pt, 50pt), stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt))))

    // Bottom: Strided (32 sectors = 1,024 B, 87.5% wasted)
    #mf-at(0pt, 56pt, text(size: 7.2pt, weight: "bold")[Strided (≥ 32 B): each lane touches a distinct sector (32 sectors)])
    #for s in range(4) {
      let sx = 4pt + s * 58pt
      mf-at(sx, 69pt, rect(width: 11pt, height: 20pt, fill: mf-bg-neutral, stroke: 0.6pt + mf-stroke, align(center + horizon, text(size: 5.8pt, weight: "bold")[4B])))
      mf-at(sx + 11pt, 69pt, rect(width: 43pt, height: 20pt, fill: mf-accent-fill, stroke: 0.6pt + mf-accent, align(center + horizon, text(size: 6pt, fill: mf-accent)[28 B unused])))
    }
    #mf-at(4pt, 93pt, text(size: 6.3pt, fill: mf-accent)[... × 32 sectors: 1,024 bytes fetched, 896 bytes discarded (12.5% efficiency)])
  ],
  kind: image,
  caption: [Warp memory coalescing across 32-byte sectors: contiguous 4-byte reads fill four sectors completely, whereas a 32-byte stride fetches 32 sectors and wastes 28 bytes (accented) in every one @nvidia-cuda @nvidia-nsight.],
) <fig-coalescing>

When an algorithm must transpose a tile or reuse inputs across threads in a block, GPUs avoid repeated L2 and HBM traffic through fast on-chip _shared memory_ (called Local Data Share on AMD GPUs), an explicitly managed SRAM scratchpad sitting beside L1 (@tab-accelerator-storage). Published microbenchmarks by Luo et al. place shared-memory latency at 29.0 cycles on A100 and H800 (and 30.1 cycles on RTX 4090) with roughly 128 bytes per clock per SM of throughput, matching our reference GPU's #box[19 TB/s] aggregate scratchpad bandwidth, compared with 203 to 502 cycles for two-partition L2 hits and 566 to 656 cycles for global memory @luo-hopper-2025.

#figure(
  {
    set text(size: 7.9pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto, auto),
      align: (left, right, right, right),
      stroke: none,
      inset: (x: 2.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([GPU tier], [Model size], [Model / pub. cyc], [Model BW]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Registers / SM], [256 KiB], [1 / —], [—],
      [Scratchpad / SM], [128 KiB], [30 / 29–30], [19 TB/s],
      [L2 cache], [48 MiB], [200 / 203–502], [6 TB/s],
      [HBM / Global], [80 GiB], [400 / 566–656], [3 TB/s],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Reference GPU storage hierarchy alongside published pointer-chase cycle ranges on NVIDIA A100, H800 PCIe (HBM2e), and RTX 4090 @luo-hopper-2025.],
) <tab-accelerator-storage>

Scratchpad SRAM delivers 128 bytes per clock only when lanes spread across its internal banks. NVIDIA shared memory divides consecutive 4-byte words across 32 banks @nvidia-cuda (AMD Local Data Share uses 32 banks on CDNA 1 through 3 and 64 banks on CDNA 4 and RDNA 2 through 4 @amd-rocm). If every lane reads the exact same 4-byte word, hardware broadcasts it in one cycle without conflict. If 32 lanes read a column of `float tmp[32][32]`, however, every element `tmp[row][0]` sits 32 words apart and hits Bank 0, causing a 32-way bank conflict that serializes the read across 32 cycles @nvidia-cuda. That failure is the scratchpad counterpart of power-of-two L1 set conflicts in @sec-vipt-strides, and the fix is identical: declaring `float tmp[32][33]` adds 128 bytes of padding (3.1 percent), shifting each row by one bank so every column read hits 32 distinct banks in one cycle.

== Rooflines and arithmetic intensity <sec-roofline>

A 16-bit matrix-vector product on our reference GPU uses half a percent of the chip's arithmetic capacity; doubling the number of compute units without widening HBM bandwidth leaves its run time unchanged.

Williams, Waterman, and Patterson's _Roofline model_ predicts whether a kernel is capped by memory bandwidth or compute throughput using a single ratio @williams-2009. Williams et al. define _operational intensity_ as arithmetic operations per byte transferred to and from DRAM after cache filtering, whereas Austin et al.'s accelerator guide uses _arithmetic intensity_ for operations per byte moved from HBM @austin-2025. Plotting attainable performance against intensity yields two intersecting ceilings (@fig-gpu-roofline): a slanted bandwidth roof ($I times "BW"$) on the left and a flat compute peak on the right. The corner where they meet is the _ridge point_:

$ I_"ridge" = "Peak compute" / "Memory bandwidth" $

On our reference GPU, $600 "TFLOP/s" / 3 "TB/s" = 200$ operations per byte. Real datacenter accelerators sit in the same range or higher: an NVIDIA A100 40 GB (312 dense FP16 TFLOP/s over #box[1.555 TB/s]) lands at 201 operations per byte @nvidia-a100, and an H100 SXM (989 dense FP16 TFLOP/s over #box[3.35 TB/s] of HBM3) climbs to 295 operations per byte @nvidia-h100 @austin-2025. Even as HBM3E raises H200 bandwidth to #box[4.8 TB/s] (with Micron HBM3E stacks delivering over #box[1.2 TB/s] across 1,024 pins per stack @nvidia-h200 @micron-hbm3e), tensor-core arithmetic continues outpacing off-chip wires.

#figure(
  mf-plot(
    (
      (label: [Model GPU (3 TB/s)], points: ((0.5, 1.5), (1, 3), (10, 30), (100, 300), (200, 600), (1000, 600)), accent: true, label-at: 3, label-pos: "left"),
      (label: [A100 40 GB (1.41 TB/s)], points: ((0.5, 0.70), (1, 1.41), (10, 14.1), (100, 140.7), (222, 312), (1000, 312)), dash: "dashed", label-at: 2, label-pos: "right"),
    ),
    x-label: [Arithmetic intensity (ops / byte, log scale)],
    y-label: [TFLOP/s (log scale)],
    knees: (
      (x: 1, label: [MatVec (1)]),
      (x: 200, label: [Ridge (200)]),
    ),
    width: 240pt,
    height: 128pt,
    x-log: true,
    y-log: true,
    x-range: (0.4, 1200),
    y-range: (0.5, 900),
    x-ticks: ((1, [1]), (10, [10]), (100, [100]), (1000, [1000])),
    y-ticks: ((1, [1]), (10, [10]), (100, [100]), (600, [600])),
  ),
  kind: image,
  caption: [GPU roofline comparing our reference GPU model (accented, 600 TFLOP/s peak) against an NVIDIA A100 40 GB (312 TFLOP/s) using the 1,407.2 GB/s global bandwidth measured by Luo et al. @luo-hopper-2025 @nvidia-a100 @williams-2009.],
) <fig-gpu-roofline>

Matrix-vector multiplication on 16-bit weights reads two bytes per weight and executes two floating-point operations (multiply and add), giving an intensity of 1.0 operation per byte: 200 times below our ridge point, capping the kernel at #box[3 TFLOP/s] (0.5 percent of peak compute). Batching $B$ input vectors across a $D times F$ weight layer lifts intensity to $B D F / (B D + D F + B F)$, rising roughly linearly with $B$ while $B << D, F$ @austin-2025. For $D = F = 4,096$, crossing the 200 operations-per-byte ridge requires roughly $B = 222$ tokens in parallel, after which per-request state (such as attention key-value caches) eventually introduces its own bandwidth limit.

Always draw a roofline from _measured_ bandwidth rather than brochure pin rates. In Luo et al.'s 5-read, 1-write stream test, sustained global bandwidth reached #box[1,861.5 GB/s] out of #box[2,039 GB/s] on H800 PCIe (91 percent), #box[1,407.2 GB/s] out of #box[1,555 GB/s] on A100 40 GB (90 percent), and #box[929.8 GB/s] out of #box[1,008 GB/s] on RTX 4090 (92 percent) @luo-hopper-2025. A kernel sitting well below the bandwidth slope still leaves large gains on the table: falling underneath the slanted roof means memory traffic is being wasted on uncoalesced sectors, low occupancy, or unnecessary intermediate writes, and fixing those moves the kernel up toward the bandwidth ceiling long before it approaches the compute ridge.

== Host links, pinned transfers, and unified memory <sec-host-links-uma>

A fused kernel that runs in 171 µs on a discrete GPU waits on a 4.0 ms PCIe copy for its 256 MB input batch at #box[64 GB/s], leaving compute responsible for just 4.1 percent of wall time.

PCIe 5.0 x16 specifies #box[64 GB/s] per direction of raw signaling @nvidia-hopper-depth (#box[63.0 GB/s] after 128b/130b line coding). Actual DMA payload bandwidth drops further under link-layer framing and 24-byte Transaction Layer Packet write headers per 256-byte write: scaling Neugebauer et al.'s Gen3 PCIe measurements puts Gen5 payload near a modelled #box[53 GB/s] @neugebauer-2018 (NVIDIA's CUDA optimization guide measured roughly #box[12 GB/s] pinned out of #box[16 GB/s] raw on PCIe Gen3 x16 @nvidia-cuda-bpg).

Host memory allocation controls whether even that payload rate is reachable. Copying from ordinary pageable memory forces the CUDA runtime to copy data into a driver-managed pinned staging buffer before initiating DMA, and causes `cudaMemcpyAsync` to fall back to synchronous execution @nvidia-cuda @nvidia-cuda-runtime. Allocating pinned host buffers (`cudaMallocHost`) removes the staging copy and enables asynchronous overlap, though pinning is heavyweight and removes pages from the operating system's reclaimable pool @nvidia-cuda-runtime. Alternating two pinned buffers across independent streams overlaps kernel execution on batch $i$ with transferring batch $i + 1$ (@fig-double-buffer); even then, double-buffering hides compute behind transfer time and can never finish faster than the host link itself.

#figure(
  mf-canvas(240pt, 102pt)[
    #mf-at(2pt, 16pt, text(size: 7pt, weight: "bold")[PCIe H→D])
    #mf-at(2pt, 46pt, text(size: 7pt, weight: "bold")[GPU SM])
    #mf-at(2pt, 74pt, text(size: 7pt, weight: "bold")[PCIe D→H])

    // H->D transfers (accented bottleneck setting the interval)
    #mf-at(48pt, 12pt, mf-node(60pt, 18pt, [Buf A in], accent: true, font-size: 6.7pt))
    #mf-at(108pt, 12pt, mf-node(60pt, 18pt, [Buf B in], accent: true, font-size: 6.7pt))
    #mf-at(168pt, 12pt, mf-node(60pt, 18pt, [Buf A in], accent: true, font-size: 6.7pt))

    // GPU compute hidden underneath
    #mf-at(108pt, 42pt, mf-node(26pt, 18pt, [K(A)], neutral: true, font-size: 6.5pt))
    #mf-at(168pt, 42pt, mf-node(26pt, 18pt, [K(B)], neutral: true, font-size: 6.5pt))

    // D->H copy back overlapped
    #mf-at(134pt, 70pt, mf-node(46pt, 18pt, [Buf A out], font-size: 6.5pt))
    #mf-at(194pt, 70pt, mf-node(42pt, 18pt, [Buf B out], font-size: 6.5pt))

    #mf-at(0pt, 92pt, box(width: 240pt, align(center, text(size: 6.3pt, fill: mf-muted)[Overlap hides short kernels; PCIe transfer (accented) still sets cadence])))
  ],
  kind: image,
  caption: [Double-buffering two pinned host buffers across streams overlaps GPU execution with transfers, yet when transfer time dominates, the host link (accented) still determines wall time @nvidia-cuda.],
) <fig-double-buffer>

If unified memory eliminates host-to-device copies completely, why build discrete GPU cards at all? Single-pool unified memory removes the copy and keeps the contention, whereas discrete memory does the reverse. On Host A (Apple M3 Pro), CPU and GPU draw from one shared LPDDR5 pool with a published peak of #box[150 GB/s] @apple-m3-pro-specs: Metal buffers default to `MTLStorageModeShared` so CPU and GPU access the same memory with zero copying (`MTLStorageModePrivate` restricts buffers to the GPU @apple-metal), yet heavy CPU traffic directly steals bandwidth from concurrent GPU kernels. (Coherent datacenter modules such as NVIDIA Grace Hopper occupy a middle ground, sharing one page table across physically distinct pools: Schieffer et al. measured #box[3.4 TB/s] on HBM3, #box[486 GB/s] on host LPDDR5X, and #box[375 GB/s] to-device / #box[297 GB/s] to-host over NVLink-C2C @schieffer-2024.)

Comparing total time settles when a discrete card wins over a single shared pool. An RTX 5070 Ti supplies #box[896 GB/s] of dedicated GDDR7 behind a PCIe 5.0 x16 link @nvidia-rtx-blackwell. Reading a buffer in GDDR7 equals one raw #box[64 GB/s] copy after $896 / 64 = 14$ reads, yet discrete execution (one PCIe copy plus $k$ GDDR7 reads) already beats $k$ reads from Host A's #box[150 GB/s] shared pool once:

$ k > (1 / "BW"_"link") / (1 / "BW"_"unified" - 1 / "BW"_"device") $

Substituting #box[150 GB/s], #box[896 GB/s], and #box[64 GB/s] raw gives a break-even of just $k approx 2.8$ reads (rising to $k approx 3.4$ reads at our modelled #box[53 GB/s] PCIe payload, or dropping to $k approx 2.5$ reads for an H100 SXM at #box[3.35 TB/s] @nvidia-h100). Reused neural-network weights and multi-step iterative solvers easily clear that bar and favor discrete memory; single-pass streaming transforms where each byte is read once favor a shared pool. Choose by counting how many times the GPU rereads each byte, and ignore the phrase "zero-copy" on its own.

Hardware pipelines on both CPUs and GPUs can execute only the memory instructions that compilers and runtimes actually emit. Even a cache-friendly loop collapses to scalar reloads or burns milliseconds in garbage-collection scans whenever pointer aliasing or pointer-heavy object layouts prevent optimization, the subject of @sec-provenance.
