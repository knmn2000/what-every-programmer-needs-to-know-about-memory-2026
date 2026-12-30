# v1.0 Wikipedia and source audit

Scope: `book/chapters/01` to `09` against `book/sources/01` to `09`, plus `book/template.typ`. Line numbers refer to the v1.0 files as frozen at Gate 1.

## Result

- 23 of the 64 `adapt_prose` entries are Wikipedia articles. Every chapter has at least one.
- The manifests tie them to 32 of the 37 numbered sections. The other five are 1.4, 4.4, 8.6, 8.8 and 9.2. Section 4.4 of v1.0 also needs a rewrite, because its parallel-lookup passage (04:218-253) follows the notes in the TLB entry.
- No copied passage was found. A comparison of v1.0 prose with the current text of every cited article found no shared run of six words in Chapters 2 to 9. Chapter 1 has three, all stock phrases such as "static random access memory (SRAM)" (lines 14, 28 and 95).
- The rewrite is still required. v1.0 adapted Wikipedia's structure and examples and credits it under CC BY-SA, and v2.0 rules allow no Wikipedia prose, adapted or paraphrased.

The comparison used article text fetched during this audit. v1.0 may have drawn on earlier revisions, so it supports the finding and does not prove it.

## Counts by chapter

| Chapter | `adapt_prose` | Wikipedia | `facts_only` | Sections informed by Wikipedia |
|---|---:|---:|---:|---|
| 01 Introduction | 4 | 1 | 1 | 1.1, 1.2, 1.3 |
| 02 Main Memory | 4 | 3 | 1 | 2.1, 2.2, 2.3, 2.4 |
| 03 CPU Caches | 6 | 3 | 1 | 3.1, 3.2, 3.3, 3.4 |
| 04 Virtual Memory | 6 | 2 | 2 | 4.1, 4.2, 4.3 |
| 05 Coherence, Ordering, NUMA | 7 | 3 | 9 | 5.1, 5.2, 5.3, 5.4 |
| 06 OS and Storage | 7 | 4 | 7 | 6.1, 6.2, 6.3 |
| 07 GPU | 6 | 2 | 3 | 7.1, 7.2, 7.3 |
| 08 What Programmers Can Do | 18 | 4 | 3 | 8.1, 8.2, 8.3, 8.4, 8.5, 8.7 |
| 09 Tools | 6 | 1 | 8 | 9.1, 9.3 |
| **Total** | **64** | **23** | **35** | |

## Passages to rewrite

Write each one from the primary source with the v1.0 text closed. The last column gives the v2.0 leaf in `state/syllabus_v2.json`. All other chapter and section numbers in this file are v1.0 numbers. In v2.0, Virtual Memory stays Chapter 4, instruction caches are Chapter 5, performance tools are Chapter 11, and security and emerging tiers are Chapter 12.

| v1.0 lines | What tracks Wikipedia | Primary source | Leaf |
|---|---|---|---|
| 01:14-32 | Hierarchy, SRAM and DRAM tradeoff | Intel Optimization Manual; Drepper 2007 as history | 1.1, 1.2 |
| 01:97-165 | Unified memory and discrete GPU descriptions | Apple CPU guide and Metal docs; NVIDIA CUDA guide | 1.3 |
| 02:13-17, 107-117 | Cell structure, sense amplifiers, restore | JESD79-5; Drepper 2007 as history | 2.1, 2.2 |
| 02:293-307 | Refresh, sub-channels, on-die ECC, Rowhammer note | JESD79-5; AMD PPR | 2.3 |
| 03:11-37 | Locality explained through one loop | Intel Optimization Manual; Bakhvalov 2024 | 3.1 |
| 03:91-103 | Tag, set and offset walk-through | Intel SDM vol. 3 and Optimization Manual | 3.2 |
| 03:200-218 | Nine lines at a 4 KiB stride, fixed with a 4,160-byte row. **Closest match in the book** | Intel Optimization Manual; Arm ARM; Lam et al. 1991 | 3.3 |
| 03:240-242, 252-256 | Inclusion policy, capacity steps | Intel Optimization Manual; AMD Zen SOG | 3.1, 3.5 |
| 03:274-288 | Prefetch lead arithmetic (300 / 12 = 25), dependent against independent chains | Intel Optimization Manual; Chou et al. 2004 | 3.6 |
| 04:35-47 | Address split and walk order | Intel SDM vol. 3; AMD APM vol. 2; Arm ARM | 4.2 |
| 04:166-170, 192-200 | TLB reach, one line per page | Intel Optimization Manual; `transhuge.rst` | 4.3 |
| 04:218-253 | Parallel cache and TLB lookup, PCID | Intel SDM vol. 3; Arm ARM | 4.4 |
| 05:17-99 | MESI trace and directory | Intel SDM vol. 3; AMD APM vol. 2; Nagarajan et al. 2020 | 6.1 |
| 05:109-131, 187 | Two counters at offsets 0 and 8 | Intel Optimization Manual; McKenney `perfbook` | 6.2 |
| 05:299-303 | NUMA nodes | `numa_memory_policy.rst` | 6.5 |
| 05:356-360 | CXL-attached memory | Liu et al., arXiv:2409.14317; CXL specification | 6.5 |
| 06:11-15, 49-59 | Minor and major faults, zero page | Linux memory-management docs; `mmap(2)` | 7.1 |
| 06:63-73, 75-87 | Page cache, partial-page writes, mapped loads | Crotty et al. 2022; `process_addrs.rst` | 7.2 |
| 06:136-140 | Submission and completion rings | `io_uring(7)`; Axboe 2019 | 7.3 |
| 06:181-193 | Reclaim, thrashing, zram and zswap | `multigen_lru.rst`; `cgroup-v2.rst` | 7.4 |
| 07:12-18, 45-47 | SIMT execution | NVIDIA CUDA guide; AMD ROCm docs | 8.1 |
| 07:138-146 | Scratchpad memory | NVIDIA CUDA guide | 8.2 |
| 07:152-160 | Roofline derivation | Williams et al. 2009; Austin et al. 2025 | 8.3 |
| 07:226-234 | Host transfers and HBM interfaces | JESD238 (HBM3 and HBM3E); NVIDIA CUDA guide | 8.4 |
| 08:10-18 | Working-set tiles | Lam et al. 1991; Bakhvalov 2024 | 10.1 |
| 08:91-110, 140-214 | Padding, alignment, AoS and SoA | System V AMD64 ABI; Intel Optimization Manual | 10.2 |
| 08:245-275 | Open addressing | Abseil Swiss table notes | 10.7 |
| 08:277-310 | Wide tree nodes | Bayer and McCreight 1972 | 10.7 |
| 08:312-337 | Inline storage and arenas | libstdc++ and libc++ sources | 9.3, 10.3 |
| 08:349-460 | Loop interchange and tiling | Lam et al. 1991; Goto and van de Geijn 2008 | 10.5 |
| 08:462-491 | Prefetch distance | Intel Optimization Manual | 10.7 |
| 08:615-639, 680-688 | Per-thread slots, node placement | McKenney `perfbook`; `numa_memory_policy.rst` | 6.2, 10.4 |
| 09:16, 62-66, 106 | Counters, multiplexing, skid, simulation | Intel SDM vol. 3; `perf` manual pages; Yasin 2014 | 11.1, 11.2 |

Two passages reuse a number as well as an idea. Change the worked example in both:

- **03:200-218.** Pad the row by 32 doubles, which gives a 4,352-byte stride for 512 doubles. The `blocked` routine already uses this padding.
- **03:274-288.** Derive overlap from the reorder window (512 entries, one miss every 30 instructions) and the miss slots.

## Leaked internal path

`book/template.typ:267` prints `book/sources/*.yaml` in "Sources and Attributions". The same block (lines 263 onward) also prints a credit for each adapted work, Wikipedia included. In v2.0, replace the block with a BibTeX reference list and the license sentence. Keep CC BY-SA credit for any adapted source that remains.

`tools/slop_linter.py` reports the path as `leaked-path`.

## Citation errors in the v1.0 manifests

- **`07-gpu-and-accelerator-memory.yaml:164-165`.** arXiv:2501.12084 is listed as "Microbenchmarking Modern GPU Memory Hierarchies" by "Academic authors". The paper is "Dissecting the NVIDIA Hopper Architecture through Microbenchmarking and Multiple Level Analysis" by Luo et al.
- **`05-multicore-coherence-ordering-numa.yaml:206-207`.** arXiv:2409.14317 is merged with two other sources under generic authors. The paper is "Dissecting CXL Memory Performance at Scale: Analysis, Modeling, and Optimization" by Liu, Hadian, Xu, Berger and Li. A later version appeared at ASPLOS 2025 under a different title.

The manifests are frozen, so `book/references.bib` carries the corrections.

## Unit hygiene

The rule in v1.0 (01:28) and v2.0 is the same. Capacities use KiB, MiB and GiB. Rates, transfers and device specifications use KB, MB and GB.

| Lines | Problem | Fix |
|---|---|---|
| 08:694 | One sentence compares a 256 MB array with a 48 MiB L2 | State the array in MiB, or give both |
| 01:165 | A 16 GB array held in HBM | GiB |
| 08:533 | A 4 MB heap allocation | MiB |
| 08:243 | Probes "2 MB apart" in an address range | MiB |
| 09:96, 09:102 | Resident and heap sizes in MB | Follow the tool: `smaps` prints kB and means KiB |
| 06:87 | 100 GB of page cache | Keep the paper's units and say that they are the paper's |
| 07:226 against 08:733-759 | 64 MB and 256 MB batches beside a 128 MiB weight matrix | Decimal is correct for transfers. Say so once, where the batch is defined |
| 08:73, 08:132-138, 08:224 | Scan traffic in MB for 10^6 records, beside MiB for 2^20 particles | Use 2^20 records throughout |

`03:226` (8 MB of write traffic) is correct as written.

## Values to correct in v2.0

- **Page-table levels.** v1.0 numbers the root as level 1 and the leaf as level 4 (04:35-47). x86 manuals count the other way. Use PML4, PDPT, PD and PT.
- **Running address.** The v1.0 virtual address has 16 KiB page offset `0x1A9C`, and `0x123456A9C` has `0x2A9C`, so the pair cannot map under 16 KiB pages. v2.0 uses `0x7F1234606A9C` everywhere, with 4 KiB and 16 KiB pages. The last-level 4 KiB index changes from 5 to 6.
- **CXL latency.** v1.0 prints 180 to 350 ns without a source for that range. Liu et al. (arXiv:2409.14317, Table 1) measured averages of 214 to 394 ns and 18 to 52 GB/s on four CXL 1.1 expanders.
- **GPU latency.** v1.0 uses 400 cycles for HBM and 200 for L2. Its own source measured 656 and 265 to 502 on an H800 (Hopper), and 566 and 203 to 408 on an A100 (Ampere). Label the v1.0 values as a model.

## Limits of this audit

- No primary manual was opened. The third column of the passage table names where each fact should come from and does not confirm that the document contains it.
- "Tracks Wikipedia" is a judgment made by reading v1.0 beside the notes in each manifest entry.
