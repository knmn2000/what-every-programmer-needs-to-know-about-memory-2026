#import "../memfig.typ": *

= The Operating System and Storage Boundary

Hardware caches and translation buffers keep hot working sets inside DRAM, yet every large allocation begins in the operating system and every durable byte eventually crosses into storage. When memory runs tight or a file outgrows RAM, kernel accounting, reclaim, and I/O interfaces dominate run time far more than CPU cache geometry.

== Folios, faults, and the first pass over memory <sec-folios-faults>

Writing through a fresh 1 GiB anonymous allocation on 4 KiB pages triggers 262,144 page faults. At a model 2 µs per 4 KiB fault, that first pass spends 0.52 s inside the kernel before the loop finishes, whereas streaming that 1 GiB (1.074 GB) once backed takes only 17.9 ms at #box[60 GB/s]. On Host A's native 16 KiB pages, live `b5-translation` runs measured 0.75 to 0.84 µs per first-touch fault, or roughly 50 ms per GiB, cutting trap cost tenfold yet still taking nearly three times longer than a warmed pass.

Linux defers backing frames on `mmap(2)` and large `malloc` calls so programs can reserve sparse virtual address spaces without immediately consuming physical RAM (@sec-private-address-space). That deferral works until a thread touches each page for the first time (@fig-fault-path). On a first write to an unbacked anonymous page, the processor raises a page fault, traps into the kernel, allocates a physical frame, zeroes every byte so data from prior processes cannot leak, writes the physical frame into the leaf page-table entry, and restarts the faulting store @linux-src-7-4.

#figure(
  mf-canvas(240pt, 134pt)[
    #mf-at(4pt, 2pt, mf-node(102pt, 22pt, [User store], sub: [PTE not present], font-size: 7.2pt))
    #mf-ortho(106pt, 13pt, 134pt, 13pt, arrow: true)
    #mf-at(134pt, 2pt, mf-node(102pt, 22pt, [Page fault trap], sub: [enter kernel mm], neutral: true, font-size: 7.2pt))

    #mf-ortho(185pt, 24pt, 185pt, 42pt, arrow: true)
    #mf-at(134pt, 42pt, mf-node(102pt, 22pt, [Allocate folio], sub: [from local NUMA node], neutral: true, font-size: 7.2pt))

    #mf-ortho(134pt, 53pt, 106pt, 53pt, arrow: true, accent: true)
    #mf-at(4pt, 42pt, mf-node(102pt, 24pt, [Zero-fill memory], sub: [writes full folio bytes], accent: true, font-size: 7.2pt))

    #mf-ortho(55pt, 66pt, 55pt, 84pt, arrow: true)
    #mf-at(4pt, 84pt, mf-node(102pt, 22pt, [Install writable PTE], sub: [map frame into table], neutral: true, font-size: 7.2pt))
    #mf-ortho(106pt, 95pt, 134pt, 95pt, arrow: true)
    #mf-at(134pt, 84pt, mf-node(102pt, 22pt, [Return & retry], sub: [store now hits TLB], font-size: 7.2pt))

    #mf-at(0pt, 114pt, box(width: 240pt, align(center, text(size: 6.4pt, fill: mf-muted)[Repeated 262,144 times for 1 GiB of 4 KiB pages])))
  ],
  kind: image,
  caption: [First-write anonymous page-fault path on Linux: each untouched page traps, allocates a frame, zeroes it (accented), updates the page table, and retries the store.],
) <fig-fault-path>

Modern Linux manages both page-cache entries and anonymous allocations as _folios_ (`struct folio`), where each folio represents a physically contiguous power-of-two collection of base pages, from a single 4 KiB page up to a 2 MiB huge page @linux-page-cache @linux-src-7-4. Using folios lets the kernel track reclaim, dirty state, and writeback at multi-page granularity even when hardware still maps a medium folio with ordinary 4 KiB PTEs.

Not every fault touches storage. Operating-system accounting such as `getrusage(2)` separates _minor faults_, which resolve entirely in RAM, from _major faults_, which must read data from a storage device @man-pages. Touching a fresh anonymous page or mapping a file page that already sits warm in the page cache causes a minor fault; reading an evicted file page from NVMe causes a major fault.

A read-only warm-up loop does not back anonymous memory. When a thread reads an untouched private anonymous page, Linux maps that virtual page read-only to a single global _shared zero page_ without allocating a private frame @linux-src-7-4 @linux-thp. Every page of a 1 GiB untouched array then points to the same cached zero page, allowing a read-only benchmark to report impossible bandwidths from L1/L2 cache while leaving every actual write fault unpaid (@app-method).

Large page sizes cut fault counts sharply, trading trap count for larger per-fault zeroing (@tab-fault-costs). In production services, warm critical heaps before serving requests by writing one byte per page from the worker threads that will own each partition, combining prefaulting with first-touch NUMA placement (@sec-numa-cxl). Passing `MAP_POPULATE` to `mmap(2)` requests eager population but silently returns success even if some pages could not be populated; since Linux 5.14, `madvise(2)` with `MADV_POPULATE_WRITE` explicitly populates writable pages and returns an error if backing fails @man-pages.

#figure(
  {
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto),
      align: (left, right, left),
      stroke: none,
      inset: (x: 3.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Folio size], [Faults / 1 GiB], [First-touch profile (model)]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [4 KiB], [262,144], [~0.52 s at 2 µs/fault; high trap overhead],
      [16 KiB], [65,536], [4× fewer traps (Host A base granule)],
      [64 KiB], [16,384], [16× fewer traps; ~1.1 µs zeroing @ 60 GB/s],
      [2 MiB], [512], [512× fewer traps; ~35 µs zeroing per fault],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Ideal page-fault counts to back 1 GiB of dense anonymous memory across folio sizes, assuming aligned allocations with no fallback to smaller pages @linux-thp.],
) <tab-fault-costs>

== The page cache and the collapse of mapped files <sec-mmap-collapse>

Memory-map a 2 TB raw NVMe address space inside a 100 GB page-cache budget and turn 100 threads loose reading random 4 KiB records. For the first 27 seconds, `mmap` looks effortless: it matches 100-thread direct `pread` NVMe I/O at roughly 900,000 reads per second with zero buffer-pool code. At second 27, the page cache fills. Throughput drops near zero for five seconds and recovers to only half the direct-I/O rate @crotty-2022.#footnote[Measured by Crotty, Leis, and Pavlo on a 64-core AMD EPYC 7713 server with 512 GB RAM capped at a 100 GB page cache running Linux 5.11 (`MADV_RANDOM` vs. `O_DIRECT` `pread`); sequential scans collapsed even earlier near 17 seconds, and across ten NVMe drives in software RAID 0, 20 mapped-reader threads trailed four asynchronous `fio` threads at queue depth 256 by roughly 20× @crotty-2022.]

Ordinarily, buffered file I/O routes through the kernel's _page cache_: `read(2)` copies cached folios into user buffers, and `write(2)` copies bytes into dirty page-cache folios and returns long before storage sees them @linux-page-cache @man-pages. Durability arrives only when `fsync(2)` flushes modified data and metadata to the device, plus syncing the parent directory for newly created directory entries @man-pages. Memory-mapping a file with `mmap(2)` exposes those page-cache folios directly inside the process's page tables, removing both the system call and the kernel-to-user copy on every hit.

If `mmap` avoids system calls and memory copies on hits, why does throughput collapse once the working set outgrows RAM? Once every access can miss in the page cache, a single ordinary load instruction hides a potential 100 µs NVMe read, blocking the thread with no mechanism to switch to independent work. Worse, three shared kernel bottlenecks collide as soon as eviction begins (@fig-mapped-read) @crotty-2022:

1. _Page-table lock contention_: dozens of faulting threads simultaneously inserting and removing mappings contend on the locks guarding the process's page-table structures @linux-process-addrs.
2. _Eviction saturation_: Linux launches one background `kswapd` reclaim thread per NUMA node, which easily saturates on fast NVMe arrays and forces faulting application threads into synchronous direct reclaim @linux-src-7-4.#footnote[One `kswapd` thread per node is launched via `kswapd_run()` in Linux 7.4 `mm/vmscan.c` @linux-src-7-4.]
3. _TLB shootdowns_: before the kernel can evict a mapped folio and reuse its frame, it must unmap the folio and invalidate stale translations across active peer cores sharing that address space (@sec-shootdowns) @crotty-2022.

#figure(
  mf-canvas(504pt, 134pt)[
    // Top lane: mmap past RAM (y = 0..64)
    #mf-at(0pt, 0pt, text(size: 7.4pt, weight: "bold")[(a) Memory-mapped read (mmap) past RAM capacity])
    #mf-at(2pt, 14pt, mf-node(72pt, 24pt, [User load], sub: [stalls on miss], font-size: 7pt))
    #mf-ortho(74pt, 26pt, 90pt, 26pt, arrow: true)
    #mf-at(90pt, 14pt, mf-node(94pt, 24pt, [Page-table locks], sub: [1: concurrent faults], neutral: true, font-size: 6.9pt))
    #mf-ortho(184pt, 26pt, 200pt, 26pt, arrow: true)
    #mf-at(200pt, 14pt, mf-node(92pt, 24pt, [kswapd / reclaim], sub: [2: evict cold folio], neutral: true, font-size: 6.9pt))
    #mf-ortho(292pt, 26pt, 308pt, 26pt, arrow: true, accent: true)
    #mf-at(308pt, 14pt, mf-node(102pt, 24pt, [TLB shootdown], sub: [3: interrupt peer cores], accent: true, font-size: 6.9pt))
    #mf-ortho(410pt, 26pt, 426pt, 26pt, arrow: true)
    #mf-at(426pt, 14pt, mf-node(76pt, 24pt, [NVMe read], sub: [~100 µs I/O], font-size: 7pt))
    #mf-at(2pt, 42pt, text(size: 6.4pt, fill: mf-muted)[I/O read failure delivers SIGBUS at the faulting load; kernel may flush dirty pages in arbitrary order])

    // Divider
    #place(top + left, line(start: (0pt, 60pt), end: (504pt, 60pt), stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt))))

    // Bottom lane: pread / O_DIRECT user buffer pool (y = 68..130)
    #mf-at(0pt, 68pt, text(size: 7.4pt, weight: "bold")[(b) Explicit user-space buffer pool (pread or io_uring with O_DIRECT)])
    #mf-at(2pt, 82pt, mf-node(86pt, 24pt, [App buffer pool], sub: [explicit eviction], font-size: 7pt))
    #mf-ortho(88pt, 94pt, 114pt, 94pt, arrow: true)
    #mf-at(114pt, 82pt, mf-node(108pt, 24pt, [Direct I/O request], sub: [no page-table edit], neutral: true, font-size: 7pt))
    #mf-ortho(222pt, 94pt, 248pt, 94pt, arrow: true)
    #mf-at(248pt, 82pt, mf-node(104pt, 24pt, [NVMe DMA queue], sub: [~90+ reads in flight], neutral: true, font-size: 7pt))
    #mf-ortho(352pt, 94pt, 378pt, 94pt, arrow: true)
    #mf-at(378pt, 82pt, mf-node(124pt, 24pt, [Pinned user buffer], sub: [explicit error in return/cqe], font-size: 6.9pt))
    #mf-at(2pt, 112pt, text(size: 6.4pt, fill: mf-muted)[No page-cache eviction locks and no cross-core TLB shootdowns; write-ahead log ordering stays under app control])
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Comparing a memory-mapped read past RAM capacity against an explicit user-space buffer pool using direct I/O, with cross-core eviction shootdowns accented @crotty-2022.],
) <fig-mapped-read>

Correctness hazards reinforce the performance collapse. For a writable storage engine, the kernel may flush any dirty mapped page back to disk at any moment, preventing the engine from holding a modified data page in RAM until its write-ahead log record is durable @man-pages. On the read side, a failed storage block read or a dereference to a page wholly beyond end-of-file does not return an error code; it kills or interrupts the thread with `SIGBUS` at whichever machine instruction touched the mapped pointer @man-pages @linux-src-7-4.

`mmap` is an operational trap for any storage engine that writes heavily or outgrows RAM: it demos cleanly only because the demo fits in memory. Reserve `mmap` for read-mostly files that stay resident in RAM, such as static lookup tables, shared libraries, or compact read-only indexes. Copy-on-write engines can work around dirty-writeback ordering by writing only to unused disk pages, yet they still inherit page-table contention, reclaim overhead, and TLB shootdowns whenever the working set spills past memory.

== Direct I/O, `io_uring`, and registered buffers <sec-io-uring>

A single thread issuing one synchronous `pread(2)` at a time against our reference NVMe drive (100 µs read latency, 900,000 reads per second capacity) finishes at most 10,000 reads per second, using barely 1.1 percent of the drive's throughput.

Little's Law sets the concurrency target just as it did for DRAM misses (@sec-littles-law). Sustaining 900,000 reads per second at 100 µs per read requires an average of $900,000 times 100 "µs" = 90$ concurrent reads in flight (moving 3.69 GB/s at 4 KiB per read in our model). Spawning 90 threads that each block inside `pread(2)` keeps the drive busy, yet every request pays a syscall entry, scheduler wakeups, and cross-thread context switches. Asynchronous I/O lets one thread hold dozens or hundreds of requests in flight simultaneously without multiplying threads.

Linux's `io_uring` interface exchanges requests and results through two lock-free ring buffers mapped into shared memory between the application and the kernel: a _Submission Queue_ (SQ) and a _Completion Queue_ (CQ) (@fig-uring-rings) @axboe-2019 @man-iouring. The application writes submission entries, advances the SQ tail with a release store, and notifies the kernel in batches; the kernel consumes submissions, drives the NVMe queue, writes results into the CQ, and advances the CQ tail for the application to reap with an acquire load, using the exact single-producer, single-consumer ordering examined in @sec-acquire-release. Because storage devices complete requests out of order, the application attaches an opaque `user_data` tag to each submission to identify which buffer finished.

#figure(
  mf-canvas(240pt, 120pt)[
    // Top: User space
    #mf-at(4pt, 2pt, mf-node(96pt, 24pt, [App thread], sub: [batches submissions], font-size: 7pt))
    #mf-at(124pt, 2pt, mf-node(112pt, 24pt, [Registered buffers], sub: [pinned once (FOLL_LONGTERM)], accent: true, font-size: 6.9pt))

    // Middle: Shared rings
    #mf-ortho(34pt, 26pt, 34pt, 46pt, arrow: true)
    #mf-at(4pt, 46pt, mf-node(62pt, 22pt, [SQ ring], sub: [release tail], neutral: true, font-size: 7pt))
    #mf-at(74pt, 46pt, mf-node(62pt, 22pt, [CQ ring], sub: [acquire tail], neutral: true, font-size: 7pt))
    #mf-ortho(105pt, 46pt, 105pt, 34pt, arrow: false)
    #mf-ortho(105pt, 34pt, 74pt, 34pt, arrow: false)
    #mf-ortho(74pt, 34pt, 74pt, 26pt, arrow: true)

    // Bottom: Kernel & NVMe
    #mf-ortho(34pt, 68pt, 34pt, 88pt, arrow: true)
    #mf-ortho(105pt, 88pt, 105pt, 68pt, arrow: true)
    #mf-at(4pt, 88pt, mf-node(132pt, 24pt, [Kernel io_uring & NVMe], sub: [deep hardware queue], neutral: true, font-size: 7pt))

    // DMA path directly into registered buffer (accented)
    #mf-ortho(136pt, 100pt, 180pt, 100pt, arrow: false, accent: true)
    #mf-ortho(180pt, 100pt, 180pt, 26pt, arrow: true, accent: true)
    #mf-at(184pt, 54pt, box(width: 54pt, align(left)[
      #text(size: 6.4pt, weight: "bold", fill: mf-accent)[NVMe DMA]
      #linebreak()
      #text(size: 6.1pt, fill: mf-accent)[no per-I/O pin]
    ]))
  ],
  kind: image,
  caption: [Shared submission and completion rings in `io_uring`, with direct NVMe DMA transferring straight into pre-registered, long-term pinned user buffers (accented) @axboe-2019.],
) <fig-uring-rings>

High-performance storage engines pair `io_uring` with `O_DIRECT` so reads and writes bypass the OS page cache and land directly in the application's own aligned buffer pool @man-pages @linux-page-cache. Direct I/O requires buffer addresses, file offsets, and transfer lengths to obey device sector alignment, and `O_DIRECT` alone still requires `fsync(2)` or `O_DSYNC` for power-loss durability @man-pages.#footnote[Device sector alignment requirements are queryable via `STATX_DIOALIGN` since Linux 6.1; misaligned direct I/O requests either fail with `EINVAL` or fall back to buffered I/O depending on the filesystem @man-pages.]

Even with `O_DIRECT`, unregistered transfers pay a hidden per-request kernel cost. Because an NVMe controller writes directly to physical RAM addresses via DMA, the kernel cannot allow memory reclaim to free or compaction to migrate a target frame mid-transfer without corrupting another process's data. Before starting DMA, the kernel walks user page tables and temporarily pins the target pages, then unpins them on completion @linux-pin-pages @axboe-2019. Registering a fixed buffer pool once via `IORING_REGISTER_BUFFERS` installs long-term pins up front so subsequent `io_uring_prep_read_fixed` operations skip repeated page pinning (@lst-uring-fixed) @man-iouring @linux-src-7-4.#footnote[Unregistered direct I/O uses short-lived `FOLL_PIN` pins, whereas `IORING_REGISTER_BUFFERS` takes `FOLL_WRITE | FOLL_LONGTERM` pins charged against `RLIMIT_MEMLOCK` unless the process holds `CAP_IPC_LOCK` @linux-pin-pages @linux-src-7-4. Linux 7.2 raised the per-buffer cap on 64-bit kernels from 1 GiB (through Linux 7.1) to 1 TiB @axboe-buffer-limit-2026.]

#figure(
  mf-code(```c
  struct iovec iov = { pool, pool_bytes };
  if (io_uring_register_buffers(
        &ring, &iov, 1) < 0) return -1;
  for (int i = 0; i < depth; i++) {
    struct io_uring_sqe *s =
      io_uring_get_sqe(&ring);
    if (!s) return -1;
    io_uring_prep_read_fixed(s, fd,
      pool + i * 4096, 4096, off[i], 0);
    io_uring_sqe_set_data64(s, i);
  }
  int sub = io_uring_submit(&ring);
  for (int i = 0; i < sub; i++) {
    struct io_uring_cqe *c;
    if (io_uring_wait_cqe(&ring, &c) < 0)
      break;
    if (c->res == 4096) {
      /* read pool + c->user_data * 4096 */
    } /* else handle -errno / EOF / short */
    io_uring_cqe_seen(&ring, c);
  }
  ```),
  kind: raw,
  caption: [Registering a fixed direct-I/O buffer pool once, submitting `read_fixed` requests, and checking `c->res` for negative error codes, EOF, or short reads before consuming data @man-iouring.],
) <lst-uring-fixed>

If a storage engine runs direct I/O at hundreds of thousands of operations per second through `io_uring` without registering its buffers, it spends CPU cycles pinning and unpinning the same user pages on every request. At lower IOPS, where the storage device rather than CPU submission overhead sets the ceiling, skip buffer registration and keep the simpler path (registration saves pinning work, not device latency or all DMA mapping overhead). Watch queue depth as well: pushing outstanding requests past the drive's internal parallelism stops raising throughput and instead turns the extra queue depth directly into higher tail latency (`p99`).

== Reclaim, multi-generational LRU, and medium-size folios <sec-reclaim-mglru>

Mapping dense anonymous heaps with 64 KiB folios removes up to 15 of every 16 page faults (93.75 percent fewer traps on aligned allocations @linux-thp), yet a single hot byte inside an unsplit 64 KiB folio can keep all 64 KiB resident in memory when space runs short.

When free physical memory runs low, the kernel must choose which folios to evict back to storage or swap. Tracking every load in exact least-recently-used order is impossible because hardware serves TLB hits without trapping, and intercepting every memory reference in software would slow execution by orders of magnitude. Linux approximates recency instead by periodically clearing and scanning the hardware Accessed bit in each page-table entry (@sec-page-walk) @linux-mglru-design.

Reclaim happens along two paths with sharply different latency profiles @linux-mm-concepts. Once free memory dips below the low watermark, `kswapd` wakes asynchronously in the background and reclaims clean file cache or writes back dirty pages until free memory returns to the high watermark, without pausing application threads. If allocation demand outruns `kswapd` and crosses the minimum watermark, the allocating thread itself enters _direct reclaim_, pausing its own execution to scan and free pages before its allocation can proceed. Direct reclaim is a classic cause of multi-microsecond and millisecond latency spikes that get misattributed to hardware refresh (@sec-refresh-ecc).

To improve victim selection under heavy workloads, Linux introduced _Multi-Gen LRU_ (MGLRU) @linux-mglru @linux-mglru-design. Rather than maintaining only two coarse active and inactive lists, MGLRU organizes folios into age generations where anonymous and file folios share the youngest generation sequence while tracking separate oldest sequences. Background page-table walks and reverse-mapping scans promote recently accessed folios into younger generations, eviction harvests from the oldest generation, and refault feedback protects active working sets from being pushed out by one-off streaming file reads @linux-mglru-design.#footnote[MGLRU groups generations inside each `lruvec`; activation depends on `CONFIG_LRU_GEN_ENABLED` and bit `0x0001` of `/sys/kernel/mm/lru_gen/enabled` @linux-mglru @linux-src-7-4.]

Folio granularity directly alters both fault overhead and reclaim waste (@tab-mthp-tradeoff). Linux 7.4 supports anonymous multi-size transparent huge pages at intermediate sizes such as 16, 32, and 64 KiB @linux-thp.#footnote[All smaller anonymous mTHP sizes default to `never` unless enabled per size via sysfs or `thp_anon=`, while 2 MiB PMD pages default to `inherit` @linux-thp.] A 64 KiB folio cuts page-fault count 16-fold and lets reclaim inspect one folio instead of 16 separate pages, while capping internal fragmentation far below a 2 MiB huge page; under sustained pressure, Linux can also split underused large folios back into smaller pages so one live byte does not permanently pin 2 MiB @linux-thp.

#figure(
  {
    set text(size: 8.1pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto),
      align: (left, right, right),
      stroke: none,
      inset: (x: 4pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Folio size], [Ideal faults saved], [Held unsplit by 1 hot byte]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [4 KiB], [0%], [4 KiB],
      [16 KiB], [75.0%], [16 KiB],
      [64 KiB], [93.75%], [64 KiB],
      [2 MiB], [99.805%], [2 MiB],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Fault reduction against 4 KiB base pages versus unsplit memory retained by a single live byte across Linux folio sizes (aligned dense allocations; Linux can split underused folios under pressure) @linux-thp.],
) <tab-mthp-tradeoff>

Before evicting anonymous pages to slow disks, Linux also offers two in-RAM compression tiers that trade CPU cycles for effective memory capacity. `zram` exposes a compressed RAM-backed block device commonly used as swap, with optional writeback to a backing disk for incompressible or idle pages @linux-zram, whereas `zswap` inserts a compressed RAM cache in front of a regular disk swap device, evicting cold compressed entries to disk when its pool fills @linux-zswap. Both help workloads with sparse, compressible heaps and hurt workloads holding encrypted or already-compressed data, where compression burns CPU time without reclaiming much RAM.

== Control groups and pressure stall information <sec-cgroups-psi>

Two containers both sit at 99 percent of their configured `memory.max` limit. One serves requests at baseline latency because 40 percent of its charged usage is cold file cache that the kernel can drop instantly; the other spends a third of its wall time stalled in reclaim because its active working set no longer fits inside the cap.

Linux control groups v2 (`cgroup v2`) govern per-container memory through a small set of hierarchical files (@fig-group-limits) @linux-cgroup2. `memory.current` reports total charged bytes across the cgroup and its descendants, combining anonymous heap (`anon` in `memory.stat`), filesystem page cache (`file`), and kernel slab allocations.#footnote[In `memory.stat`, the `file` bucket includes `tmpfs` and shared-memory pages alongside regular filesystem page cache @linux-cgroup2.] Two thresholds shape behavior as usage climbs:

- `memory.high` is a soft throttling boundary: exceeding it subjects allocating threads to direct reclaim and throttling without invoking the out-of-memory (OOM) killer @linux-cgroup2.
- `memory.max` is the hard ceiling: crossing it triggers synchronous reclaim and, if reclaim cannot free enough memory, invokes the in-group OOM killer while recording limit hits and kills in `memory.events` and `memory.events.local` @linux-cgroup2.

#figure(
  mf-canvas(240pt, 108pt)[
    // Axis title
    #mf-at(0pt, 0pt, text(size: 7.4pt, weight: "bold")[cgroup v2 memory.current usage axis])

    // Stacked usage bar (x = 8..232, total width = 224pt)
    #mf-at(8pt, 20pt, rect(width: 100pt, height: 22pt, fill: mf-bg-neutral, stroke: 0.6pt + mf-stroke, align(center + horizon, text(size: 6.9pt, weight: "bold")[anon (heap/stack)])))
    #mf-at(108pt, 20pt, rect(width: 74pt, height: 22pt, fill: mf-bg-white, stroke: 0.6pt + mf-stroke, align(center + horizon, text(size: 6.9pt)[file (page cache)])))
    #mf-at(182pt, 20pt, rect(width: 44pt, height: 22pt, fill: mf-accent-fill, stroke: 0.7pt + mf-accent, align(center + horizon, text(size: 6.7pt, weight: "bold", fill: mf-accent)[throttle])))

    // Threshold markers
    #place(top + left, line(start: (182pt, 14pt), end: (182pt, 52pt), stroke: (paint: mf-accent, thickness: 0.8pt, dash: (2pt, 2pt))))
    #place(top + left, line(start: (226pt, 14pt), end: (226pt, 52pt), stroke: (paint: mf-stroke, thickness: 0.9pt)))

    // Labels below thresholds
    #mf-at(146pt, 54pt, box(width: 66pt, align(center)[
      #text(size: 6.6pt, weight: "bold", fill: mf-accent)[memory.high]
      #linebreak()
      #text(size: 6.1pt, fill: mf-accent)[direct reclaim]
    ]))
    #mf-at(194pt, 76pt, box(width: 46pt, align(right)[
      #text(size: 6.6pt, weight: "bold")[memory.max]
      #linebreak()
      #text(size: 6.1pt, fill: mf-muted)[OOM ceiling]
    ]))

    // Callout left
    #mf-at(8pt, 56pt, box(width: 132pt, align(left, text(size: 6.4pt, fill: mf-muted)[Healthy file readers fill right up to memory.high with droppable page cache; check PSI and refaults, not memory.current alone.])))
  ],
  kind: image,
  caption: [Linux cgroup v2 memory limits: `memory.current` includes reclaimable file cache alongside anonymous memory, while crossing `memory.high` enters the accented throttling and direct-reclaim band ahead of `memory.max` @linux-cgroup2.],
) <fig-group-limits>

Separating a healthy full cache from active thrashing requires measuring _time lost waiting for memory_, not raw occupancy. Pressure Stall Information (PSI) exposes that wait directly in each cgroup's `memory.pressure` file as smoothed percentages over 10-, 60-, and 300-second windows alongside cumulative stalled microseconds (`total`) @linux-psi @linux-src-7-4.#footnote[The three smoothed windows appear as `avg10`, `avg60`, and `avg300`. A high `some` percentage does not automatically mean total service throughput dropped by the same fraction, because unblocked threads can keep running while one thread stalls @linux-psi.] The `some` line tracks wall time when at least one task is stalled waiting on memory. The `full` line tracks wall time during which _every_ non-idle task in the cgroup stalls simultaneously, giving a direct signal of lost compute capacity.

Pair `memory.pressure` with two cumulative counters in `memory.stat`: `workingset_refault_file` and `workingset_refault_anon`, which increment by each refaulted folio's base-page count whenever a previously evicted page has to be fetched right back in @linux-cgroup2 @linux-src-7-4. Watch their delta rate per second rather than raw totals. Rising refault rates alongside sustained `memory.pressure` are strong diagnostic evidence that reclaim is cutting into the active working set.

In Kubernetes clusters, dashboards alerting on raw `memory.current` routinely page engineers for healthy pods full of droppable file cache. Kubernetes's `container_memory_working_set_bytes` metric subtracts `inactive_file` from `memory.current`, yet still includes active file pages, dirty buffers, and `tmpfs` @linux-cgroup2. Meanwhile, a pod memory-mapping a database index larger than container RAM can stay below its hard cap while hitting severe tail-latency cliffs from eviction thrashing and TLB shootdowns. Alert on sustained `memory.pressure`, rising refault rates, and `memory.events` limit counts instead. Whenever swap is disabled, watch `anon` in `memory.stat` directly: anonymous memory pressing against `memory.max` leaves the kernel no clean file cache to drop before the OOM killer fires.

Everything from DRAM cells through Linux reclaim assumed general-purpose CPU cores fighting latency with deep caches and out-of-order pipelines. Graphics processors and AI accelerators make the opposite trade: @sec-warps-occupancy examines how thousands of concurrent hardware threads saturate terabytes per second of stacked memory without giant per-thread caches.
