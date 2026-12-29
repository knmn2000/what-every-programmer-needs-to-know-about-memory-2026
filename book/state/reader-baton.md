# Cross-Section Narrative Baton

## Earned reader mental model after Sections 1 through 8

**Working assumptions**

A 4 GHz CPU core starts up to four instructions per cycle. A 75 ns uncached load costs 300 cycles or 1,200 instruction slots. Use 64-byte CPU lines, 60 GB/s sustained bandwidth, 65 to 85 percent of peak for streams, binary capacities, and decimal transfer rates.

**Section 1 (Introduction)**

The reader separates latency, bandwidth, and capacity. A 10 µs NVMe read leaves 40,000 cycles for the OS to run another thread. Hardware caches shorten the wait for data, while independent work hides a 75 ns DRAM load. On 64 MiB, chasing $2^20$ scattered pointers takes 78.6 ms against 1.12 ms for a contiguous scan. Figures 1.1 through 1.3 cover NUMA servers, unified memory, and discrete GPUs. Copying 16 GB over 64 GB/s PCIe takes 0.25 s, about 47 passes over 3 TB/s HBM.

**Section 2 (Main Memory)**

The reader knows SRAM latches, DRAM capacitors, destructive reads, refresh, and Rowhammer. Figures 2.1 through 2.3 explain 4 to 8 KiB row buffers, open-row hits (14 ns plus a 2.5 ns burst), three-step conflicts (42 ns), and overlapping requests across banks. DDR5 divides modules into 32-bit sub-channels with 64-byte bursts. On-die ECC alone leaves the transfer path unprotected. Even a row hit takes about 47 ns end to end.

**Section 3 (CPU Caches)**

They understand scratchpads vs. hardware caches, temporal and spatial locality, 64-byte line amortization (22.5 serialized cycles/element across 16 integers), the L1 (instruction/data, 4–5 cycles), L2 (~15 cycles), and shared L3 (45–80 cycles) hierarchy (`Figure 3.1`, `Table 3.1`), plus sharing across two hardware threads per core and separate per-chiplet L3 pools. They can slice physical address `0x123456A9C` into offset 28, set 42, and tag `0x123456` (`Figure 3.2`), see why 9 lines at a 4,096-byte stride thrash an 8-way cache (and how 1-line row padding fixes it), and know approximate LRU, write-back dirty evictions, hidden ownership reads on cold stores (`memcpy` 3 transfers vs. 2 with non-temporal stores), non-inclusive L3, compulsory/capacity/conflict misses, the random-cycle capacity staircase, out-of-order reorder buffers and miss slots, Little's Law (~70 lines in flight to sustain 60 GB/s), hardware prefetchers stopping at 4 KiB page boundaries, and why pointer chains serialize (`Figure 3.3`).

**Section 4 (Virtual Memory)**

Starting from two processes printing `0x7F1234605A9C`, they understand isolation, guard pages, contiguous virtual ranges over scattered frames, shared code, copy-on-write after `fork`, and lazy on-demand frame zeroing. They know why flat tables fail (512 GiB) and can walk the four-level tree (`Figure 4.1`, Levels 1–4) down to `0x123456A9C`, know present/permission/execute-disable/accessed/dirty bits, cold walk cost (1,500 cycles), page-walk caches, and last-level table size (128 MiB for a 64 GiB heap). They know L1 and second-level TLB reach (`Table 4.1`: 256 KiB and 8 MiB with 4 KiB pages; 4 GiB with 2 MiB huge pages), sparse 4 GiB heap walk overhead (78.6 ms -> 94.3 ms), huge-page benefits vs. internal fragmentation, 35 µs zeroing, and compaction, why the unchanged low 12 offset bits let L1 and TLB run in parallel (`Figure 4.2`), address-space tags on context switch, multi-core TLB shootdowns (31.5 µs combined CPU time across 63 cores), and IOMMU DMA translation.

**Section 5 (Multicore Coherence, Memory Ordering, and NUMA)**

They know the single-writer or many-readers rule, MESI states (`Figure 5.1`, plus extra states on real processors), directories replacing broadcasts, and coherence misses (80–280 cycles on-die). They recognize false sharing (`Figure 5.2`, `uint64_t` + `_Alignas(64)` at offsets 0/8 vs. 0/64), single-writer invalidation of readers, true sharing, atomic read-modify-write vs. compare-and-swap retries, 32-core contention collapsing to 1/12th of one core (16.7M vs. 200M additions/s), and per-thread batching. They understand store buffers and store forwarding, how store buffers alone let both loads return 0 (`Figure 5.3`), x86-64 vs. ARM64 ordering (including why unsynchronized code can pass on an x86-64 laptop and fail silently on an ARM64 server), mutexes (acquire/release), C11 data races (`volatile` is no substitute), one-way release/acquire publication, relaxed counters, and sequentially consistent atomics. They know server NUMA latency/bandwidth tiers (`Table 5.1`), intra-socket NUMA domains, two-socket 256 GiB scan bounds (0.30 s split vs. 0.69 s all on node 0 at peak; doubled DRAM service time at matched 65–85% efficiency), default Linux first-touch allocation and thread migration, and CXL expanders as CPU-less NUMA nodes (180–350 ns, 18–52 GB/s measured by Liu et al. across four CXL 1.1 devices).

**Section 6 (The Operating System and Storage Boundary)**

Figure 6.1 separates address permissions, a present translation, and a resident page. A minor fault zeros, copies, or maps a cached frame in 1 to 3 µs. A major fault waits for storage. Writing one byte per 4 KiB page of a fresh 1 GiB array takes 0.52 s at 2 µs per fault. With 512 transparent huge pages of 2 MiB each, 35 µs for clearing and 2 µs of other work per page cost about 19 ms before any compaction.

The reader knows buffered I/O, writeback throttling, and `fsync` for durability. A cached `mmap` read avoids a copy. Faults during eviction stall readers holding locks, and `madvise` controls read-ahead. Direct I/O through `io_uring` uses shared submission and completion rings with release/acquire ordering (Figure 6.2 and Table 6.1). At 900,000 reads/s and 100 µs per read, 90 independent reads must overlap. A dependent chain tops out at 10,000 reads/s.

The reader distinguishes background and direct reclaim, thrashing, CXL demotion, compressed swap in `zram`, and writeback caching in `zswap`. In Figure 6.3, `memory.min` and `memory.low` shield against other groups, `memory.high` throttles, and `memory.max` allows kills. The usage in `memory.current` includes reclaimable file cache. Read `some` and `full` in `memory.pressure` alongside `memory.events`.

**Section 7 (GPU and Accelerator Memory)**

On the reference accelerator (100 compute units at 1.5 GHz, 256 KiB registers and 128 KiB SRAM scratchpad per unit, 48 MiB L2 at 200 cycles, 80 GiB HBM at 400 cycles and 3 TB/s, 64 GB/s PCIe, `Table 7.1`), a compute unit issues an instruction from a ready 32-thread warp while another warp waits for HBM (`Figure 7.1`). Registers and scratchpad space limit occupancy. By Little's Law, saturating 3 TB/s across 400 cycles needs ~63 warp loads per compute unit: 64 warps issuing one load apiece suffice, whereas half occupancy needs four independent loads per warp to keep HBM busy.

Count distinct aligned 32-byte pieces touched by one warp load (`Figure 7.2`). With cold caches and aligned rows of 32 four-byte words, a row takes four transactions (using every byte) and a column takes 32 (wasting 7/8 of HBM bandwidth, capping useful throughput at 375 GB/s). Assigning each thread a column keeps warp loads coalesced. A matrix transpose stages tiles in the 32-bank scratchpad, and padding 32-word rows to 33 removes bank conflicts.

Count operations per byte at HBM (`Figure 7.3`). At 600 trillion 16-bit matrix operations/s and 3 TB/s, the ridge point is 200 operations/byte. Vector addition sits at 1/6 (500 billion additions/s), single-token decoding at ~1 (at least 45 µs per layer), and a 1,024-token prompt at 819 (compute-bound); processing 64 tokens at a time reads weights 16 times (2,080 MiB), dropping intensity to 63 and the ceiling to 189 trillion ops/s. Reusable pinned host buffers and separate streams let a free DMA engine copy a batch while the GPU computes on another.

**Section 8 (What Programmers Can Do)**

The reader now has eight symptom-driven code playbooks anchored in exact byte, line, and page counts and 15 tested C11 listings:
- *8.1 Working-set budgeting & streaming stores:* counting distinct lines touched between store and reread (`record` touches 192 lines; full-tile bound 288/512 L1 lines; trial sizes 768, 1,536, 3,072 doubles; 13.4 ms vs. 8.95 ms cold 256 MiB streaming append).
- *8.2 Struct packing, hot/cold splitting, AoS vs. SoA:* reordering `struct quote` (40 B -> 24 B, 40% fewer lines, `_Static_assert`), splitting a 128-byte order record (128 MB -> 16 MB; 32-bit index padding trap), AoS vs. SoA (`Figure 8.1`, 32 MiB vs. 8 MiB, SIMD vector loads, 256-byte 8-particle groups).
- *8.3 Contiguous containers:* flat arrays (0.14 ms for 8 MiB of packed keys), swap-erase (`erase`), open-addressed hash tables with tombstones (`contains`) and Swiss-table 16-byte SIMD hash-tag groups, wide B-tree nodes (256 B, height 5, 1,500 ns -> 375 ns, `Table 8.1` noting 8.4 of 9.9 extra bytes are unused leaf pointers), inline short strings, and bump-pointer graph arenas (`struct edge`, `reserve_edge`).
- *8.4 Loop order, cache blocking & prefetching:* row-major vs. column-major 2,048x2,048 matrix (L1 set conflicts and L2 bits 6–11 conflicts into 512 places), loop interchange (`columns` 512 GiB -> `rows` 64 GiB of L1 fills from B), 32x32 blocking with 260-line padded rows (`blocked`, `Figure 8.2`, 2 GiB fills, 1 MiB A+B L2 reuse), and indirect software prefetching (`gather`, referencing Section 3's 300/12 = 25 upper trial bound and L1 miss slots).
- *8.5 Allocators & GC traffic:* scratch-buffer reuse (`struct idx_buf`, `prepare`, geometric growth), three-tier allocators (per-CPU size-class caches, central batching, OS page runs, huge-page splitting), and tracing/generational GC traffic (256 MiB/s churn -> 4 traces/s; 512 MiB/s pointer-graph scans vs. pointer-free integer indices; stack escape and pooling large arrays).
- *8.6 Huge pages, hints & I/O paths:* 20 MiB TLB reach (5,120 vs. 10 pages, 64 MiB huge-page L1 reach, ~15-cycle L2 page walks, 10 ms vs. 370 µs fault time, sparse 18.75 MiB waste), access/discard hints (128 KiB read-ahead = 16,384x), `Table 8.2` (buffered vs. mapped vs. direct I/O), early dirty writeback in mappings, and 180-slot async direct I/O buffer pools.
- *8.7 Multicore & NUMA placement:* `_Alignas(64) _Atomic uint64_t` per-worker counters (`struct slot`, 64 MB/s single-update refetch vs. 32 coherence handoffs = 0.64–2.2 µs), reusable two-way release/acquire slot (`struct slot_msg`, `offer`/`take`), and NUMA huge-page 128-row strip boundaries, recycled buffers, and per-node read-only replicas.
- *8.8 GPU & accelerator tuning:* kernel fusion (`Figure 8.3`, 341 µs -> 171 µs; recomputation 256 µs), padded `float tmp[32][33]` SRAM tiles and 8 vs. 16 ops/B matrix tile reuse, batching to the 200 ops/B ridge (211 at 16-bit, 106 quantized at 8-bit) and key-value cache limits ($W/b + K$, $b=128$ at 128 MiB/1 MiB), and PCIe dominance (4.17 ms -> 4 ms, 4%) plus reusable pinned buffers and explicit synchronization.

## Active simplifications to unpack next (entering Section 9)

Start directly from Section 8's closing question: suppose `gather` runs no faster after reusing its index buffer—which counter confirms that memory still limits the loop, which level of the hierarchy holds the stall, and how do measurement tools trace the wait back to one source line or struct field? Organize Section 9 strictly around those three diagnostic questions across Linux `perf` (top-down stall analysis and precise load-latency sampling), coherence/NUMA inspection (`perf c2c`, `numastat`, `numa_maps`), and layout/heap/GPU profiling (`pahole`, `heaptrack`, `DHAT`, GPU roofline profilers), ending with a clean concluding synthesis for the entire paper.

## Open forward promises

Section 9 tests whether memory limits performance, which level stalls, and which source line or field accounts for the cost, closing the paper by turning Sections 1–8 into a repeatable measurement loop.

## Style and abbreviation rules

Each paragraph must change a prediction, calculation, explanation, or decision. Keep the voice direct, vary the pace, and connect by concept. Use the allowlist (`book/abbreviations.txt`) in prose and figures. Expand new abbreviations once and spell out rare ones—do NOT dump unallowlisted acronyms (`HITM`, `PEBS`, `IBS`, `SPE`, `VSZ`, `RSS`, `PSS`, `USS`, `DWARF`, `BTF`, `CTF`, `TMA`, `CPI`, `IPC`, `IPC` etc.) when plain English is clearer! Keep top-level titles in title case, subheadings and captions in sentence case, and periods on captions. Avoid em dashes, bold prose, vendor lists, reassurance, and unsupported percentages. Apply `unslop` and `avoid-ai-writing`. Run `python3 tools/check_prose.py --strict-abbreviations --check-budgets book/chapters/*.typ`.
