#import "../memfig.typ": *

= Hardware Security, Virtualization, and Emerging Memory Tiers

Security boundaries and rack-scale memory tiers change the cost of loads, stores, and DMA without repealing the physics of latency and bandwidth. Host A supports none of Arm Memory Tagging Extension (MTE), confidential virtual machines, or Compute Express Link pooling. Every measurement in this chapter comes from published hardware studies rather than our own benchmarks.

== Tagged memory and separated page tables <sec-tagging-isolation>

A freed buffer reused while a stale pointer still points into it can corrupt memory silently for hours. Checking every load and store against bounds or lifetime metadata in software multiplies instruction counts and memory traffic.

Hardware memory tagging shrinks both the metadata and the check. It stores a 4-bit allocation tag for every 16-byte memory granule (4 bits per 128 data bits, or 3.125% raw tag storage) and carries a matching 4-bit logical tag in bits 59 through 56 of every 64-bit pointer (@fig-tagged-pointer) @arm-arm @linux-mte. Software-checked tagging such as HWASan stores a full 8-bit shadow byte per 16 application bytes, doubling raw shadow overhead to 6.25% @serebryany-hwasan-2018. Raw ratios understate real memory overhead once allocator alignment, granule rounding, and extra cache traffic are accounted for.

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
    #mf-at(0pt, 96pt, box(width: 240pt, align(center, text(size: 6.5pt, fill: mf-muted)[Checks pointer vs. granule tag on PROT_MTE memory when enabled])))
  ],
  kind: image,
  caption: [Arm Memory Tagging Extension stores a 4-bit tag in pointer bits 59 through 56 and compares it against a 4-bit hardware tag per 16-byte granule; a mismatch (accented) flags a spatial or use-after-free bug @arm-arm @linux-mte.],
) <fig-tagged-pointer>

A tagging allocator assigns a tag to each block's granules and retags those granules on free, so a dangling pointer fails the check on reuse if the new tag differs from the pointer's tag. Under independent, uniformly random 4-bit tag selection, one bad access collides with the granule tag and slips past hardware checks with probability 1 in 16 @serebryany-hwasan-2018.

The 1-in-16 estimate assumes a fresh draw from the full tag space. An overflow inside the same 16-byte granule never crosses a tag boundary, and a restricted tag mask narrows the tag space. Repeating the same stale pointer against unchanged tags fails or succeeds deterministically instead of drawing fresh odds @linux-mte.

When `HWCAP2_MTE` is present, Linux exposes Arm MTE on mappings created with `PROT_MTE`, and each thread selects its checking mode via `prctl(PR_SET_TAGGED_ADDR_CTRL, ...)` @linux-mte. Synchronous mode aborts the bad access immediately, delivering `SIGSEGV` (`SEGV_MTESERR`) with the faulting address.

In asynchronous mode, Linux can report several failures in one later `SIGSEGV` with code `SEGV_MTEAERR` and a zero fault address, trading exact fault location for less pipeline interference. Asymmetric mode checks reads synchronously and writes asynchronously on CPUs that support it; passing both flags lets Linux choose asymmetric checking automatically @linux-mte.

"Negligible overhead" is a claim about somebody else's workload. For tagged memory, a geometric mean alone hides sharp microarchitectural outliers (@tab-tagging-costs). Across SPEC CPU2006 integer benchmarks with glibc heap tagging, synchronous MTE averages `1.10×` on an AmpereOne server core and `1.56×` on the Pixel 8's Cortex-X3 core @noh-mte-2026. With synchronous checks, the store-heavy `456.hmmer` took `6.64×` as long on Cortex-X3 and `1.43×` as long on AmpereOne. On Cortex-X3, `464.h264ref` took `2.37×` as long @noh-mte-2026.#footnote[Evaluated by Noh et al. on SPEC CPU2006 integer programs with Pixel 8 cores fixed at 80% of maximum frequency and AmpereOne at 2.6 GHz; on `456.hmmer` on Cortex-X3, asynchronous mode dropped to `1.00×` and asymmetric mode to `1.12×` @noh-mte-2026.]

Asynchronous checking isn't universally free either, slowing `403.gcc` to `1.82×` on Pixel 8's Cortex-A715 core. Hardware profiling traced Cortex-X3's `456.hmmer` spike to store serialization under synchronous tag checks, and AmpereOne's outlier to store-to-load forwarding interference @noh-mte-2026. On single-core SPEC CPU2017 integer runs, synchronous geometric means fall to `1.03×` on AmpereOne and `1.02×` on Apple M5 @noh-mte-2026, so workload mix and core design decide whether MTE costs 2% or 6×.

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
  caption: [Published Arm MTE runtime ratios (geometric mean across SPEC CPU2006 integer programs with glibc heap tagging, plus the synchronous `456.hmmer` result for each core, the worst case on Cortex-X3 and AmpereOne) from Noh et al. @noh-mte-2026.],
) <tab-tagging-costs>

Coarser page-level isolation avoids per-granule metadata by tagging translations instead. Intel Memory Protection Keys (MPK) use four bits in each page-table entry to select one of 16 keys. Of the two bits per key in the thread-local `PKRU` register, one disables all data access and the other disables writes alone @intel-sdm @linux-pkeys.

A process binds mappings to a key once with `pkey_mprotect(2)` @linux-pkey-mprotect. After that, any thread toggles its own access rights with one unprivileged `WRPKRU` instruction, skipping system calls and TLB shootdowns. Because `PKRU` restricts only data loads and stores (leaving instruction fetch unaffected) and any untrusted code in the same address space can run `WRPKRU`, MPK works as an intra-process safety guardrail rather than a hostile-code sandbox @linux-pkeys.

Separating user and kernel address spaces via Page Table Isolation (PTI) defends against Meltdown by switching the `CR3` page-table root on system-call entry and exit (@sec-parallel-translation) @linux-pti. Linux documentation estimates the bare `CR3` switch on the order of a hundred cycles, with `PCID` tagging preserving cached translations across the boundary so user entries survive a kernel call. By default, Linux disables PTI on CPUs with hardware protection against Meltdown. A boot override can still enable it, so the cost to a system-call-heavy service depends on the active policy @linux-pti.

== Encrypted guests and confidential accelerators <sec-confidential-memory>

Main-memory encryption against a compromised hypervisor runs inside the memory controller as cache lines leave the processor package, so ordinary L1, L2, and L3 cache hits never re-run AES. Compute-bound loops that stay inside caches lose only a few percent. That small average misleads teams running network- or storage-heavy guests, because virtualization ownership checks and unencrypted DMA bounce buffers add costs that memory-controller bandwidth figures never show.

Memory encryption alone cannot stop a hostile hypervisor from silently remapping two guest pages to the same physical frame or replaying old ciphertext. AMD Secure Encrypted Virtualization with Secure Nested Paging (SEV-SNP) closes that gap with a system-wide Reverse Map Table (RMP) recording which virtual machine owns each physical page and which guest physical address it maps @amd-sev-snp-2020. Hardware enforces RMP checks during page-table walks and caches verified outcomes in the TLB, so heavy TLB miss rates re-expose ownership checks on every walk.

Intel Trust Domain Extensions (TDX) split those duties inside a hardware-isolated TDX module. A Physical Address Metadata Table (PAMT) tracks page type, size, and trust-domain ownership during page management. Meanwhile, the processor walks a Secure Extended Page Table (Secure EPT) for private guest memory and a host-managed Shared EPT for shared buffers @intel-tdx.

A confidential VM hides its private memory from the host, which raises an immediate problem for an ordinary network card or NVMe controller. Where can the device write incoming data by DMA? Under conventional Linux bounce buffering (`swiotlb`), the guest reserves shared, unencrypted staging pages accessible to the device and host (@fig-bounce-buffer) @linux-coco @linux-swiotlb.#footnote[Linux TDX also supports explicit shared coherent allocations for drivers written around them, so not every DMA transaction has to bounce @linux-coco.]

The device writes incoming bytes into shared RAM. The guest CPU copies the data into private encrypted memory, where the guest must validate every untrusted length and pointer before trusting it. Transmission runs in reverse, copying outgoing bytes back into shared unencrypted RAM for the device to read. Keeping outbound traffic secret from the host still requires separate encryption such as TLS or hardware device encryption.

#figure(
  mf-canvas(504pt, 96pt)[
    #mf-at(4pt, 22pt, mf-node(102pt, 32pt, [Host NIC / NVMe], sub: [untrusted DMA], font-size: 7.4pt))
    #mf-ortho(106pt, 38pt, 168pt, 38pt)
    #mf-at(112pt, 25pt, text(size: 6.7pt, fill: mf-muted)[DMA write])
    #mf-at(168pt, 22pt, mf-node(126pt, 32pt, [Shared SWIOTLB buffer], sub: [unencrypted guest RAM], neutral: true, font-size: 7.4pt))
    #mf-ortho(294pt, 38pt, 372pt, 38pt, accent: true)
    #mf-at(302pt, 23pt, text(size: 6.8pt, fill: mf-accent, weight: "bold")[CPU copy +])
    #mf-at(302pt, 42pt, text(size: 6.6pt, fill: mf-accent)[validate])
    #mf-at(372pt, 22pt, mf-node(128pt, 32pt, [Private guest memory], sub: [encrypted (RMP / Secure EPT)], accent: true, font-size: 7.4pt))
    #mf-at(0pt, 72pt, box(width: 504pt, align(center, text(size: 6.9pt, fill: mf-muted)[Receive copies untrusted bytes into private memory (accented); transmit copies back to shared unencrypted RAM])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Conventional confidential-VM I/O lands device DMA inside a shared unencrypted SWIOTLB bounce buffer, forcing the guest CPU to copy every byte between shared and private memory (accented) @linux-coco @linux-swiotlb.],
) <fig-bounce-buffer>

On the Phoronix memory suite, average overhead relative to each host's ordinary VM was 7.29 percent on SEV-SNP and 4.06 percent on Intel TDX (@tab-confidential-costs) @misono-2025. Idle random-read latency rose by 16 ns on both hosts. First-time memory population of 32 GiB slowed by 59 percent on SEV-SNP and 92 percent on TDX, dropping within 5 percent on a second pass once pages were accepted.

Local `virtio-net` TCP throughput with `vhost` fell 21 percent on SEV-SNP and 60 percent on TDX at full guest CPU load @misono-2025. An ordinary VM with forced `swiotlb` bouncing reproduced 19 percent loss on AMD and 57 percent on Intel @misono-2025. On TDX, that control attributes nearly the whole 60 percent drop to bounce-buffer copying rather than DRAM encryption (@tab-confidential-costs).#footnote[Measured by Misono et al. on Linux 6.8 guests with pinned virtual CPUs on a 96-core AMD EPYC 9654P (SEV-SNP: 32 GiB populate `28.11 s` vs. `17.64 s`) and a dual 56-core Intel Xeon Platinum 8570 (TDX: `29.05 s` vs. `15.15 s`; 32-connection `virtio-net` baseline 302 Gbit/s; Phoronix suite covering MBW, Tinymembench, RAMSpeed/SMP, STREAM, and Cachebench without `t-test1`) @misono-2025.]

Because the two hosts used different CPUs and socket counts, read those numbers against each host's own baseline rather than ranking encryption designs. For confidential VMs, report the worst relevant I/O and page-fault results alongside the average for the workload you measured. Benchmark your actual storage and network paths before deployment.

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

Confidential GPU computing moves the same boundary onto the PCIe link. On the bounce-buffer path for NVIDIA Hopper and Blackwell GPUs, host software places encrypted, authenticated data in shared staging memory. The GPU's DMA engines transfer and decrypt the data into protected device memory @nvidia-cc. When host CPU cores run that encryption, transfer-heavy pipelines hit a CPU encryption wall long before PCIe saturates: early-access Hopper measurements topped out near #box[4 GB/s] of host-to-GPU transfer bandwidth limited by CPU encryption @nvidia-h100-cc-2023.

On supported servers paired with compatible CPUs, Blackwell can bypass software bounce copies with direct protected I/O. This mode uses PCIe device-interface security (TDISP) and link encryption (IDE) @nvidia-cc. Until your target cluster confirms direct protected I/O end to end, treat confidential GPU transfers as a narrow link and reuse weights inside device HBM as heavily as possible (@sec-host-links-uma).

== Pooled memory and stacked dies <sec-pooled-stacked>

Emerging memory hardware in 2026 changes capacity and wiring geometry in ways that stay squarely inside the working-set, reuse, and latency rules of Chapters 2 through 8 (@tab-tier-outlook). Stacking SRAM closer to cores enlarges on-chip cache, widening HBM stacks feeds accelerators faster, and placing DRAM behind PCIe switches recovers stranded server capacity.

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
      [3D-stacked L3], [Shipping], [96 MiB slice, L3 latency], [@amd-9800x3d-spec],
      [HBM4 stack], [Shipping 2026], [2,048b, #box[2.0–3.0 TB/s]], [@jedec-hbm4-release-2025 @samsung-hbm4-2026],
      [Direct CXL 1.1], [Shipping], [214–394 ns, #box[18–52 GB/s]], [@liu-cxl-2024],
      [Switched CXL], [Measured 2.0], [221–600 ns (platform-dep.)], [@guo-cxl-2026 @zhong-octopus-2026],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Shipping status and published latency or bandwidth classes of stacked and pooled memory tiers.],
) <tab-tier-outlook>

Vertically bonded L3 SRAM already ships on both desktop and server processors. AMD's Ryzen 7 9800X3D bonds an extra 64 MiB cache die beneath the Zen 5 compute complex, expanding one chiplet's L3 slice to 96 MiB (marketed as 96 MB) @amd-9800x3d-launch @amd-9800x3d-spec. Moving the cache underneath the compute die preserves thermal headroom while tripling the working set one thread can hold on chip.

A workload can see a sharp drop in DRAM misses if its hot tables, index nodes, or simulation grids occupy between 32 MiB and 96 MiB and it reuses those lines. A streaming pass with no reuse still fetches each line from DRAM once.

High-Bandwidth Memory widens the package bus instead. JEDEC's JESD270-4 HBM4 standard doubles each stack's data interface from 1,024 to 2,048 pins at an 8 Gb/s baseline, delivering #box[2.048 TB/s] per stack @jedec-hbm4-release-2025. Commercial HBM4 shipments announced in February 2026 run at 11.7 Gb/s per pin, nearing #box[3 TB/s] per stack @samsung-hbm4-2026. Wider stacks steepen the GPU roofline's bandwidth slope and move its ridge point to a lower arithmetic intensity (@sec-roofline). Memory-bound matrix-vector products and attention decoding can run faster without a reduction in DRAM row latency. Warps still need coalesced accesses and scratchpad reuse.

A cloud provider can rent out every CPU core on a host while gigabytes of memory on its local DIMMs remain unallocated. That capacity is stranded @li-pond-2023. Putting those DIMMs behind Compute Express Link (CXL) lets other hosts borrow that capacity at a price in distance.

Local DDR5 answers in 111 to 114 ns, whereas four directly attached CXL 1.1 expanders averaged 214 to 394 ns and #box[18 to 52 GB/s] @liu-cxl-2024. Inserting a switch adds hops and serialization. One CXL 2.0 pool behind a single switch measured 220.5 ns and #box[47.2 GB/s] @guo-cxl-2026.

Across newer server platforms, random load-to-use latencies span 230 to 270 ns for direct expansion, 260 to 300 ns for multiported devices, and 490 to 600 ns for switched pools @zhong-octopus-2026.#footnote[Direct CXL 1.1 Intel MLC figures from Liu et al. @liu-cxl-2024; XConn Apollo CXL 2.0 switch on dual Xeon Gold 6530 from Guo, Shriver, and Liu @guo-cxl-2026; random 64-byte P50 load-to-use latencies on Xeon 6 and AMD Turin from Zhong et al. @zhong-octopus-2026.] Because these three studies used different machines, read all of their figures as an operating range rather than a ranking.

Cloud fleet simulations show where that extra distance still pays off. Emulating 64 ns and 140 ns of added latency left 43% and 37% of 158 production cloud workloads within 5% of local performance when placed wholly on remote memory @li-pond-2023. Predictive placement achieved roughly 7% fleet DRAM savings across 8-to-16-socket pools @li-pond-2023.#footnote[Evaluated in Microsoft's Pond CXL memory-pooling study @li-pond-2023.] Both CXL 3.1 and CXL 4.0 define multilevel switched fabrics, fabric managers, and optional hardware-managed coherence across shared memory regions @cxl-spec. The consortium released CXL 4.0 in November 2025 @cxl4-release-2025.

Plan for CXL as a capacity tier for cold pages. No protocol revision makes memory behind a switch as close as a local DIMM, so do not design a shared rack-wide heap around CXL 3.x or 4.0 slides. On-chip cache hits still pay local latency, and pooling can win on hardware cost by reclaiming stranded DRAM for cold data or latency-tolerant jobs. For a pointer chain that misses the last-level cache and reaches a switched pool, the published systems suggest roughly 220 to 600 ns per dependent load @guo-cxl-2026 @zhong-octopus-2026.

If those dependent loads limit throughput, keep hot indexes and pointer chains local. Cheaper remote capacity can hold cold payloads when the extra latency fits the workload.

On your target cluster, check working-set residency for stacked L3, sustained bandwidth for HBM4 or switched CXL, and bounce-buffer copies for encrypted VMs. Before comparing runs, record the test conditions as we did for Host A (@app-testbeds) and check which counters your platform supplies (@app-pmu-map).
