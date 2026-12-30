#import "../memfig.typ": *

= Cross-Vendor Events and Tools

== Events and tools across vendors <app-pmu-map>

Start every profiling session from a diagnostic question rather than a raw hardware counter name. Vendor Performance Monitoring Units (PMUs) expose hundreds of microarchitecture-specific events whose names shift across generations. Two similarly named counters on different processors rarely count the exact same hardware transaction @perf-docs @intel-sdm @amd-ppr @arm-arm.

On one processor, the last-level cache miss event includes both hardware prefetch requests and demand loads. On another, it counts only demand loads that retired after missing the cache. An ARM64 L1 instruction-cache refill counter tracks line fills from L2 into L1i @arm-arm. An x86-64 core splits instruction supply between L1i and a decoded micro-operation cache, so L1i misses alone understate frontend stalls @intel-opt @amd-sog-zen4. Even on one vendor's hybrid CPU, P-cores and E-cores expose separate PMU types (`cpu_core` vs. `cpu_atom` on Linux), requiring explicit PMU selection and separate task pinning (@sec-is-it-memory) @perf-docs.

Where no hardware equivalent exists, leave the gap explicit instead of stretching an unrelated counter. Apple Silicon exposes hardware counters inside Instruments CPU Counters and Processor Trace @apple-instruments-2025, yet macOS exposes neither Linux `perf mem` load-latency sampling nor `perf c2c` modified-line HITM attribution to user space.

On macOS, controlled A/B microbenchmarks such as `b6-line-pingpong` (@sec-false-sharing) answer false-sharing and stride questions that `perf c2c` answers on native Linux. Before scripting a run, check available events or metrics on the target machine with `perf list` on Linux, `ncu --query-metrics` on NVIDIA, or `rocprofv3 --list-avail` on AMD @perf-docs @nvidia-nsight @amd-rocm. The commands `ncu --list-sections` and `rocprof-compute --help` show section names and command options, respectively.

@tab-pmu-map maps the CPU memory questions from Chapters 3 through 11 across Intel, AMD, Arm, and Apple platforms, and @tab-gpu-tool-map maps the GPU questions from Chapters 8, 10, and 11 across NVIDIA, AMD, and Apple Metal tooling.

#figure(
  {
    set text(size: 7.4pt)
    set par(justify: false, leading: 0.38em)
    table(
      columns: (72pt, 108pt, 108pt, 108pt, 108pt),
      align: (left, left, left, left, left),
      stroke: none,
      inset: (x: 3pt, y: 2.6pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Question], [Intel x86-64], [AMD x86-64], [Arm AArch64], [Apple Silicon (macOS)]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Top-down slots & Memory Bound],
      [`perf stat --topdown --td-level 2 --cputype core` (`tma_memory_bound_group`) @intel-tma-adl],
      [`perf stat -M PipelineL1` / `PipelineL2` (Zen 4+, verify via `perf list metricgroup`) @amd-ppr],
      [`STALL_SLOT_BACKEND`, `STALL_BACKEND_MEM` (Topdown Stage 1/2) @arm-arm],
      [Instruments CPU Counters (browse guided Bottlenecks; no Linux `perf`) @apple-instruments-2025],

      [Data-cache misses (L1d / L2 / LLC)],
      [`MEM_LOAD_RETIRED.L1_MISS`, `L2_MISS`, `LONGEST_LAT_CACHE.MISS` @intel-sdm],
      [`ls_dc_fills_from_sys` / `l2_cache_req_stat` / `l3_comb_clstr_state` (PPR family) @amd-ppr],
      [`L1D_CACHE_REFILL`, `L2D_CACHE_REFILL`, `LL_CACHE_MISS_RD` @arm-arm],
      [Instruments CPU Counters (`L1D_CACHE_MISS_LD`; browse L2 misses)],

      [Instruction supply & ITLB],
      [`ICACHE_DATA.STALLS`, `IDQ.DSB_UOPS`, `ITLB_MISSES.WALK_COMPLETED` @intel-opt],
      [`ic_cache_fill_l2`, `de_src_op_disp.op_cache`, `bp_l1_tlb_miss_l2_tlb_miss` @amd-sog-zen4],
      [`L1I_CACHE_REFILL`, `L1I_TLB_REFILL`, `STALL_FRONTEND` @arm-arm],
      [Instruments CPU Counters (browse L1i miss & fetch stalls)],

      [DTLB misses & page walks],
      [`DTLB_LOAD_MISSES.WALK_ACTIVE`, `WALK_COMPLETED` @intel-sdm],
      [`ls_l1_d_tlb_miss.all`, `ls_tablewalker.dside` @amd-ppr],
      [`L1D_TLB_REFILL`, `DTLB_WALK` @arm-arm],
      [Instruments CPU Counters (browse DTLB miss events)],

      [Slow-load address, source & latency],
      [PEBS (`perf mem record`, `LOAD_LATENCY`; includes pipeline queue) @perf-docs],
      [IBS Op (`perf mem record -e ibs_op//`) @perf-docs],
      [SPE (`perf mem record` or `perf record -e arm_spe_0//`) @arm-arm @perf-docs],
      [None (no user-space hardware load-address latency sampler)],

      [False sharing & contested lines],
      [`perf c2c` via PEBS (`XSNP_HITM` local/remote) @perf-docs],
      [`perf c2c` via IBS Op (Zen 3 restrictions noted in man page) @perf-docs],
      [`perf c2c` via SPE (peer-snooping default view) @perf-docs],
      [None (use controlled padding A/B test such as `b6-line-pingpong`)],

      [Branch traces (PGO / BOLT)],
      [LBR (`perf record -j any,u`) @intel-sdm],
      [LBR v2 (Zen 4+) / BRS (`perf record -b`) @amd-ppr],
      [BRBE (`perf record -j any,u`, Armv9.2+) @arm-arm],
      [Instruments Processor Trace @apple-instruments-2025],

      [Off-core DRAM & NUMA traffic],
      [Uncore IMC PMU (`uncore_imc_*/cas_count_*`) @intel-sdm],
      [Data Fabric / UMC PMUs (`amd_df`, `amd_umc`) @amd-ppr],
      [System PMU (`arm_cmn`, `arm_dmc`, SoC-specific)],
      [`powermetrics` / Instruments System Trace (unified LPDDR5)],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Cross-vendor CPU memory-profiling events and tools mapped by diagnostic question; verify exact names on the installed kernel with `perf list` @perf-docs @intel-sdm @amd-ppr @arm-arm @apple-instruments-2025.],
) <tab-pmu-map>

#figure(
  {
    set text(size: 7.5pt)
    set par(justify: false, leading: 0.38em)
    table(
      columns: (84pt, 140pt, 140pt, 140pt),
      align: (left, left, left, left),
      stroke: none,
      inset: (x: 3.5pt, y: 2.8pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([GPU question], [NVIDIA CUDA (Nsight)], [AMD ROCm (ROCprofiler)], [Apple Metal]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Timeline & host-link overlap],
      [`nsys profile` and `nsys stats --report cuda_gpu_trace` @nvidia-nsight],
      [`rocprofv3 --kernel-trace --memory-copy-trace` @amd-rocm],
      [Metal System Trace; command-buffer `GPUStartTime` / `GPUEndTime` @apple-metal],

      [Empirical roofline (L1 / L2 / HBM)],
      [`ncu --set roofline` (hierarchical L1/L2/HBM ceilings) @nvidia-nsight],
      [`rocprof-compute profile` and `analyze` empirical roofline @amd-rocm],
      [Instruments Metal GPU Counters bandwidth vs. ALU utilization],

      [Coalescing & sector efficiency],
      [`ncu --section MemoryWorkloadAnalysis` (32 B sectors per request)],
      [`rocprof-compute` memory chart (`TCP` / `TCC` and HBM traffic)],
      [Xcode Metal Shader Profiler memory-transaction counters],

      [Occupancy & register spills],
      [`ncu --section Occupancy` & `LaunchStats` (local-memory spill traffic)],
      [`rocprof-compute` wave occupancy and VGPR/SGPR scratch spills],
      [Metal pipeline statistics (register allocation and threadgroup occupancy)],

      [Scratchpad bank conflicts],
      [`ncu` shared-memory bank-conflict metrics (`l1tex__data_bank_conflicts*`)],
      [`rocprof-compute` LDS bank-conflict counters],
      [Metal Shader Profiler threadgroup-memory stall counters],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Cross-vendor GPU memory-profiling tools mapped by diagnostic question across NVIDIA Nsight, AMD ROCm, and Apple Metal @nvidia-nsight @amd-rocm @apple-metal.],
) <tab-gpu-tool-map>
