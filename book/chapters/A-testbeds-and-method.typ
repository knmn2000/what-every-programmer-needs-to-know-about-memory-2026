#import "../memfig.typ": *

= Testbeds and Method

== Testbed topologies and software versions <app-testbeds>

Every hardware measurement in this book comes from a single probed machine labeled Host A, paired with portable C11 benchmark binaries in `benchmarks/` that compile and run on x86-64 and ARM64 Linux as well as macOS. A helper script (`run_host_b.sh`) automates sweeps on hybrid Intel Linux hosts, while readers on uniform Linux servers can run the binaries directly with `taskset` and `summarize.py`. @tab-testbeds records the exact topology values probed on Host A alongside the commands that printed them.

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
      [Timer & measured clock], [24 MHz timebase; 3.72–4.07 GHz P-core median loop clock], [`sysctl hw.tbfrequency`; `bench_core_ghz()`],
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

No single laptop covers every subsystem in a modern systems monograph. On Host A we cannot measure Linux-only features such as hard thread pinning, selectable 4 KiB / 64 KiB / 2 MiB page sizes, `perf mem` or `perf c2c`, or `io_uring`. Nor does it carry server hardware such as multi-socket NUMA links, discrete PCIe GPUs, Arm MTE, AMD SEV-SNP, Intel TDX, or CXL expanders. Rather than collecting distorted timings inside a virtualized Windows Subsystem for Linux container, we retired our Windows desktop as a live benchmark host and grounded those sections in verified published primary-source studies.#footnote[WSL2 lacks bare-metal PMU load sampling, reliable transparent huge-page control, and unvirtualized NVMe bypass.] The shared Linux build machine compiles every benchmark under `-Wall -Wextra -Werror` across GCC, Clang, and cross-compiled ARM64 targets and runs short correctness smoke tests, never supplying published hardware timings.

== Method and noise floor <app-method>

Every benchmark binary in `benchmarks/` separates configuration scheduling from execution. Passing `--plan` prints a randomized block schedule in which every run index visits every variant once in a fresh shuffled order, and the host runner spawns a brand-new OS process for each line (`run_host_a.sh` on macOS, `run_host_b.sh` on hybrid Intel Linux). Each configuration runs at least 11 independent processes so slow thermal drift or background daemon activity affects every variant uniformly rather than biasing whichever variant runs last @bakhvalov-2024. Summary tables (`*.summary.csv`) and environment metadata (`*.env.json`) for all ten benchmarks live in `artifacts/host_a/`, along with raw per-process rows (`*.raw.csv`) for `b1` through `b4`; `benchmarks/summarize.py` computes every median and interquartile range (`Q1` to `Q3`). We never report a bare arithmetic mean or a single fastest run, and we never edit CSV summaries by hand.

A bandwidth benchmark that skips prefaulting measures the kernel. Write to every page before starting the clock, or do not publish the number. In our 4 KiB reference model, touching a fresh 1 GiB anonymous buffer triggers 262,144 minor page faults at roughly 2 µs each (0.52 s total), dwarfing the 18 ms required to stream 1.07 GB across #box[60 GB/s] DRAM. Prefaulting with reads fails in the opposite direction: reading untouched anonymous pages maps every virtual page onto one shared zero page, letting the timed loop reread cached lines and report impossible multi-hundred-gigabyte rates. Our harness calls `prefault_write()` on every allocated buffer before timing, writes explicit `MADV_NOHUGEPAGE` or `MADV_HUGEPAGE` policies on Linux so system-wide THP defaults cannot silently alter a run, and consumes results through compiler barriers so `-O3` cannot elide the timed work. When first-touch fault cost itself is the quantity under study, measure it in a dedicated test and label it explicitly.

An unpinned benchmark on a hybrid CPU times two different processors and reports their average, which describes neither. Name the core type, and publish the median with its spread. On hybrid Intel Linux, `run_host_b.sh` pins single-threaded runs to one verified P-core or E-core ID from `/sys/devices/cpu_core/cpus` or `cpu_atom/cpus` via `taskset` while leaving the SMT sibling idle, and logs governors and turbo state @perf-docs; multithreaded Linux runs (`b6`, `b13`, `b17`) need one CPU mask per worker thread so workers do not serialize on a single core. macOS offers no hard CPU pinning on Apple Silicon: `run_host_a.sh` requests `QOS_CLASS_USER_INTERACTIVE` for P-cores and `QOS_CLASS_BACKGROUND` for E-cores, logging the CPU ID before and after each measurement alongside a post-body dependent-XOR loop (`bench_core_ghz()`) that detects frequency scaling directly.

That self-check prevented a silent distortion on Host A. Even on AC power, `QOS_CLASS_BACKGROUND` confined threads to E-cores while letting macOS swing the E-core clock between 0.74 GHz and 2.75 GHz across runs, inflating apparent nanosecond latencies arbitrarily; similarly, macOS demoted unattended background sessions onto E-cores despite a P-core QoS request. We therefore verified P-core CPU IDs and sustained 3.72 to 4.07 GHz median loop clocks across all ten published sweeps, withholding raw E-core nanosecond timings rather than publishing DVFS artifacts as cache latency. To be transparent about test conditions, the six later sweeps (`b5`, `b6`, `b13`, `b16`, `b17`, `b18`) ran on battery power with low-power mode disabled at host load averages of 2.7 to 4.3, as logged in their `.env.json` files; every published run stayed on P-cores above 3.57 GHz.

@tab-noise-floor pulls representative Host A P-core medians, quartiles, and relative interquartile ranges (`(Q3 - Q1) / median`) directly from `artifacts/host_a/*.summary.csv`. Tight single-level latency and coherence tests settle near 0.2 to 3.3% relative spread, whereas large unpinned DRAM copies in `b4-copy-bandwidth` span 7.1 to 18.6% across fast 32–256 MiB variants (and up to 40.8% on short 64 KiB cache-resident streaming loops) as macOS background traffic shares the unified LPDDR5 pool. We treat any measured difference inside a benchmark's observed interquartile spread as no difference.

#figure(
  {
    let lookup(raw, variant, pval, metric) = {
      let hit = raw.slice(1).find(r => r.at(2) == "pcore" and r.at(3) == variant and r.at(5) == pval and r.at(6) == metric)
      (float(hit.at(9)), float(hit.at(10)), float(hit.at(11)))
    }
    let fmt-num(x, d) = {
      let r = calc.round(x, digits: d)
      if d == 0 {
        let s = str(int(r))
        if s.len() > 3 { s.slice(0, s.len() - 3) + "," + s.slice(s.len() - 3) } else { s }
      } else {
        let s = str(r)
        if not s.contains(".") { s = s + "." }
        let parts = s.split(".")
        let frac = parts.at(1)
        while frac.len() < d { frac = frac + "0" }
        parts.at(0) + "." + frac
      }
    }
    let row(label, raw, variant, pval, metric, unit, d) = {
      let (med, q1, q3) = lookup(raw, variant, pval, metric)
      let iqr = (q3 - q1) / med * 100.0
      (
        label,
        [#fmt-num(med, d) #unit],
        [#fmt-num(q1, d) – #fmt-num(q3, d)],
        [#fmt-num(iqr, 2)%],
      )
    }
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
      ..row([`b1` 32 KiB L1d], csv("../../artifacts/host_a/b1-latency-staircase.summary.csv"), "random-chase", "32768", "load_latency", "ns", 3),
      ..row([`b1` 256 MiB DRAM], csv("../../artifacts/host_a/b1-latency-staircase.summary.csv"), "random-chase", "268435456", "load_latency", "ns", 1),
      ..row([`b2` 32 chains], csv("../../artifacts/host_a/b2-mlp-chains.summary.csv"), "chase-256MiB", "32", "bandwidth", "GB/s", 2),
      ..row([`b4` 256 MiB `memcpy`], csv("../../artifacts/host_a/b4-copy-bandwidth.summary.csv"), "memcpy", "268435456", "copy_bandwidth", "GB/s", 2),
      ..row([`b5` 64 MiB DTLB], csv("../../artifacts/host_a/b5-translation.summary.csv"), "native-16k", "67108864", "load_latency", "ns", 2),
      ..row([`b6` 64 B atomic], csv("../../artifacts/host_a/b6-line-pingpong.summary.csv"), "false-sharing", "64", "ns_per_op", "ns", 3),
      ..row([`b16` packed 4 × 4], csv("../../artifacts/host_a/b16-gemm-stages.summary.csv"), "packed-simd", "2048", "throughput", "GFLOP/s", 2),
      ..row([`b17` batched 64], csv("../../artifacts/host_a/b17-spsc-stages.summary.csv"), "batched-64", "4096", "throughput", "Mmsg/s", 0),
      ..row([`b18` Swiss 2M keys], csv("../../artifacts/host_a/b18-lookup-stages.summary.csv"), "swiss-simd", "2097152", "latency", "ns", 2),
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Measured Host A P-core medians, quartiles, and relative interquartile spread (`n = 11` separate processes per row), loaded directly from `artifacts/host_a/*.summary.csv`.],
) <tab-noise-floor>
