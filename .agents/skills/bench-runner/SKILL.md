---
name: bench-runner
description: Build and run the monograph's microbenchmarks and capture profiler output. Trigger when writing code in benchmarks/, running a measurement on Host A (Apple M3 Pro) or Host B (i7-14700K with RTX 5070 Ti), writing CSV into artifacts/, preparing the offline Makefile harness, or pasting perf, pahole, ncu or nsys output into a chapter.
---

# Bench Runner

Produce measurements that a skeptical reader can rerun. No number reaches the manuscript unless its CSV and environment record exist in `artifacts/`.

## Hosts

| | Host A | Host B | Dev host |
|---|---|---|---|
| CPU | Apple M3 Pro, ARM64, weak ordering | Intel i7-14700K, x86-64 TSO, 8 P-cores and 12 E-cores | Intel i5-8300H |
| GPU | Integrated, unified LPDDR5 | RTX 5070 Ti over PCIe | None used |
| Base page | 16 KiB | 4 KiB, plus THP and mTHP | 4 KiB |
| L1d line | 64 bytes, to confirm with `b3` | 64 bytes | 64 bytes |
| Coherence granule | 128 bytes in L2 and the fabric (`sysctl hw.cachelinesize`) | 64 bytes, with 128-byte L2 prefetch pairs when the spatial prefetcher is on | 64 bytes |
| OS | macOS | Native Linux | Linux, shared by many jobs |
| Use | Published results | Published results | Build and smoke tests only |

- Host B must boot native Linux. WSL2 lacks the memory-sampling events, huge-page controls and direct I/O path these benchmarks need.
- Never publish a number from the dev host. Other work shares its cores and disk. Follow that machine's own heavy-job lock and disk checks when building there.
- Neither published host supports MTE, SEV-SNP or TDX. Cite measurements for those.

## Benchmarks

| ID | Measures | Sweep | Hosts |
|---|---|---|---|
| `b1-latency-staircase` | Random cyclic pointer chase, ns per load | 4 KiB to 512 MiB; P-core and E-core | A, B |
| `b2-mlp-chains` | Throughput of independent chains against Little's Law | 1, 2, 4, 8, 16, 32 chains | A, B |
| `b3-set-conflicts` | Column traversal cost | Power-of-two strides; +64 B and +256 B padding | A, B |
| `b4-copy-bandwidth` | Scalar loop, `memcpy`, `REP MOVSB`, streaming stores | Size across the L3 boundary | A, B (`REP MOVSB` on B only) |
| `b5-translation` | Warmed random page walk; first-touch cost reported separately | 4 KiB, 64 KiB mTHP, 2 MiB THP; native 16 KiB | A, B |
| `b6-line-pingpong` | False sharing and atomic increments | Offsets 8, 64, 128 B; 1 to N threads; batched | A, B |
| `b7-storage-boundary` | `pread`, `mmap`, `io_uring` direct with fixed buffers | Queue depth; 1 GiB and 8 GiB files under `MemoryMax=2G` | B |
| `b8-gpu-memory` | (a) CPU and GPU contention; (b) PCIe DMA, transpose, fusion, roofline | Per variant | A for (a), B for (b) |
| `b9-frontend-footprint` | Cycles per instruction for a chain of small functions | Code footprint across L1i and decoded-op cache | A, B |
| `b10-btb-density` | Cycles per taken branch for always-taken direct jumps | Branch count across BTB capacity | A, B |
| `b11-code-layout-stages` | Throughput and Frontend-Bound share of one binary | `-O3`, `+PGO`, `+LTO`, `+BOLT` | B |
| `b12-handoff-latency` | Core-to-core latency for reading a line another core holds modified | Same cluster, cross-cluster, P/E pairs | A, B |
| `b13-store-buffer-litmus` | Forbidden and allowed outcomes for store-buffering and message-passing | Plain vs. acquire/release vs. seq-cst | A, B |
| `b14-vectorize-aliasing` | Elements per cycle and emitted assembly with and without no-alias | Plain pointers vs. `restrict` / Rust `&mut` | A, B |
| `b15-gc-pointer-scan` | Go collector CPU time and bytes scanned for equal live heaps | Pointer graph vs. integer-indexed arena | A, B |
| `b16-gemm-stages` | GFLOP/s and L1 misses per stage of a 2,048 × 2,048 double product | Stages 0–4 (`ijk`, `ikj`, tiled, padded, SIMD) | A, B |
| `b17-spsc-stages` | Messages per second and modified-line handoffs per message | Mutex, naive atomic ring, 128 B shadow-cursor ring | A, B |
| `b18-lookup-stages` | ns per lookup, single and batched | Red-black tree, B-tree, SIMD Swiss table | A, B |

If `state/syllabus_v2.json` uses different IDs, the syllabus wins. Rename here.

`b3` and `b6` settle the two sizes on Host A. For `b3`, read 16 lines at a 16 KiB stride, half at page offset 0 and half at offset 64. With 64-byte L1d lines they fill two sets of 8 ways and fit. With 128-byte lines they share one set and thrash. For `b6`, contention at 64-byte spacing that disappears at 128 bytes shows the coherence granule. `hw.cachelinesize` reports only the granule.

`b4` streams on both hosts. Host B uses non-temporal stores (`MOVNTDQ` or the AVX form) with a closing `SFENCE`. Host A uses `STNP` pairs, a `DC ZVA` variant, and the platform `memcpy`. `STNP` is only a hint, so compare it with ordinary `STP` stores before you call the result streaming. `DC ZVA` zeroes a block, so read its size from `DCZID_EL0` and store the whole block afterwards.

`b7` runs inside a memory limit so that the data set never has to exceed the owner's RAM:

```bash
dd if="$NVME_FILE" iflag=nocache count=0   # evict the 8 GiB file first
systemd-run --user --scope -p MemoryMax=2G -p MemorySwapMax=0 -- "$BENCH" "$NVME_FILE"
```

Evict the file before every run. Pages already cached are charged to the group that read them first, and they escape the limit. Record `memory.max`, `memory.events` and `memory.stat` from the scope in the environment file.

`b5` has a likely surprise. Intel documents no merging of adjacent page-table entries, so 64 KiB mTHP should cut faults on Host B and may leave the warmed walk almost unchanged. Report what happens.

## Before timing

1. **Discover the topology.** Read it at run time and never hard-code CPU numbers.
   - Linux: `/sys/devices/cpu_core/cpus`, `/sys/devices/cpu_atom/cpus`, `lscpu -C`, `thread_siblings_list`.
   - macOS: `sysctl hw.perflevel0 hw.perflevel1 hw.cachelinesize hw.pagesize hw.tbfrequency`.
2. **Pin or steer the thread.**
   - Linux: `sched_setaffinity` or `taskset -c`. Keep the SMT sibling idle.
   - macOS has no hard pinning on Apple Silicon. `QOS_CLASS_USER_INTERACTIVE` favors P-cores, and `QOS_CLASS_BACKGROUND` confines a thread to E-cores. Record the cluster that ran, using `powermetrics`.
3. **Fix and log the frequency.** On Linux set the `performance` governor, record `intel_pstate/no_turbo`, and log measured cycles beside wall time. macOS offers no control, so log cluster frequency during the run. Convert ns to cycles only with a measured clock.
4. **Prefault with writes.** Read faults on anonymous memory map a shared zero page and make later reads look impossibly fast.
5. **Warm up.** Run at least one full untimed pass, and more until two passes agree within the noise floor.
6. **Defeat the prefetcher honestly.** Use one random cycle through all nodes, with one node per line (per 128 bytes on Host A, so that two nodes never share an L2 line), and state the seed.
7. **Keep the work alive.** Consume the result, and check in the disassembly that the loop survived.
8. **Batch short operations.** Each timed sample lasts at least 1 ms, because the timer tick may be tens of nanoseconds.
9. **Restore the machine.** Save every changed setting (THP, governor, turbo) and put it back on exit, including after a failure. Changing system settings on a host needs its owner's approval.

## Statistics

- Run each configuration at least 11 times as separate processes, in randomized order.
- Report the median and the interquartile range. Never report a mean alone, or the best run.
- Measure the noise floor by comparing a configuration with itself. A difference inside that floor is no difference.
- Keep outliers in the raw CSV. If you exclude a run, record the reason.

## Sanity checks

Stop and investigate if any of these fail:

- L1 latency falls outside 3 to 6 cycles.
- Bandwidth exceeds the channel's theoretical peak.
- `b2` throughput exceeds chains times 64 bytes divided by the `b1` latency.
- A size step appears where no cache or TLB boundary exists.
- P-core and E-core results are identical, which usually means pinning failed.

## Output

```text
artifacts/<host>/<bench-id>.raw.csv       one row per run
artifacts/<host>/<bench-id>.summary.csv   median and quartiles
artifacts/<host>/<bench-id>.env.json      machine state for the run
artifacts/<host>/captures/<name>.txt      verbatim tool output
```

Raw columns:

```text
run_id,bench,host,core_type,variant,param,param_value,metric,unit,run_index,value
```

Summary columns:

```text
bench,host,core_type,variant,param,param_value,metric,unit,n,median,q1,q3
```

- `host` is `host_a` or `host_b`. Leave out machine names, user names and addresses.
- `param_value` is a plain number in base units: bytes, chains or threads.
- `unit` says `GB/s` for decimal rates and `MiB` for binary capacities.
- The environment record holds CPU model, core type, OS and kernel, compiler and flags, frequency policy, page-size settings, DIMM configuration, git revision and command line.

Derive the summary from the raw file by script, and never edit either by hand. The plots read the summary file.

## Offline harness

Host B may be off. Build so its owner can run everything with four commands and send back one directory:

```bash
make check     # tools, kernel, topology, permissions; changes nothing
make build
make run       # or: make run BENCH=b1-latency-staircase
make bundle    # packs artifacts/ for copying back
```

- `make check` prints each missing dependency with the reason it is needed.
- `make run` resumes after an interruption and skips finished benchmarks.
- Steps that need root sit in a separate `make tune` target that prints what it will change. `make restore` undoes it.
- Test the full sequence on the dev host with tiny sizes before asking for time on Host B.

Until results arrive, mark the plot `PENDING` in the syllabus and leave it out of the manuscript. Never fill the gap with an estimate drawn as data.

## Profiler captures

```bash
perf stat --topdown --td-level 2 --cputype core -- taskset -c "$CPU" ./gather
perf mem record -o mem.data -- ./gather && perf mem report -i mem.data --stdio
perf c2c record -o c2c.data -- ./packed && perf c2c report -i c2c.data --stdio
pahole -C quote layout.o
nsys profile --trace=cuda -o run ./pipeline && nsys stats run.nsys-rep
ncu --section MemoryWorkloadAnalysis --section Occupancy --print-summary per-kernel ./pipeline
```

Option support varies by tool version and core type, so check `--help` on the host and record the version. On Host A, use the CPU Counters template in Instruments through `xcrun xctrace record`, and GPU timestamps from the Metal command buffer. `pahole` needs debug information (`-g`).

Rules for anything pasted into the book:

- Save the complete output in `captures/` first. The excerpt comes from that file.
- Copy digits exactly. Do not round, realign numbers across columns, or merge two runs.
- Cut whole lines or whole columns only, and mark each cut with `[...]`.
- Show the exact command above the output.
- Run from a neutral directory such as `/bench`, so no path or user name needs editing.
- Keep each line within 46 characters for a column listing, or use a full-width figure.
- An excerpt runs about 12 lines and shows the number the prose discusses.

## Done when

The raw, summary and environment files exist for each host, the sanity checks pass, the commands reproduce the run, and any missing host is listed as `PENDING`.
