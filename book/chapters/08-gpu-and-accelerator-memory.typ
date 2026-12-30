#import "../memfig.typ": *

= GPU and Accelerator Memory

General-purpose CPUs spend most of their silicon budget hiding memory latency for a handful of threads through large caches, speculative execution, and deep reorder buffers. Graphics processors and AI accelerators invert that design, replacing large per-thread caches with massive register files and thousands of resident hardware threads that keep terabytes per second of stacked memory busy.

== Warps, occupancy, and hiding 400-cycle loads <sec-warps-occupancy>

A load that reaches High Bandwidth Memory (HBM) takes roughly 400 cycles in our reference GPU model, and published measurements reach 566 cycles on an NVIDIA A100 and 656 cycles on an H800 @luo-hopper-2025. Yet a GPU compute unit has no out-of-order reorder window large enough to hide hundreds of cycles for one thread; it hides latency by switching across dozens of ready thread groups on every clock cycle.

GPUs execute threads in lockstep groups sharing one instruction stream across parallel lanes: 32-lane _warps_ on NVIDIA Streaming Multiprocessors (SMs) @nvidia-cuda and 64-lane _wavefronts_ on AMD CDNA compute units @amd-rocm.#footnote[AMD RDNA consumer GPUs support both 32-lane and 64-lane wavefront execution modes @amd-rocm.] Unlike a CPU thread switch that spills registers to a stack in RAM, every resident warp keeps its entire live register state inside a huge on-chip register file for the lifetime of its thread block, so switching from a stalled warp to a ready warp costs zero cycles (@fig-warp-issue) @nvidia-cuda.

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

Little's Law sets the average request concurrency required to saturate memory (@sec-littles-law) @little-1961. Our reference GPU pairs 100 compute units at 1.5 GHz with #box[3 TB/s] of HBM at 400 cycles, or 267 ns. Filling #box[3 TB/s] across 267 ns requires 800,000 bytes in flight chip-wide, or 8,000 bytes (62.5 outstanding 128-byte requests) per compute unit. How many resident warps supply those requests depends on the kernel: a warp that issues four independent loads needs fewer peers than one blocked on a single load. On real cards, per-SM bandwidth is narrower than our 30 GB/s model, so even though global-memory latency is higher, one-load-per-warp estimates still fit well inside the warp cap: roughly 48 of 64 warps on an H800, 41 of 64 on an A100, and 13 of 48 on an RTX 4090 @luo-hopper-2025.#footnote[Derived from measured global-memory latencies and sustained bandwidths reported by Luo et al. (374 ns on H800, 401 ns on A100 40 GB, and 227 ns on RTX 4090) paired with boost clocks @luo-hopper-2025.]

Resident warps per compute unit are bounded by two fixed on-chip resources: the hardware warp slot limit and the register file. Across current NVIDIA architectures, each SM provides 64K 32-bit registers, or 256 KiB in total, shared across all resident warps @nvidia-cuda.#footnote[NVIDIA supports 64 resident warps per SM on datacenter compute capabilities 8.0, 9.0, and 10.0, and 48 warps on 8.6, 8.9, and Blackwell 12.x consumer parts such as the 70-SM RTX 5070 Ti, capping each thread at 255 registers @nvidia-cuda @nvidia-rtx-blackwell. AMD MI300X provides a 512 KiB vector register file per compute unit @amd-rocm.] When registers are the binding resource, doubling register consumption per thread halves _occupancy_, the number of warps that fit simultaneously on each SM (@tab-occupancy).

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

That fixed register file sets a sharp stopping rule for kernel fusion. Combining two simple memory-bound kernels on a 256 MB float array, such as scaling every value and clipping it (@sec-case-gpu-pipeline), eliminates writing and reading back the 256 MB temporary array: total HBM traffic drops from 1,024 MB to 512 MB, cutting kernel time in half from 341 µs to 171 µs in our #box[3 TB/s] model. Fusing deeper pipelines, however, keeps more intermediate values live in registers at once. Once register pressure forces occupancy below the latency-hiding knee, or pushes the compiler to spill registers into thread-local memory, performance falls back: by default, local memory resides in device memory at full global-memory latency and bandwidth @nvidia-cuda.#footnote[Forcing register caps with `-maxrregcount` can trigger the same spills. CUDA 13.0 introduced opt-in spilling into shared memory via `enable_smem_spilling`, disabled by default @nvidia-smem-spill.] Fuse GPU kernels until registers limit occupancy, verify occupancy and spill counts after each merge, and stop before spilling trades one memory pass for another.

== Sectors, coalescing, and scratchpad banks <sec-sectors-scratchpad>

When a 32-lane warp reads 32 four-byte floats spaced 32 bytes apart, the program uses 128 bytes while device memory transfers 1,024 bytes, throwing away 87.5 percent of peak HBM bandwidth before the arithmetic units touch a single number.

NVIDIA GPUs transfer global memory in minimum 32-byte units: the CUDA Programming Guide calls them 32-byte memory transactions @nvidia-cuda, and Nsight Compute defines each 32-byte unit as one _sector_, with four sectors forming one 128-byte L1 or L2 cache line @nvidia-nsight. Why not fetch only the exact four bytes each lane requested? HBM and GDDR bursts transfer at least 32 bytes per transaction on the bus, and routing 32 independent 4-byte requests would multiply tag storage and crossbar area across every memory partition.

Hardware combines all 32 lanes' addresses within one warp into the minimal set of touched 32-byte sectors, a step called _coalescing_ (@fig-coalescing):

- If all 32 lanes read the same 4-byte word, one 32-byte sector serves the entire warp.
- If 32 lanes read 32 consecutive, 128-byte-aligned floats, four sectors (128 bytes) serve the warp at 100 percent utilization; shifting that contiguous read off a 32-byte boundary touches five sectors instead @nvidia-cuda-bpg.
- If 32 lanes stride by 32 bytes or more, as when reading one field from an array of structures or walking a non-contiguous transposed dimension in PyTorch, Triton, or Metal, each lane hits a separate sector, moving 32 sectors or 1,024 bytes to deliver just 128 useful bytes, 12.5 percent efficiency @nvidia-cuda.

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

When an algorithm must transpose a tile or reuse inputs across threads in a block, GPUs avoid repeated L2 and HBM traffic through fast on-chip _shared memory_ (called Local Data Share on AMD GPUs), an explicitly managed SRAM scratchpad sitting beside L1 (@tab-accelerator-storage). Shared-memory latency measures 29 to 30 cycles with roughly 128 bytes per clock per SM of throughput, matching our reference GPU's #box[19 TB/s] aggregate scratchpad bandwidth, compared with 203 to 502 cycles for two-partition L2 hits and 566 to 656 cycles for global memory @luo-hopper-2025.#footnote[Pointer-chase cycle latencies measured by Luo et al. across NVIDIA A100 (29.0 cycles shared memory), H800 PCIe (29.0 cycles), and RTX 4090 (30.1 cycles) @luo-hopper-2025.]

#figure(
  {
    set text(size: 7.9pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto, auto),
      align: (left, right, right, right),
      stroke: none,
      inset: (x: 4.5pt, y: 3.4pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([GPU tier], [Model], [Model / pub. cyc], [Model BW]),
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

Scratchpad SRAM delivers 128 bytes per clock only when lanes spread across its internal banks. NVIDIA shared memory divides consecutive 4-byte words across 32 banks @nvidia-cuda.#footnote[AMD Local Data Share uses 32 banks on CDNA 1 through 3 and 64 banks on CDNA 4 and RDNA 2 through 4 @amd-rocm.] If every lane reads the same 4-byte word, hardware broadcasts it in one cycle without conflict. If 32 lanes read a column of `float tmp[32][32]`, however, every element `tmp[row][0]` sits 32 words apart and hits Bank 0, causing a 32-way bank conflict that serializes the read across 32 cycles @nvidia-cuda. That failure is the scratchpad counterpart of power-of-two L1 set conflicts in @sec-vipt-strides, and the fix is identical: declaring `float tmp[32][33]` adds 128 bytes of padding (3.1 percent), shifting each row by one bank so every column read hits 32 distinct banks in one cycle.

== Rooflines and arithmetic intensity <sec-roofline>

Consider a single linear layer inside a large language model: an `8,192 × 8,192` matrix of 16-bit floating-point weights occupying 128 MiB (134.2 MB), nearly three times larger than our reference GPU's 48 MiB L2 cache so every weight must stream from HBM. Generating one output token multiplies a single 8,192-element vector by that matrix, performing $2 times 8,192^2 = 134.2$ million floating-point operations while reading all 134.2 MB of weights: just 1.0 operation per byte. On our reference GPU (#box[600 TFLOP/s] peak, #box[3 TB/s] HBM), streaming those weights takes 44.7 µs while the arithmetic finishes in 0.22 µs. You bought 600 TFLOP/s of tensor cores and capped attainable compute at 0.5 percent of peak, leaving 99.5 percent parked waiting for HBM.

Now feed that same weight layer a 1,024-token prompt during prefill. Multiplying all 1,024 token vectors at once reuses every loaded weight 1,024 times: arithmetic rises to 137.4 billion operations, while total HBM traffic, summing 16.8 MB of inputs, 134.2 MB of weights, and 16.8 MB of outputs for 167.8 MB in total, grows by only a quarter. Arithmetic intensity rises from 1.0 to 819 operations per byte, moving the same layer from memory-bound to compute-bound.

The _Roofline model_ formalizes that transition with a single ratio: arithmetic operations performed per byte transferred from off-chip memory @williams-2009 @austin-2025.#footnote[Williams, Waterman, and Patterson defined _operational intensity_ per byte transferred to DRAM after cache filtering @williams-2009; accelerator guides often call the HBM-level ratio _arithmetic intensity_ @austin-2025.] Plotting attainable throughput against intensity yields two intersecting ceilings (@fig-gpu-roofline): a slanted bandwidth roof ($I times "BW"$) on the left and a flat compute peak on the right. The corner where they meet is the _ridge point_:

$ I_"ridge" = "Peak compute" / "Memory bandwidth" $

On our reference GPU, $600 "TFLOP/s" / 3 "TB/s" = 200$ operations per byte. Single-token decode at 1.0 operation per byte sits 200 times below that ridge, capping attainable throughput at #box[3 TFLOP/s], whereas 1,024-token prefill at 819 operations per byte sits more than four times past the ridge where compute peak sets the ceiling. Real datacenter accelerators land near or above the same ridge: an NVIDIA A100 40 GB sits at 201 operations per byte on rated bandwidth (222 on measured streaming bandwidth in @fig-gpu-roofline) @nvidia-a100 @luo-hopper-2025, and an H100 SXM climbs to 295 operations per byte as tensor-core arithmetic outpaces HBM wires @nvidia-h100 @austin-2025.#footnote[Published dense FP16 peaks over HBM bandwidth: A100 40 GB delivers 312 TFLOP/s over #box[1.555 TB/s]; H100 SXM delivers 989 TFLOP/s over #box[3.35 TB/s] of HBM3; H200 reaches #box[4.8 TB/s] using HBM3E stacks rated above #box[1.2 TB/s] across 1,024 pins per stack @nvidia-a100 @nvidia-h100 @nvidia-h200 @micron-hbm3e.]

#figure(
  mf-plot(
    (
      (label: [Model GPU (3 TB/s)], points: ((0.5, 1.5), (1, 3), (10, 30), (100, 300), (200, 600), (1000, 600)), accent: true, label-at: 3, label-pos: "left"),
      (label: [A100 40 GB (1.41 TB/s)], points: ((0.5, 0.70), (1, 1.41), (10, 14.1), (100, 140.7), (222, 312), (1000, 312)), dash: "dashed", label-at: 2, label-pos: "right"),
    ),
    x-label: [Arithmetic intensity (ops / byte, log scale)],
    y-label: [TFLOP/s (log scale)],
    knees: (
      (x: 1, label: [Decode (1)]),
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

In general, batching $B$ input vectors across a 16-bit $D times F$ weight layer lifts intensity to $B D F / (B D + D F + B F)$, scaling roughly linearly with $B$ while $B << D, F$ @austin-2025. For $D = F = 4,096$, crossing the 200 operations-per-byte ridge takes roughly $B = 222$ concurrent tokens; beyond linear layers, per-request attention key-value caches grow linearly with batch size and context length, re-introducing a memory-bandwidth bottleneck even at large batches.

Always draw a roofline from _measured_ bandwidth rather than brochure pin rates. Sustained global memory bandwidth on streaming workloads typically reaches 90 to 92 percent of published pin rates across modern datacenter and consumer GPUs @luo-hopper-2025.#footnote[In a 5-read, 1-write stream test by Luo et al., sustained global bandwidth reached #box[1,861.5 GB/s] out of #box[2,039 GB/s] on H800 PCIe (91 percent), #box[1,407.2 GB/s] out of #box[1,555 GB/s] on A100 40 GB (90 percent), and #box[929.8 GB/s] out of #box[1,008 GB/s] on RTX 4090 (92 percent) @luo-hopper-2025.] A kernel sitting well below the bandwidth slope still leaves large gains on the table: falling underneath the slanted roof means memory traffic is being wasted on uncoalesced sectors, low occupancy, or unnecessary intermediate writes, and fixing those moves the kernel up toward the bandwidth ceiling long before it approaches the compute ridge.

== Host links, pinned transfers, and unified memory <sec-host-links-uma>

A fused kernel that runs in 171 µs on a discrete GPU waits on a 4.0 ms PCIe copy for its 256 MB input batch at #box[64 GB/s], leaving compute responsible for just 4.1 percent of wall time.

PCIe 5.0 x16 specifies #box[64 GB/s] per direction of raw signaling, or #box[63.0 GB/s] after 128b/130b line coding @nvidia-hopper-depth. Actual DMA payload bandwidth drops further under link-layer framing and 24-byte Transaction Layer Packet write headers per 256-byte write, placing real Gen5 payload throughput near a modelled #box[53 GB/s] @neugebauer-2018 @nvidia-cuda-bpg.#footnote[Scaling Gen3 PCIe measurements by Neugebauer et al. gives roughly #box[53 GB/s] for Gen5 payload; NVIDIA's CUDA optimization guide similarly measured roughly #box[12 GB/s] pinned out of #box[16 GB/s] raw on PCIe Gen3 x16 @neugebauer-2018 @nvidia-cuda-bpg.]

Host memory allocation controls whether even that payload rate is reachable. Copying from ordinary pageable memory forces the CUDA runtime to stage bytes through a driver-managed pinned buffer before initiating DMA, and depending on transfer size and API rules, `cudaMemcpyAsync` may synchronize with the host instead of overlapping @nvidia-cuda @nvidia-cuda-runtime. Allocating pinned host buffers (`cudaMallocHost`) removes the staging copy and enables asynchronous overlap, though pinning is heavyweight and removes pages from the operating system's reclaimable pool @nvidia-cuda-runtime. Alternating two pinned buffer pairs across independent streams overlaps kernel execution on batch $i$ with transferring batch $i + 1$ (@fig-double-buffer); even then, double-buffering hides compute behind transfer time and can never finish faster than the host link itself.

#figure(
  mf-canvas(240pt, 108pt)[
    // Time axis header
    #mf-at(44pt, 0pt, box(width: 192pt, align(center, text(size: 6.8pt, fill: mf-muted)[Timeline across two pinned streams (H→D bottleneck)])))

    // Lane labels
    #mf-at(2pt, 15pt, text(size: 7pt, weight: "bold")[PCIe H→D])
    #mf-at(2pt, 41pt, text(size: 7pt, weight: "bold")[GPU SM])
    #mf-at(2pt, 67pt, text(size: 7pt, weight: "bold")[PCIe D→H])

    // Vertical phase markers matching Figure 8.1 timeline discipline
    #for gx in (46pt, 106pt, 166pt, 226pt) {
      place(top + left, line(start: (gx, 11pt), end: (gx, 84pt), stroke: (paint: mf-grid, thickness: 0.4pt, dash: (2pt, 2pt))))
    }

    // Lane 1: PCIe H->D (back-to-back accented input transfers setting wall time)
    #mf-at(46pt, 12pt, mf-node(60pt, 16pt, [In A], accent: true, font-size: 6.6pt))
    #mf-at(106pt, 12pt, mf-node(60pt, 16pt, [In B], accent: true, font-size: 6.6pt))
    #mf-at(166pt, 12pt, mf-node(60pt, 16pt, [In A (next)], accent: true, font-size: 6.6pt))

    // Lane 2: GPU SM (idle during first copy, short kernels hidden behind next copy)
    #mf-at(46pt, 38pt, rect(width: 60pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.45pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.1pt, style: "italic", fill: mf-muted)[wait A])))
    #mf-at(106pt, 38pt, mf-node(24pt, 16pt, [K(A)], neutral: true, font-size: 6.4pt))
    #mf-at(130pt, 38pt, rect(width: 36pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.45pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.1pt, style: "italic", fill: mf-muted)[idle])))
    #mf-at(166pt, 38pt, mf-node(24pt, 16pt, [K(B)], neutral: true, font-size: 6.4pt))
    #mf-at(190pt, 38pt, rect(width: 36pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.45pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.1pt, style: "italic", fill: mf-muted)[idle])))

    // Lane 3: PCIe D->H (separate output buffers; Out A completes before In A reuses stream A)
    #mf-at(46pt, 64pt, rect(width: 84pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.45pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.1pt, style: "italic", fill: mf-muted)[idle])))
    #mf-at(130pt, 64pt, mf-node(36pt, 16pt, [Out A], font-size: 6.4pt))
    #mf-at(166pt, 64pt, rect(width: 24pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-grid, thickness: 0.45pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.1pt, style: "italic", fill: mf-muted)[idle])))
    #mf-at(190pt, 64pt, mf-node(36pt, 16pt, [Out B], font-size: 6.4pt))

    #mf-at(0pt, 90pt, box(width: 240pt, align(center, text(size: 6.3pt, fill: mf-muted)[Double-buffering hides short kernels; PCIe H→D (accented) sets cadence])))
  ],
  kind: image,
  caption: [Double-buffering two pinned input/output buffer pairs across streams overlaps GPU execution and return transfers (`Out A` finishes before stream A starts its next `In A`), yet when transfer time dominates, the host-to-device link (accented) sets wall time @nvidia-cuda.],
) <fig-double-buffer>

Eliminating host-to-device copies makes unified memory look unbeatable until concurrent CPU and GPU traffic collide on the same memory controller. Single-pool unified memory removes the copy and keeps the contention, whereas discrete memory does the reverse. On Host A (Apple M3 Pro), CPU and GPU draw from one shared LPDDR5 pool with a published peak of #box[150 GB/s] @apple-m3-pro-specs: Metal buffers default to `MTLStorageModeShared` so CPU and GPU access the same memory with zero copying once properly synchronized between command buffers, yet heavy CPU traffic directly steals bandwidth from concurrent GPU kernels.#footnote[On Apple Metal, `MTLStorageModePrivate` restricts buffers to the GPU @apple-metal. Coherent datacenter modules such as NVIDIA Grace Hopper occupy a middle ground, sharing one page table across physically distinct pools: Schieffer et al. measured #box[3.4 TB/s] on HBM3, #box[486 GB/s] on host LPDDR5X, and #box[375 GB/s] to-device / #box[297 GB/s] to-host over NVLink-C2C @schieffer-2024.]

Comparing total time settles when a discrete card wins over a single shared pool. An RTX 5070 Ti supplies #box[896 GB/s] of dedicated GDDR7 behind a PCIe 5.0 x16 link @nvidia-rtx-blackwell. Reading a buffer in GDDR7 equals one raw #box[64 GB/s] copy after $896 / 64 = 14$ reads. Against Host A's #box[150 GB/s] shared pool, discrete execution wins as soon as one PCIe copy plus $k$ device reads takes less time than $k$ unified reads, $1 / "BW"_"link" + k / "BW"_"device" < k / "BW"_"unified"$, which solves to:

$ k > ("BW"_"unified" times "BW"_"device") / ("BW"_"link" times ("BW"_"device" - "BW"_"unified")) $

Substituting #box[150 GB/s], #box[896 GB/s], and #box[64 GB/s] raw gives a break-even of just $k approx 2.8$ reads.#footnote[That break-even rises to $k approx 3.4$ reads at our modelled #box[53 GB/s] PCIe payload, or drops to $k approx 2.5$ reads for an H100 SXM at #box[3.35 TB/s] @nvidia-h100.] Reused neural-network weights and multi-step iterative solvers easily clear that bar and favor discrete memory; single-pass streaming transforms where each byte is read once favor a shared pool. Choose by counting how many times the GPU rereads each byte, and ignore the phrase "zero-copy" on its own.

Hardware on both CPUs and GPUs executes only the loads and stores the compiler actually emits. Before you rewrite a single loop for caches or warps, look one layer up: a single unannotated pointer or a single misplaced field inside a garbage-collected struct can force scalar reloads or gigabyte-scale heap scans without a whisper in the source code (@sec-provenance).
