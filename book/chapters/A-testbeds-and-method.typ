#import "../memfig.typ": *

= Testbeds and Method

== Testbed topologies and software versions <app-testbeds>

Every hardware measurement in this book comes from a single probed machine labeled Host A, paired with portable C11 benchmark sources and a native Linux runner in `benchmarks/` so readers can reproduce every sweep on their own x86-64 or ARM64 systems. @tab-testbeds records the exact topology values probed on Host A alongside the commands that printed them.

#figure(
  {
    set text(size: 7.7pt)
    set par(justify: false, leading: 0.39em)
    table(
      columns: (94pt, 224pt, 186pt),
      align: (left, left, left),
      stroke: none,
      inset: (x: 3.5pt, y: 2.6pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Attribute], [Host A (probed value)], [Probe command or source]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Processor & model], [Apple M3 Pro (`Mac15,6`), ARM64], [`sysctl machdep.cpu.brand_string hw.model`],
      [Core topology], [5 P-cores (1 cluster), 6 E-cores (1 cluster)], [`sysctl hw.perflevel0.physicalcpu hw.perflevel1.physicalcpu`],
      [P-core caches], [192 KiB L1i, 128 KiB L1d (8-way, 256 sets), 16 MiB shared L2], [`sysctl hw.perflevel0.l1* l2cachesize`; `b3-set-conflicts`],
      [E-core caches], [128 KiB L1i, 64 KiB L1d, 4 MiB shared L2], [`sysctl hw.perflevel1.l1* l2cachesize`],
      [L1d line vs. L2 granule], [64 B L1d line (`b3`); 128 B L2/fabric granule], [`b3-set-conflicts`; `sysctl hw.cachelinesize`],
      [Base page size], [16,384 bytes (16 KiB native, fixed)], [`sysctl hw.pagesize`],
      [Memory], [18 GiB unified LPDDR5 (19,327,352,832 B; 150 GB/s spec)], [`sysctl hw.memsize`; @apple-m3-pro-specs],
      [Timer & measured clock], [24 MHz timebase; ~3.96–4.07 GHz P-core loop clock], [`sysctl hw.tbfrequency`; `bench_core_ghz()`],
      [OS & kernel], [macOS 26.7.3 (Darwin 25.6.0, arm64)], [`uname -srm`; `sysctl kern.osproductversion`],
      [Compiler & flags], [Apple LLVM 21.0.0 (`clang-2100.4.1.1`), `-O3 -std=c11`], [`cc --version`; `benchmarks/Makefile`],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Probed hardware and software configuration of Host A (Apple M3 Pro); every hardware row was read directly from the machine rather than copied from marketing material except the published unified-memory bandwidth specification @apple-m3-pro-specs.],
) <tab-testbeds>

No single laptop covers every subsystem in a modern systems monograph. Host A cannot demonstrate hard thread-to-CPU pinning, selectable 4 KiB / 64 KiB / 2 MiB page sizes, Linux `perf mem` or `perf c2c` hardware load sampling, `io_uring`, multi-socket NUMA links, discrete PCIe GPUs, Arm MTE, AMD SEV-SNP, Intel TDX, or CXL memory expanders. Rather than collecting distorted timings inside a virtualized Windows Subsystem for Linux container, we retired our Windows desktop as a live benchmark host and grounded x86-64, Linux kernel, discrete GPU, NUMA, and security sections in verified published primary-source studies.#footnote[WSL2 lacks bare-metal PMU load sampling, reliable transparent huge-page control, and unvirtualized NVMe bypass.] The shared Linux build machine compiles every benchmark under `-Wall -Wextra -Werror` across GCC, Clang, and cross-compiled ARM64 targets and runs short correctness smoke tests, never supplying published hardware timings.

== Method and noise floor <app-method>

Every benchmark binary in `benchmarks/` separates configuration scheduling from execution. Passing `--plan` prints a randomized block schedule in which every run index visits every variant once in a fresh shuffled order, and the host runner spawns a brand-new OS process for each line (`run_host_a.sh` on macOS, `run_host_b.sh` on native Linux). Each configuration runs at least 11 independent processes so slow thermal drift or background daemon activity affects every variant uniformly rather than biasing whichever variant runs last @bakhvalov-2024. Raw per-process rows land in `artifacts/host_a/<bench>.raw.csv`, and `benchmarks/summarize.py` derives median and interquartile range (`Q1` to `Q3`) into `*.summary.csv`. We never report a bare arithmetic mean or a single fastest run, and we never edit CSV summaries by hand.

A bandwidth benchmark that skips prefaulting measures the kernel. Write to every page before starting the clock, or do not publish the number. In our 4 KiB reference model, touching a fresh 1 GiB anonymous buffer triggers 262,144 minor page faults at roughly 2 µs each (0.52 s total), dwarfing the 18 ms required to stream 1.07 GB across #box[60 GB/s] DRAM. Prefaulting with reads fails in the opposite direction: reading untouched anonymous pages maps every virtual page onto one shared zero page, letting the timed loop reread cached lines and report impossible multi-hundred-gigabyte rates. Our harness calls `prefault_write()` on every allocated buffer before timing, writes explicit `MADV_NOHUGEPAGE` or `MADV_HUGEPAGE` policies on Linux so system-wide THP defaults cannot silently alter a run, and consumes results through compiler barriers so `-O3` cannot elide the timed work. When first-touch fault cost itself is the quantity under study, measure it in a dedicated test and label it explicitly.

An unpinned benchmark on a hybrid CPU times two different processors and reports their average, which describes neither. Name the core type, and publish the median with its spread. On native Linux, `bench_steer()` pins the process to a verified P-core or E-core ID from `/sys/devices/cpu_core/cpus` or `cpu_atom/cpus` via `sched_setaffinity(2)` while leaving the SMT sibling idle, and logs governors and turbo state @perf-docs. macOS offers no hard CPU pinning on Apple Silicon: `run_host_a.sh` requests `QOS_CLASS_USER_INTERACTIVE` for P-cores and `QOS_CLASS_BACKGROUND` for E-cores, logging the actual CPU number before and after each measurement alongside a self-timed dependent-XOR loop (`bench_core_ghz()`) that detects frequency scaling directly.

That self-check prevented a silent distortion on Host A. Even on AC power, `QOS_CLASS_BACKGROUND` confined threads to E-cores while letting macOS swing the E-core clock between 0.74 GHz and 2.75 GHz across runs, inflating apparent nanosecond latencies arbitrarily; similarly, macOS occasionally demoted unattended background sessions onto E-cores despite a P-core QoS request. We therefore verified P-core CPU IDs and 3.96 to 4.07 GHz loop clocks on every published P-core sweep and withheld raw E-core nanosecond timings rather than publishing DVFS artifacts as cache latency.

@tab-noise-floor summarizes representative Host A P-core medians, quartiles, and relative interquartile ranges (`(Q3 - Q1) / median`) across our benchmark classes. Tight single-level latency and coherence tests settle near 0.2 to 4 percent relative spread, whereas large unpinned DRAM copies (`b4-copy-bandwidth`) show 10 to 19 percent spread as macOS background traffic shares the unified LPDDR5 pool. We treat any measured difference inside a benchmark's observed interquartile spread as no difference.

#figure(
  {
    set text(size: 7.7pt)
    set par(justify: false, leading: 0.4em)
    table(
      columns: (68pt, 56pt, 78pt, 38pt),
      align: (left, right, right, right),
      stroke: none,
      inset: (x: 3pt, y: 2.8pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Benchmark slice], [Median], [Q1 – Q3], [IQR]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [`b1` 32 KiB L1d], [1.048 ns], [1.043 – 1.056], [1.25%],
      [`b1` 256 MiB DRAM], [112.2 ns], [111.8 – 112.6], [0.73%],
      [`b2` 32 chains], [15.78 GB/s], [15.49 – 16.01], [3.26%],
      [`b4` 256 MiB `memcpy`], [41.17 GB/s], [38.41 – 42.87], [10.84%],
      [`b5` 64 MiB DTLB], [14.01 ns], [13.97 – 14.07], [0.71%],
      [`b6` 64 B atomic], [1.793 ns], [1.791 – 1.795], [0.24%],
      [`b16` packed 4 × 4], [28.21 GFLOP/s], [27.79 – 28.49], [2.47%],
      [`b17` batched 64], [1,539 Mmsg/s], [1,424 – 1,640], [14.0%],
      [`b18` Swiss 2M keys], [11.36 ns], [11.25 – 11.42], [1.51%],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Measured Host A P-core medians, quartiles, and relative interquartile spread (`n = 11` separate processes per row) from `artifacts/host_a/*.summary.csv`.],
) <tab-noise-floor>
