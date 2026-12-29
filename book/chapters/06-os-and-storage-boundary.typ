#import "../template.typ": (
  ink, heading-blue, rule-black, mp-cpu,
  mp-pastel-green, mp-pastel-tan, mp-pastel-blue,
  mp-block, mp-harrow, mp-varrow,
)

= The Operating System and Storage Boundary

== Lazy allocation and page faults

Linux first checks whether the process may write at the faulting address. Even if the page table has no entry for the page, the kernel knows which virtual address ranges belong to the process. For each range it records the permissions and where the contents come from. A store outside those ranges or into a read-only range causes a segmentation fault.

Suppose the store writes the first byte of a new array. The range is writable and _anonymous_, which means that no file supplies the bytes. Linux gives the page a zeroed frame, installs a writable page table entry, and restarts the store. Linux resolves this _minor fault_ without reading anything from storage.

The first store after `fork` is also a minor fault. The range permits the write, but the page table marks the shared frame read-only, so Linux copies the page and maps the writer to its own copy.

#figure(
  align(center)[
    #box(width: 240pt, height: 155pt)[
      #set text(size: 7.6pt, fill: ink)
      #set par(leading: 0.32em, justify: false)
      #let branch(x, y, body) = place(top + left, dx: x, dy: y, text(fill: heading-blue, body))

      #place(top + left, dx: 2pt, dy: 1pt, mp-block(108pt, 24pt, mp-pastel-blue, [Does the range allow\ this access?]))
      #mp-harrow(112pt, 13pt, 144pt, both: false)
      #branch(123pt, 3pt)[No]
      #place(top + left, dx: 144pt, dy: 1pt, mp-block(92pt, 24pt, mp-cpu, [Segmentation fault]))
      #mp-varrow(56pt, 27pt, 44pt, both: false)
      #branch(61pt, 32pt)[Yes]

      #place(top + left, dx: 2pt, dy: 44pt, mp-block(108pt, 24pt, mp-pastel-blue, [Must Linux fetch this\ page from storage?]))
      #mp-harrow(112pt, 56pt, 144pt, both: false)
      #branch(122pt, 46pt)[Yes]
      #place(top + left, dx: 144pt, dy: 44pt, mp-block(92pt, 24pt, mp-pastel-tan, [Major fault], sub: [Wait for the read]))
      #mp-varrow(56pt, 70pt, 87pt, both: false)
      #branch(61pt, 75pt)[No]
      #place(top + left, dx: 2pt, dy: 87pt, mp-block(108pt, 24pt, mp-pastel-green, [Minor fault], sub: [Zero, copy, or reuse a frame]))

      #mp-varrow(56pt, 113pt, 130pt, both: false)
      #mp-varrow(190pt, 70pt, 130pt, both: false)
      #place(top + left, dx: 2pt, dy: 130pt, mp-block(234pt, 20pt, mp-pastel-blue, [Update the page table and retry the instruction]))
    ]
  ],
  kind: image,
  placement: auto,
  caption: [How Linux handles a page fault on a load or store.],
) <fig-fault-path>

A program can also map a file, which makes the file's bytes appear at a range of its addresses. If another process has already read a page of that file into RAM, the first load from the page is a minor fault too. Linux points the page table entry at the frame that already holds the data.

If the kernel must fetch the page from storage, it starts a read and puts the faulting thread to sleep. The CPU runs other threads while the drive works. This _major fault_ takes tens of microseconds or longer on an NVMe drive. Budget 1 to 3 µs for a minor fault on a 4 KiB page (Figure 6.1), and far more if Linux has to free a frame first.

=== The cost of the first pass

Reserving a fresh 1 GiB range adds 1 GiB to the process's virtual size. Its _resident_ size counts only the pages it has in RAM. Writing one byte per 4 KiB page of the array requires 262,144 frames. If one thread takes 2 µs per fault, the time it spends handling faults alone is

$ (1 "GiB") / (4 "KiB") times 2 "µs" approx 0.52 "s." $

To move that delay out of the first request a server handles, have each worker write to its part of the array during initialization. Reading one byte per page leaves all the allocation work for the first writer, because Linux satisfies those reads by mapping the same read-only page of zeros.

== The page cache, memory-mapped files, and NVMe DMA

One process reads a 4 KiB block into a page of its own with `read`. A second process maps the file with `mmap`. How many copies of the block do the two processes need in RAM?

Linux uses otherwise idle RAM as a _page cache_. On a miss, the kernel issues an input/output (I/O) request to the NVMe drive. The drive transfers the block by DMA into a frame in the cache. For a buffered `read`, the CPU then copies the requested bytes into the caller's buffer. A hit skips the drive but still costs the copy.

The second process gets an address from `mmap`. On the first load, Linux maps the cached frame at that address. That leaves two copies, one in the page cache and one in the first process's buffer. A hundred more readers can map the file without adding another copy of the block.

=== When a write finishes

A buffered `write` copies bytes in the opposite direction and returns while the new data exists only in RAM. Linux marks the page _dirty_ and writes it back later. To wait until the data reaches storage, call `fsync` and check its result. Replacing a few bytes of an uncached page can force the kernel to read the rest of it first. Overwriting the whole page avoids that read.

If a program writes faster than the drive accepts data, dirty pages accumulate. Once their number crosses a threshold, background threads start writing them out. At a higher threshold Linux slows the writer itself until writeback catches up. A short test measures the rate of copying into RAM and misses the pauses that limit a long run.

=== What a mapped load can cost

For a read-only index that fits in RAM, a mapping lets the program follow offsets within the file as if they were pointers. The first load from a cached page costs 1 to 3 µs. Later loads cost 1 to 75 ns, like loads from any other array (Table 6.1).

A database may require a log record to reach storage before the page it describes. Once a store changes a shared writable mapping, Linux may write the dirty page back at any time. Even locking the page in RAM leaves the kernel free to write it. With a private buffer the database waits until the log record reaches storage before issuing the data write.

Suppose a thread holds a mutex while it looks up a key. One major fault puts that thread to sleep, and every thread waiting for the mutex then waits for the drive too.

Errors also arrive differently. A failed `read` returns an error code. A failed mapped load raises a signal at the instruction that touched the page, and by default that signal kills the process.

Eviction adds work even for read-only files. Before Linux reuses a mapped frame it must remove the page table entries that point to it. Cores updating the same tables contend on shared locks, and a TLB shootdown must invalidate any translations that other cores still hold.

By default, one fault on a mapped file reads 128 KiB around the missing page. That helps a scan and wastes most of the bandwidth on random loads. #link("https://www.cidrdb.org/cidr2022/papers/p13-crotty.pdf")[Crotty, Leis, and Pavlo] turned it off with `madvise`, then ran 100 threads of random reads over 2 TB with 100 GB of page cache on Linux 5.11.

The mapping matched direct reads for 27 seconds, about as long as 900,000 reads/s take to fill the cache. Its read rate then fell almost to zero for five seconds and recovered to about half the direct rate. To test a mapping on your kernel, keep measuring well after the cache fills.

=== Keeping many reads in flight

With _direct I/O_ the drive transfers the block straight into the program's buffer, with no page cache copy and no CPU copy (Figure 6.2). The program takes over caching and read-ahead, and it usually has to align the buffer, offset, and length to the drive's block size.

#figure(
  align(center)[
    #box(width: 240pt, height: 164pt)[
      #set text(size: 7.5pt, fill: ink)
      #set par(leading: 0.32em, justify: false)
      #let label(x, y, w, body) = place(top + left, dx: x, dy: y, box(width: w, align(center, body)))
      #for (y, name) in (
        (13pt, [Buffered read]),
        (52pt, [File mapping]),
        (91pt, [Direct I/O with `io_uring`]),
      ) {
        place(top + left, dx: 3pt, dy: y - 12pt, text(weight: "bold", size: 8pt, name))
        place(top + left, dx: 3pt, dy: y, mp-block(42pt, 21pt, mp-pastel-tan, [NVMe]))
      }
      #for y in (13pt, 52pt) {
        mp-harrow(47pt, y + 11pt, 86pt, both: false)
        label(47pt, y + 1pt, 39pt, [DMA])
      }
      #place(top + left, dx: 86pt, dy: 13pt, mp-block(54pt, 21pt, mp-pastel-blue, [Page cache]))
      #mp-harrow(142pt, 24pt, 182pt, both: false)
      #label(142pt, 14pt, 40pt)[CPU copy]
      #place(top + left, dx: 182pt, dy: 13pt, mp-block(54pt, 21pt, mp-pastel-green, [User buffer]))

      #place(top + left, dx: 86pt, dy: 52pt, mp-block(150pt, 21pt, mp-pastel-blue, [Page cache], sub: [The program reads this frame in place]))

      #mp-harrow(47pt, 102pt, 182pt, both: false)
      #label(47pt, 92pt, 135pt)[DMA into the caller's pages]
      #place(top + left, dx: 182pt, dy: 91pt, mp-block(54pt, 21pt, mp-pastel-green, [User buffer]))
      #place(top + left, dx: 3pt, dy: 125pt, mp-block(42pt, 34pt, mp-pastel-blue, [Kernel]))
      #place(top + left, dx: 182pt, dy: 125pt, mp-block(54pt, 34pt, mp-pastel-green, [Program]))
      #mp-harrow(182pt, 135pt, 47pt, both: false, col: heading-blue)
      #label(47pt, 124pt, 135pt)[Submission ring]
      #mp-harrow(47pt, 149pt, 182pt, both: false, col: heading-blue)
      #label(47pt, 152pt, 135pt)[Completion ring]
    ]
  ],
  kind: image,
  placement: auto,
  caption: [Three ways to read a block absent from RAM. Black arrows carry file data. Blue arrows carry requests and results.],
) <fig-file-reads>

Direct I/O determines where the bytes go. The choice of when to wait is separate. With Linux's `io_uring` interface a thread submits a batch of reads, works on earlier results, and checks which new reads have finished. The program and kernel share two circular queues, or _rings_.

The program writes each request, with its file offset, buffer address, and length, into the submission ring. It publishes the new tail with a release store and then submits the whole batch with one system call. The kernel reads the tail with an acquire load before reading the requests.

On the completion ring the roles reverse. The kernel publishes a result with a release store. The program reads the tail with an acquire load and checks the result before using the buffer.

How many buffers does the program need? Suppose the drive saturates at 900,000 random 4 KiB reads per second, with an average of 100 µs from submission to completion at that rate. Little's Law gives the average number of reads in flight.

$ "900,000 reads/s" times 100 "µs" = 90 "reads." $

With one buffer per read, the program needs at least 90 buffers. A single thread submits all 90 if the reads are independent. Through a mapping, the same rate would tie up about 90 sleeping threads. If each block contains the offset of the next, only one read stays in flight and the rate drops to 10,000 reads/s.

#figure(
  {
    set text(size: 8.3pt)
    set par(justify: false, leading: 0.4em)
    table(
      columns: (1.12fr, 1fr, 0.84fr, 1.45fr, 1.34fr),
      inset: (x: 4pt, y: 3.2pt),
      align: left,
      table.header(
        [*Access*], [*Time*], [*Extra CPU copy*], [*Page table or TLB work*], [*Typical use*],
      ),
      [First anonymous store], [1 to 3 µs], [None], [Map a zeroed frame], [Growing an array],
      [Copy-on-write fault], [1 to 3 µs], [One page], [Replace a shared mapping], [Private edits after `fork`],
      [Buffered `read`, hit], [Call + 0.2 µs copy], [Bytes read], [Buffer already mapped], [Scanning a file once],
      [First mapped load, hit], [1 to 3 µs], [None], [Map a cached frame], [Sharing a read-only index],
      [Later mapped load], [1 to 75 ns], [None], [TLB hit], [Repeated lookups],
      [Mapped load, miss], [Tens of µs or more], [None], [Map after the read], [Occasional cold lookups],
      [Direct I/O], [Tens of µs or more], [None], [Look up the buffer's frames], [Many independent reads],
    )
  },
  scope: "parent",
  placement: top,
  caption: [Working estimates for 4 KiB pages. The buffered copy moves 12 KiB at 60 GB/s, counting the ownership reads.],
) <tab-fault-costs>

== Transparent huge pages, reclaim, and container limits

With _transparent huge pages_, Linux backs the same 1 GiB array with 2 MiB pages. If the array starts on a 2 MiB boundary and every allocation succeeds at that size, 512 faults cover it. At 35 µs to clear each page plus 2 µs of other work, those faults take about 19 ms instead of 0.52 s.

The policy covers either every eligible anonymous range or only the ranges a program marks with `madvise`. Linux also merges small pages into huge ones later, in the background.

The first store can still take far longer than 37 µs. If no free 2 MiB block exists, the faulting thread may wait while the kernel compacts memory to build one. A service that cannot tolerate that pause should use the setting that falls back to small pages and compacts in the background.

=== Finding a free frame

When free frames run low, Linux starts reclaiming pages in the background, preferring those that programs have not used recently. It discards a clean file page immediately because the file still holds a copy. A dirty file page needs writeback first. An anonymous page has no file behind it, so Linux evicts it only if swap is available.

If free memory keeps falling, the thread that needs a frame has to free one itself. This _direct reclaim_ makes the first store to a new page wait for storage. When the working set exceeds available memory, each new page displaces one the program is about to use. The program then spends its time on evictions and faults, a state called _thrashing_.

On a machine with CXL memory, Linux can move a cold page there instead of evicting it. The next load then takes 180 to 350 ns rather than tens of microseconds.

=== Compressing cold pages

_Swap_ is space where Linux keeps evicted anonymous pages. It sits on a drive, or in RAM with `zram`, which compresses the pages. At two to one, 1 GiB of cold pages shrinks to about 512 MiB before bookkeeping. Incompressible data saves nothing.

`zswap` combines the two. It keeps compressed pages in RAM and writes the oldest to the drive when its space fills. Restoring a compressed page costs CPU time in place of a drive read.

=== Why a container slows down

A container can run short of memory on a machine with free frames, because Linux charges its processes to one _control group_ with limits of its own. In the version 2 interface, `memory.current` counts reclaimable file cache as well as anonymous pages and kernel memory. A container that reads large files often sits near its limit with plenty left to reclaim.

#figure(
  align(center)[
    #box(width: 240pt, height: 151pt)[
      #set text(size: 7.8pt, fill: ink)
      #set par(justify: false, leading: 0.32em)
      #mp-varrow(82pt, 144pt, 2pt, both: false)
      #for (y, amount, name) in (
        (31pt, [4 GiB], [`memory.max`]),
        (59pt, [3 GiB], [`memory.high`]),
        (87pt, [2 GiB], [`memory.low`]),
        (115pt, [1 GiB], [`memory.min`]),
      ) {
        place(top + left, dx: 0pt, dy: y - 3.5pt, box(width: 47pt, align(right, name)))
        place(top + left, dx: 49pt, dy: y - 3.5pt, box(width: 25pt, align(right, amount)))
        place(top + left, dx: 78pt, dy: y, line(length: 159pt, stroke: 0.5pt + rule-black))
      }
      #place(top + left, dx: 49pt, dy: 139pt, box(width: 25pt, align(right)[0]))
      #place(top + left, dx: 78pt, dy: 143pt, line(length: 159pt, stroke: 0.5pt + rule-black))
      #for (y, color, title, detail) in (
        (3pt, mp-cpu, [Blocked by the hard limit], [Failed reclaim can trigger a kill]),
        (31pt, mp-pastel-tan, [Threads must reclaim memory], [Stall time can rise]),
        (59pt, mp-pastel-blue, [Ordinary reclaim], none),
        (87pt, mp-pastel-green, [Best-effort protection], none),
        (115pt, mp-pastel-green, [Hard protection], none),
      ) {
        place(top + left, dx: 89pt, dy: y + 2pt, mp-block(148pt, 24pt, color, title, sub: detail, shadow: false))
      }
    ]
  ],
  kind: image,
  placement: auto,
  caption: [Four thresholds for one control group. Memory use increases upward.],
) <fig-group-limits>

In Figure 6.3, `memory.min` shields the first 1 GiB of usage when other groups run short, and `memory.low` shields the next GiB until Linux has nothing else to reclaim. Neither one shields the group from its own limits.

Above `memory.high`, here 3 GiB, Linux slows the group's allocating threads by making them reclaim memory. Crossing that threshold never triggers a kill. At `memory.max`, here 4 GiB, if reclaim cannot make room for another page, the kernel can kill a process in the group.

The kernel reports the time a group loses this way as _Pressure Stall Information_ in its `memory.pressure` file. The `some` share covers time when at least one thread waits for memory. The `full` share covers time when no thread with work to do can make progress. If `full` rises along with the count of `high` events in `memory.events`, compare the working set with `memory.high`.

Linux covers a drive read of tens of microseconds by running another thread. A DRAM load finishes too soon for that, so a CPU relies on large caches. A GPU gives each thread far less cache, yet a load from its HBM still takes hundreds of cycles. What keeps its arithmetic units busy in the meantime?
