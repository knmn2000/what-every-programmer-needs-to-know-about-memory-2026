// Dynamically indexed two-column Subject Index.
// Every page number is computed at compile time from live section labels so
// references remain exact across reflows and every page number is a PDF link.

#import "template.typ": heading-blue, ink, rule-muted

#pagebreak()

#heading(level: 1, numbering: none)[Subject Index]

#set text(font: "Libertinus Serif", size: 8.6pt, fill: ink)
#set par(leading: 0.44em, spacing: 0.28em, justify: false)

#let idx-letter(letter) = block(above: 0.72em, below: 0.36em, sticky: true)[
  #text(font: "Libertinus Serif", size: 9.6pt, weight: "bold", fill: heading-blue)[#letter]
  #v(-0.08em)
  #line(length: 100%, stroke: 0.35pt + rule-muted)
]

#let idx-entry(term, ..labels) = block(above: 0pt, below: 0.24em, breakable: false)[
  #set par(hanging-indent: 1em, leading: 0.42em, justify: false)
  #term#h(0.4em)#context {
    let pairs = ()
    for lbl in labels.pos() {
      let matches = query(lbl)
      assert(matches.len() > 0, message: "Missing index label: " + repr(lbl))
      let loc = matches.first().location()
      let p = counter(page).at(loc).first()
      pairs.push((p, loc))
    }
    let sorted = pairs.sorted(key: x => x.at(0))
    let unique = ()
    let seen = ()
    for item in sorted {
      let p = item.at(0)
      if not seen.contains(p) {
        seen.push(p)
        unique.push(item)
      }
    }
    unique.map(x => link(x.at(1))[#x.at(0)]).join([, ])
  }
]

#idx-letter("A")
#idx-entry([Acquire-release ordering], <sec-acquire-release>, <sec-case-spsc>)
#idx-entry([Address translation], <sec-private-address-space>, <sec-page-walk>, <sec-parallel-translation>)
#idx-entry([Aliasing, compiler], <sec-provenance>, <sec-restrict-mut>)
#idx-entry([AMAT (average memory access time)], <sec-cache-hierarchy>)
#idx-entry([Apple M3 Pro (Host A)], <sec-three-machines>, <app-testbeds>, <app-method>)
#idx-entry([Arenas and bump allocation], <sec-provenance>, <sec-play-allocation>)
#idx-entry([Arithmetic intensity], <sec-roofline>, <sec-case-gpu-pipeline>)
#idx-entry([Array of Structures (AoS) vs. SoA], <sec-play-layout>)
#idx-entry([Associativity, set], <sec-address-to-set>, <sec-vipt-strides>)
#idx-entry([Auto-vectorization], <sec-restrict-mut>)

#idx-letter("B")
#idx-entry([Bandwidth vs. latency], <sec-three-quantities>, <sec-littles-law>, <sec-is-it-memory>)
#idx-entry([Bank conflicts, DRAM], <sec-banks-bank-groups>)
#idx-entry([Bank conflicts, GPU shared memory], <sec-sectors-scratchpad>, <sec-case-gpu-pipeline>)
#idx-entry([Bank groups (DDR5)], <sec-banks-bank-groups>)
#idx-entry([BOLT and binary layout], <sec-code-layout>)
#idx-entry([Branch Target Buffer (BTB)], <sec-branch-targets>)
#idx-entry([B-tree vs. red-black tree], <sec-case-lookups>)

#idx-letter("C")
#idx-entry([Cache coherence (MESI / MOESI)], <sec-coherence-directory>)
#idx-entry([Cache line (64 B / 128 B)], <sec-cache-hierarchy>, <sec-address-to-set>, <sec-false-sharing>)
#idx-entry([cgroups v2 memory limits], <sec-cgroups-psi>)
#idx-entry([Coalescing, GPU memory], <sec-sectors-scratchpad>, <sec-layout-heap-gpu>)
#idx-entry([Confidential computing (SEV-SNP / TDX)], <sec-confidential-memory>)
#idx-entry([Contiguous PTE / mTHP], <sec-tlb-reach>, <sec-reclaim-mglru>)
#idx-entry([Copy-on-write (`fork`)], <sec-private-address-space>, <sec-folios-faults>)
#idx-entry([CXL (Compute Express Link)], <sec-numa-cxl>, <sec-pooled-stacked>)

#idx-letter("D")
#idx-entry([DDR5 channels and sub-channels], <sec-banks-bank-groups>, <sec-refresh-ecc>)
#idx-entry([Decoded-op cache (DSB / uop cache)], <sec-instruction-supply>)
#idx-entry([Direct I/O (`O_DIRECT`)], <sec-io-uring>, <sec-play-placement>)
#idx-entry([Directory-based coherence], <sec-coherence-directory>, <sec-non-inclusive-l3>)
#idx-entry([Double buffering, GPU], <sec-host-links-uma>, <sec-case-gpu-pipeline>)
#idx-entry([DRAM cell (1T1C) and destructive read], <sec-sram-dram>)
#idx-entry([DRAM refresh], <sec-refresh-ecc>)

#idx-letter("E")
#idx-entry([ECC and on-die ECC], <sec-refresh-ecc>)
#idx-entry([eDRAM (embedded DRAM)], <sec-sram-dram>)
#idx-entry([Escape analysis (Go)], <sec-gc-scan>)
#idx-entry([Eytzinger layout], <sec-case-lookups>)

#idx-letter("F")
#idx-entry([False sharing], <sec-false-sharing>, <sec-case-spsc>, <sec-which-line>)
#idx-entry([First-touch NUMA allocation], <sec-numa-cxl>, <sec-play-placement>)
#idx-entry([Folios (Linux memory management)], <sec-folios-faults>, <sec-reclaim-mglru>)
#idx-entry([Frontend bound stalls], <sec-instruction-supply>, <sec-is-it-memory>)

#idx-letter("G")
#idx-entry([Garbage collection and pointer scanning], <sec-gc-scan>)
#idx-entry([GEMM tiling and panel packing], <sec-case-gemm>)
#idx-entry([`go tool pprof` (`alloc_space` vs. `inuse_space`)], <sec-layout-heap-gpu>)

#idx-letter("H")
#idx-entry([Hardware prefetcher], <sec-cache-hierarchy>, <sec-littles-law>)
#idx-entry([HBM (High Bandwidth Memory)], <sec-banks-bank-groups>, <sec-roofline>, <sec-pooled-stacked>)
#idx-entry([HITM (Hit Modified)], <sec-coherence-directory>, <sec-which-line>)
#idx-entry([Hot/cold splitting (code and data)], <sec-code-layout>, <sec-play-layout>)
#idx-entry([Huge pages (THP / mTHP / 16 KiB)], <sec-tlb-reach>, <sec-itlb-text>, <sec-play-placement>)
#idx-entry([Hybrid cores (P-core / E-core)], <sec-cache-hierarchy>, <app-testbeds>)

#idx-letter("I")
#idx-entry([Instruction cache (L1i) and iTLB], <sec-instruction-supply>, <sec-itlb-text>)
#idx-entry([IOMMU and device translation], <sec-shootdowns>)
#idx-entry([`io_uring` and registered buffers], <sec-io-uring>, <sec-play-placement>)

#idx-letter("K")
#idx-entry([Kernel fusion, GPU], <sec-case-gpu-pipeline>)
#idx-entry([KPTI (Kernel Page-Table Isolation)], <sec-tagging-isolation>)
#idx-entry([Kubernetes memory working set], <sec-cgroups-psi>)

#idx-letter("L")
#idx-entry([Little's Law and miss concurrency], <sec-littles-law>, <sec-case-gemm>)
#idx-entry([LLM decode vs. prefill arithmetic intensity], <sec-roofline>)
#idx-entry([Loop tiling and working-set budgets], <sec-play-budgets>, <sec-case-gemm>)
#idx-entry([LTO (Link-Time Optimization)], <sec-code-layout>)

#idx-letter("M")
#idx-entry([Memory-level parallelism (MLP)], <sec-littles-law>, <sec-play-allocation>)
#idx-entry([Memory models (TSO vs. ARM64)], <sec-store-buffers>, <sec-acquire-release>)
#idx-entry([Memory Tagging Extension (MTE)], <sec-tagging-isolation>)
#idx-entry([MGLRU (Multi-Generational LRU)], <sec-reclaim-mglru>)
#idx-entry([`mmap` and page-cache collapse], <sec-mmap-collapse>, <sec-play-placement>)

#idx-letter("N")
#idx-entry([Non-inclusive L3 cache], <sec-non-inclusive-l3>)
#idx-entry([Non-temporal / streaming stores], <sec-write-ownership>, <sec-play-budgets>)
#idx-entry([Nsight Systems / Nsight Compute / `rocprofv3`], <sec-layout-heap-gpu>, <app-pmu-map>)
#idx-entry([NUMA placement and remote hops], <sec-numa-cxl>, <sec-play-placement>)

#idx-letter("O")
#idx-entry([Occupancy, GPU warps], <sec-warps-occupancy>, <sec-layout-heap-gpu>)
#idx-entry([Ownership read (RFO)], <sec-write-ownership>)

#idx-letter("P")
#idx-entry([Page cache], <sec-mmap-collapse>, <sec-cgroups-psi>)
#idx-entry([Page fault (minor vs. major) and prefaulting], <sec-folios-faults>, <sec-play-placement>)
#idx-entry([Page-table walk (4-level / 5-level)], <sec-page-walk>)
#idx-entry([`pahole` and Clang record layouts], <sec-play-layout>, <sec-layout-heap-gpu>)
#idx-entry([`perf c2c` and `perf mem`], <sec-which-line>, <app-pmu-map>)
#idx-entry([PGO (Profile-Guided Optimization)], <sec-code-layout>)
#idx-entry([Pinned host memory], <sec-host-links-uma>, <sec-case-gpu-pipeline>)
#idx-entry([PMU event mapping (Intel / AMD / Arm / Apple)], <app-pmu-map>)
#idx-entry([Pointer provenance], <sec-provenance>)
#idx-entry([Prefetching, software (`__builtin_prefetch`)], <sec-case-lookups>)
#idx-entry([Pressure Stall Information (PSI)], <sec-cgroups-psi>, <sec-is-it-memory>)
#idx-entry([Protection keys (PKU)], <sec-tagging-isolation>)

#idx-letter("R")
#idx-entry([Reclaim (`kswapd` vs. direct)], <sec-reclaim-mglru>)
#idx-entry([`restrict` (C) and `&mut` (Rust)], <sec-restrict-mut>)
#idx-entry([Ring buffer (SPSC)], <sec-case-spsc>)
#idx-entry([Roofline model], <sec-roofline>, <sec-layout-heap-gpu>)
#idx-entry([Row buffer (hit / empty / conflict)], <sec-banks-bank-groups>)
#idx-entry([Rowhammer and refresh mitigation], <sec-refresh-ecc>)

#idx-letter("S")
#idx-entry([Sectors, GPU memory (32-byte)], <sec-sectors-scratchpad>, <sec-layout-heap-gpu>)
#idx-entry([Set-conflict thrashing and stride padding], <sec-vipt-strides>, <sec-case-gemm>)
#idx-entry([Shared memory, GPU scratchpad], <sec-sectors-scratchpad>, <sec-case-gpu-pipeline>)
#idx-entry([Small-buffer optimization (SBO)], <sec-inline-storage>)
#idx-entry([SRAM cell (6T)], <sec-sram-dram>)
#idx-entry([Store buffer and store-load bypass], <sec-store-buffers>)
#idx-entry([Struct padding and alignment], <sec-play-layout>, <sec-layout-heap-gpu>)
#idx-entry([Swiss tables and SIMD group probing], <sec-case-lookups>)

#idx-letter("T")
#idx-entry([3D V-Cache and die stacking], <sec-pooled-stacked>)
#idx-entry([TLB reach and multi-level TLB], <sec-tlb-reach>, <sec-play-budgets>)
#idx-entry([TLB shootdowns and `INVLPGB`], <sec-shootdowns>)
#idx-entry([Top-Down Microarchitecture Analysis (TMA)], <sec-is-it-memory>, <app-pmu-map>)

#idx-letter("U")
#idx-entry([Unified memory architecture (UMA)], <sec-host-links-uma>)
#idx-entry([USE method (Utilization, Saturation, Errors)], <sec-is-it-memory>)

#idx-letter("V")
#idx-entry([VIPT (virtually indexed, physically tagged)], <sec-parallel-translation>)

#idx-letter("W")
#idx-entry([Warps and latency hiding], <sec-warps-occupancy>)
#idx-entry([Write-allocate and write-back], <sec-write-ownership>)

#idx-letter("Z")
#idx-entry([`zram` and `zswap`], <sec-reclaim-mglru>)
