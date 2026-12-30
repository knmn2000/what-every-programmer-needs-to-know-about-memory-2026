#import "../memfig.typ": *

= Hardware Security, Virtualization, and Emerging Memory Tiers

Security boundaries and rack-scale memory tiers change the cost of loads, stores, and DMA without changing the laws that govern them. Neither test machine used in this book supports Arm Memory Tagging Extension, confidential virtual machines, or Compute Express Link pooling, so every measurement in this chapter comes from published hardware studies rather than our own benchmarks.

== Tagged memory and separated page tables <sec-tagging-isolation>

Checking every memory access against bounds or lifetime metadata in software multiplies instruction counts and memory traffic. Hardware memory tagging shrinks both the metadata and the check by storing a 4-bit allocation tag for every 16-byte memory granule, 4 bits per 128 data bits or 3.125 percent raw tag storage, and carrying a matching 4-bit logical tag in bits 59 through 56 of every 64-bit pointer (@fig-tagged-pointer) @arm-arm @linux-mte. Software-checked tagging such as HWASan stores a full 8-bit shadow byte per 16 application bytes, doubling raw shadow overhead to 6.25 percent @serebryany-hwasan-2018. Raw tag ratios understate actual memory overhead once allocator alignment, granule rounding, and extra cache traffic enter the balance.

#figure(
  mf-canvas(240pt, 108pt)[
    #let idx(x, y, body) = mf-at(x, y, text(size: 6.4pt, fill: mf-muted, body))
    #mf-at(0pt, 0pt, text(size: 7.4pt, weight: "bold")[64-bit tagged pointer (Arm MTE)])
    #idx(2pt, 11pt)[63..60]
    #idx(38pt, 11pt)[59..56]
    #idx(92pt, 11pt)[55..0]
    #mf-at(0pt, 20pt, mf-node(36pt, 22pt, [TBI], neutral: true, font-size: 7pt))
    #mf-at(36pt, 20pt, mf-node(54pt, 22pt, [Tag 0x7], accent: true, font-size: 7pt))
    #mf-at(90pt, 20pt, mf-node(150pt, 22pt, [Virtual address], font-size: 7pt))
    #mf-ortho(63pt, 42pt, 63pt, 66pt, accent: true)
    #mf-at(70pt, 49pt, text(size: 6.8pt, fill: mf-accent)[mismatch: 0x7 ≠ 0xA])
    #mf-at(0pt, 66pt, mf-node(82pt, 24pt, [Granule tag], sub: [4 bits: 0xA], accent: true, font-size: 7pt))
    #mf-at(82pt, 66pt, mf-node(158pt, 24pt, [16-byte memory granule], sub: [128 data bits (3.125% raw tag)], neutral: true, font-size: 7pt))
    #mf-at(0pt, 96pt, box(width: 240pt, align(center, text(size: 6.5pt, fill: mf-muted)[Every load and store on PROT_MTE memory checks pointer tag vs. granule tag])))
  ],
  kind: image,
  caption: [Arm Memory Tagging Extension stores a 4-bit tag in pointer bits 59 through 56 and compares it against a 4-bit hardware tag per 16-byte granule; a mismatch (accented) flags a spatial or use-after-free bug @arm-arm @linux-mte.],
) <fig-tagged-pointer>

Each allocation picks a tag for its granules, and freeing the block changes the granule tag so dangling pointers fail on reuse. Under independent, uniformly random 4-bit tag selection, one erroneous access collides with the granule tag and slips past hardware checks with probability 1 in 16 @serebryany-hwasan-2018. Real faults can break that independence: an overflow inside the same 16-byte granule never crosses a tag boundary, a restricted tag mask narrows the tag space, and repeating the same stale pointer against unchanged tags fails or succeeds deterministically rather than drawing fresh odds @linux-mte.

Linux exposes Arm MTE when `HWCAP2_MTE` is present on mappings created with `PROT_MTE`, and each thread selects its checking mode through `prctl(PR_SET_TAGGED_ADDR_CTRL, ...)` @linux-mte. Synchronous mode aborts the bad access immediately, delivering `SIGSEGV` (`SEGV_MTESERR`) with the faulting address. Asynchronous mode retires checks lazily and combines failures into a later `SEGV_MTEAERR` signal with a zero address, trading exact fault location for lower pipeline interference. Asymmetric mode checks reads synchronously while checking writes asynchronously on CPUs that support it, and passing both flags lets Linux choose asymmetric checking automatically @linux-mte.

"Negligible overhead" is a claim about somebody else's workload. For tagged memory, quoting a geometric mean alone hides severe microarchitectural outliers (@tab-tagging-costs). Across integer benchmarks with glibc heap tagging, synchronous MTE averages `1.10×` on an AmpereOne server core and `1.56×` on a Pixel 8 Cortex-X3 performance core, yet store-heavy loops such as `456.hmmer` jump to `6.64×` on Cortex-X3 and `1.43×` on AmpereOne, while `464.h264ref` reaches `2.37×` @noh-mte-2026.#footnote[Evaluated by Noh et al. on SPEC CPU2006 integer programs with Pixel 8 cores fixed at 80 percent of maximum frequency and AmpereOne at 2.6 GHz; on `456.hmmer` on Cortex-X3, asynchronous mode dropped to `1.00×` and asymmetric mode to `1.12×` @noh-mte-2026.] Even asynchronous checking is not universally free: `403.gcc` slowed to `1.82×` in asynchronous mode on the Pixel 8 Cortex-A715 core. Microarchitectural profiling traces the extreme `456.hmmer` slowdown on Cortex-X3 to store serialization under synchronous tag checking, and AmpereOne's outlier to store-to-load forwarding interference @noh-mte-2026. Separate SPEC CPU2017 integer suites show lower synchronous geometric means of `1.03×` on AmpereOne and `1.02×` on Apple M5 @noh-mte-2026, confirming that workload mix and core implementation decide whether MTE costs 2 percent or 6×.

#figure(
  {
    set text(size: 7.9pt)
    set par(justify: false, leading: 0.4em)
    table(
      columns: (90pt, 34pt, 34pt, 36pt, 46pt),
      align: (left, right, right, right, right),
      stroke: none,
      inset: (x: 3pt, y: 2.8pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Platform (SPEC06 int)], [ASYNC], [SYNC], [ASYMM], [`456.hmmer`]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Pixel 8 Cortex-X3], [1.08×], [1.56×], [1.10×], [6.64×],
      [Pixel 8 Cortex-A715], [1.18×], [1.23×], [1.17×], [1.01×],
      [Pixel 8 Cortex-A510], [1.08×], [1.14×], [1.08×], [1.05×],
      [AmpereOne A192-32X], [n/a], [1.10×], [n/a], [1.43×],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Published Arm MTE runtime ratios (geometric mean across SPEC CPU2006 integer programs with glibc heap tagging, plus synchronous `456.hmmer` worst case) from Noh et al. @noh-mte-2026.],
) <tab-tagging-costs>

Coarser page-level isolation avoids per-granule metadata by tagging translations instead. Intel Memory Protection Keys (MPK) dedicate four page-table entry bits to selecting one of 16 protection keys, while a thread-local `PKRU` register holds two bits per key to disable all data access or writes @intel-sdm @linux-pkeys. A process binds mappings to a key once with `pkey_mprotect(2)` @linux-pkey-mprotect, and thereafter any thread toggles its own access rights with a single unprivileged `WRPKRU` instruction, avoiding system calls and TLB shootdowns. Because `PKRU` restricts only data loads and stores (leaving instruction fetch unaffected) and any untrusted code inside the same address space can execute `WRPKRU`, MPK works as an intra-process safety guardrail rather than a hostile-code sandbox @linux-pkeys.

Separating user and kernel address spaces via Page Table Isolation (PTI) defends against Meltdown by switching the `CR3` page-table root on system-call entry and exit, as noted in @sec-parallel-translation @linux-pti. Linux documentation estimates the bare `CR3` switch on the order of a hundred cycles, with `PCID` tagging preserving cached translations across the boundary so user entries survive a kernel call. Modern CPUs that resolve Meltdown in hardware disable PTI automatically unless overridden at boot @linux-pti, so syscall-heavy services pay the split-table tax only on susceptible silicon.

== Encrypted guests and confidential accelerators <sec-confidential-memory>

Encrypting main memory against a compromised hypervisor happens inside the memory controller as cache lines leave the processor package, so ordinary L1, L2, and L3 cache hits never re-run AES. Compute-bound loops that stay inside caches lose only a few percent. That small average misleads teams running network-intensive or storage-intensive guests, because virtualization metadata checks and encrypted DMA bounce buffers add costs that memory-controller bandwidth figures never show.

AMD Secure Encrypted Virtualization with Secure Nested Paging (SEV-SNP) defends private guest memory against hypervisor remapping through a system-wide Reverse Map Table (RMP) that records which virtual machine owns each physical page and which guest physical address it maps @amd-sev-snp-2020. Hardware enforces RMP ownership checks during page-table walks and caches verified outcomes inside the TLB, so high TLB miss rates re-expose ownership checks on every walk. Intel Trust Domain Extensions (TDX) separate those roles inside the TDX module: a Physical Address Metadata Table (PAMT) tracks page type, size, and trust-domain ownership during page management, while hardware walks a Secure Extended Page Table (Secure EPT) for private guest memory and a host-managed Shared EPT for shared buffers @intel-tdx.

Untrusted I/O devices cannot read or write encrypted private guest memory directly. Under conventional confidential-VM DMA, the guest kernel allocates unencrypted shared staging buffers (`swiotlb`), lets the host device read or write those shared pages, and uses the guest CPU to copy every packet or block between shared bounce memory and encrypted private memory (@fig-bounce-buffer) @linux-coco @linux-swiotlb.#footnote[Linux TDX also supports explicit shared coherent allocations for drivers designed around them, so not every DMA transaction must bounce @linux-coco.] On receive, the guest must also validate untrusted bytes before trusting pointers or lengths copied out of shared space.

#figure(
  mf-canvas(504pt, 96pt)[
    #mf-at(4pt, 22pt, mf-node(102pt, 32pt, [Host NIC / NVMe], sub: [untrusted DMA], font-size: 7.4pt))
    #mf-ortho(106pt, 38pt, 168pt, 38pt)
    #mf-at(112pt, 25pt, text(size: 6.7pt, fill: mf-muted)[DMA write])
    #mf-at(168pt, 22pt, mf-node(126pt, 32pt, [Shared SWIOTLB buffer], sub: [unencrypted guest RAM], neutral: true, font-size: 7.4pt))
    #mf-ortho(294pt, 38pt, 372pt, 38pt, accent: true)
    #mf-at(302pt, 23pt, text(size: 6.8pt, fill: mf-accent, weight: "bold")[CPU copy +])
    #mf-at(302pt, 42pt, text(size: 6.6pt, fill: mf-accent)[re-encrypt])
    #mf-at(372pt, 22pt, mf-node(128pt, 32pt, [Private guest memory], sub: [encrypted (RMP / Secure EPT)], accent: true, font-size: 7.4pt))
    #mf-at(0pt, 72pt, box(width: 504pt, align(center, text(size: 6.9pt, fill: mf-muted)[Every receive copies payload bytes twice (accented) and burns guest CPU; transmit reverses the copy and encrypts on the host path])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Conventional confidential-VM I/O lands device DMA inside a shared SWIOTLB bounce buffer, forcing the guest CPU to copy every byte into encrypted private memory (accented) @linux-coco @linux-swiotlb.],
) <fig-bounce-buffer>

Empirical server measurements quantify that compute-versus-I/O split sharply (@tab-confidential-costs) @misono-2025. On memory-bandwidth benchmarks, average overhead relative to each host's ordinary VM was 7.29 percent on SEV-SNP and 4.06 percent on Intel TDX, while idle random-read latency rose by 16 ns on both platforms. First-time memory population of 32 GiB slowed by 59 percent on SEV-SNP and 92 percent on TDX, dropping within 5 percent on a second pass once pages were accepted. Local `virtio-net` TCP throughput with `vhost` fell 21 percent on SEV-SNP and 60 percent on TDX at full guest CPU load. Running an ordinary VM with forced `swiotlb` bouncing reproduced 19 percent loss on the AMD host and 57 percent on the Intel host @misono-2025, demonstrating that bounce-buffer copying, not DRAM encryption, caused nearly the entire 60 percent network collapse.#footnote[Measured by Misono et al. on Linux 6.8 guests with pinned virtual CPUs on a 96-core AMD EPYC 9654P (SEV-SNP: 32 GiB populate `28.11 s` vs. `17.64 s`) and a dual 56-core Intel Xeon Platinum 8570 (TDX: `29.05 s` vs. `15.15 s`; 32-connection `virtio-net` baseline 302 Gbit/s; Phoronix suite covering MBW, Tinymembench, RAMSpeed/SMP, STREAM, and Cachebench without `t-test1`) @misono-2025.] Because the two hosts used different processors and socket counts, those figures measure each stack against its own baseline rather than ranking encryption designs. For confidential VMs, always quote the I/O and fault worst case beside the compute average, and benchmark the actual storage and network path before deploying.

#figure(
  {
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (118pt, 58pt, 64pt),
      align: (left, right, right),
      stroke: none,
      inset: (x: 3.5pt, y: 2.8pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Workload vs. ordinary VM], [SEV-SNP], [Intel TDX]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Phoronix memory suite avg], [+7.29%], [+4.06%],
      [MLC random read latency], [+16 ns], [+16 ns],
      [First populate 32 GiB], [+59%], [+92%],
      [`virtio-net` TCP (`vhost`)], [-21%], [-60%],
      [Ordinary VM + `swiotlb`], [-19%], [-57%],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Published confidential-VM overheads on AMD SEV-SNP (EPYC 9654P) and Intel TDX (dual Xeon Platinum 8570), normalized to each host's ordinary VM, from Misono et al. @misono-2025.],
) <tab-confidential-costs>

Confidential GPU computing shifts the exact same boundary onto the PCIe link. On NVIDIA Hopper and Blackwell GPUs, host software encrypts and authenticates buffers inside shared staging memory before GPU DMA engines transfer and decrypt them into protected device memory @nvidia-cc. When CPU cores perform that encryption on the host side, transfer-heavy pipelines hit a CPU encryption wall long before PCIe wires saturate: early-access Hopper measurements topped out near #box[4 GB/s] of host-to-GPU transfer bandwidth limited by CPU encryption @nvidia-h100-cc-2023. Blackwell introduces a platform-dependent direct protected I/O mode built on PCIe TDISP and IDE encryption when paired with compatible CPUs, removing software bounce copies on supported servers @nvidia-cc. Until a target cluster confirms direct protected I/O end to end, treat confidential GPU transfers as a narrow link and reuse weights inside device HBM as heavily as possible (@sec-host-links-uma).

== Pooled memory and stacked dies <sec-pooled-stacked>

Every emerging memory tier in 2026 trades along one of three physical axes: stacking SRAM closer to cores to enlarge cache capacity, widening on-package HBM interfaces to feed accelerators, or placing DRAM behind PCIe switches to recover stranded server capacity. Each choice obeys the working-set, reuse, and latency rules already established in Chapters 2 through 8 (@tab-tier-outlook).

#figure(
  {
    set text(size: 7.7pt)
    set par(justify: false, leading: 0.4em)
    table(
      columns: (58pt, 46pt, 66pt, 70pt),
      align: (left, left, left, left),
      stroke: none,
      inset: (x: 3pt, y: 2.8pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Tier], [Status], [Measured / spec], [Primary source]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [3D-stacked L3], [Shipping], [96 MB slice, L3 latency], [@amd-9800x3d-spec],
      [HBM4 stack], [Shipping 2026], [2,048b, #box[2.0–3.0 TB/s]], [@jedec-hbm4-release-2025 @samsung-hbm4-2026],
      [Direct CXL 1.1], [Shipping], [214–394 ns, #box[18–52 GB/s]], [@liu-cxl-2024],
      [Switched CXL], [Measured 2.0], [221–600 ns (platform-dep.)], [@guo-cxl-2026 @zhong-octopus-2026],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Shipping status and published latency or bandwidth classes of stacked and pooled memory tiers.],
) <tab-tier-outlook>

Vertically bonded L3 SRAM is already shipping on both desktop and server processors. AMD's Ryzen 7 9800X3D bonds an extra 64 MB cache die beneath the Zen 5 compute complex to expand one chiplet's L3 slice to 96 MB @amd-9800x3d-launch @amd-9800x3d-spec. Moving the cache underneath the compute die preserves thermal headroom while tripling the working set that one thread can keep on chip. Workloads whose hot tables, index nodes, or simulation grids sit between 32 MiB and 96 MiB drop sharply in DRAM misses; streaming passes with zero reuse gain nothing because lines still cross DRAM once.

High-Bandwidth Memory widens the package bus instead. The JEDEC JESD270-4 HBM4 standard doubles each stack's data interface from 1,024 to 2,048 pins at an 8 Gb/s baseline, delivering #box[2.048 TB/s] per stack @jedec-hbm4-release-2025. Commercial HBM4 shipments announced in February 2026 already operate at 11.7 Gb/s per pin, approaching #box[3 TB/s] per stack @samsung-hbm4-2026. Wider stacks pull the GPU roofline's bandwidth slope upward and lower the arithmetic-intensity ridge point (@sec-roofline), directly accelerating memory-bound matrix-vector products and attention decoding, yet they do not cut DRAM row latency or eliminate the need for coalesced warps and scratchpad reuse.

Compute Express Link (CXL) memory pooling attacks a different failure: DRAM stranding in cloud fleets, where virtual machines exhaust a host's CPU cores while leaving gigabytes of local DIMMs unallocated @li-pond-2023. Four directly attached CXL 1.1 expanders averaged 214 to 394 ns and #box[18 to 52 GB/s] against 111 to 114 ns for local DDR5 on the same hosts @liu-cxl-2024. Putting a CXL 2.0 switch between hosts and pooled memory adds switch hops and serialization: 2026 hardware measurements place single-switch CXL 2.0 pools at 220.5 ns and #box[47.2 GB/s] on one platform, and span 230 to 270 ns for direct expansion, 260 to 300 ns for multiported devices, and 490 to 600 ns for switched pools on newer server platforms @guo-cxl-2026 @zhong-octopus-2026.#footnote[Direct CXL 1.1 Intel MLC figures from Liu et al. @liu-cxl-2024; XConn Apollo CXL 2.0 switch on dual Xeon Gold 6530 from Guo, Shriver, and Liu @guo-cxl-2026; random 64-byte P50 load-to-use latencies on Xeon 6 and AMD Turin from Zhong et al. @zhong-octopus-2026.]

Cloud fleet simulations show where that extra distance still pays off. Emulating 64 ns and 140 ns of added latency left 43 percent and 37 percent of 158 production cloud workloads within 5 percent of local performance when placed wholly on remote memory, and predictive placement achieved roughly 7 percent fleet DRAM savings across 8-to-16-socket pools @li-pond-2023.#footnote[Evaluated in Microsoft's Pond CXL memory-pooling study @li-pond-2023.] Newer specifications, CXL 3.1 and CXL 4.0 (released in November 2025), define multilevel switched fabrics, fabric managers, and optional hardware-managed coherence across shared memory regions @cxl-spec @cxl4-release-2025.

Plan for CXL as a capacity tier for cold pages. No protocol revision makes memory behind a switch as close as a local DIMM, so do not design a shared rack-wide heap around CXL 3.x or 4.0 slides. On-chip cache hits still pay local latency, and pooling can still win on hardware cost by reclaiming stranded DRAM for cold data or latency-insensitive jobs, yet every pointer chase that misses LLC into a switched pool pays 220 to 600 ns per dependent load.

Whether a program runs on stacked L3 SRAM, HBM4, encrypted guest RAM, or switched CXL, the diagnostic method never changes. Measure the working set, check whether the hot path stays in cache or stalls on dependent misses, verify page-table and bounce-buffer overhead, and compare achieved bandwidth against a measured ceiling rather than a brochure rate. @app-testbeds documents the hardware topologies and measurement discipline behind every Host A benchmark in this book, and @app-pmu-map maps our profiling questions to vendor counters across Intel, AMD, Arm, Apple, and GPUs.
