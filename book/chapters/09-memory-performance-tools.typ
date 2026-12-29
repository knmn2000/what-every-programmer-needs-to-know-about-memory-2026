#import "../template.typ": (
  mp-block, mp-varrow, ckt-dot, rule-black,
  mp-pastel-tan, mp-pastel-blue, mp-pastel-green,
)

= Memory Performance Tools

In `gather` the statement `sum += a[idx[i]]` reads two arrays. The processor can prefetch consecutive lines of `idx`, yet it still needs each index before it can form the corresponding address in `a`, so reusing the index buffer saves allocation calls while leaving that dependence intact. Look first at how often the core stalls for data, because a million cache misses cost little when the core has other work ready while lines arrive.

== Is it memory, and which level is stalling?

Optimized builds still need debug information, for example #box[`-O2 -g`]. Line tables map instruction addresses to source lines, and full debug information preserves struct field names and offsets. Enable frame pointers if call stacks break off before reaching the caller.

On Linux, #box[`perf stat --topdown -r 5 -- ./scan`] profiles a test program named `scan` across five identical runs (repeating `gather` until it dominates run time) and prints the spread in elapsed time. If `perf` reports limited access, an administrator must lower `kernel.perf_event_paranoid`. Processors without these metrics may expose the same breakdown under another name, which #box[`perf list`] prints.

Hardware performance counters are registers that count cycles, completed instructions and events such as cache misses. Top-down analysis accounts for each slot in which the core could have started a micro-operation, one of the steps into which the processor decodes an instruction. A core that can start four such operations per cycle has 400 slots in 100 cycles.

A slot counts as _retiring_ if the processor commits the result. Work it discards after a wrong branch prediction counts as _bad speculation_. An empty slot is _frontend bound_ if the core could have accepted work but the hardware that fetches and decodes instructions could not supply it. If work was ready and the core could not accept it, the slot is _backend bound_.

A spin loop can retire millions of instructions while it waits for one flag to change. A scalar loop can retire eight additions where one vector instruction would suffice. Even with a high retiring share, check how many results the program produces per second.

Follow the largest share down one level at a time (Figure~9.1). A large fraction of a small loss accounts for little of the run. If the back end dominates, add #box[`--td-level 2`] to separate limits on execution resources (_core bound_) from waits for loads and stores (_memory bound_). Where the processor supports a deeper breakdown, follow a large memory share into L1, L2, L3, DRAM or store stalls.

If 240 of the 400 slots are backend bound and 180 are memory bound, memory accounts for 45 percent of all slots and three quarters of the back end's loss. Never add percentages across levels. One includes the other, and deeper metrics may count cycles or stalled cycles instead of slots.

#figure(
  box(width: 240pt, height: 139pt)[
    #let node(x, y, w, color, title, detail) = place(
      top + left, dx: x, dy: y,
      mp-block(w, 27pt, color, title, sub: detail, font-size: 8.5pt),
    )
    #let wire(x, y, dx, dy) = place(top + left, dx: x, dy: y,
      line(end: (dx, dy), stroke: 0.75pt + rule-black))
    #let note(x, y, w, label) = place(top + left, dx: x, dy: y,
      box(width: w, height: 12pt, align(center + horizon, text(size: 8.1pt, label))))
    #node(43pt, 0pt, 152pt, mp-pastel-tan, [Is it memory?], [`perf stat --topdown --td-level 2`])
    #mp-varrow(119pt, 29.3pt, 46pt, both: false)
    #note(123pt, 31.5pt, 60pt, [Memory bound])
    #node(43pt, 46pt, 152pt, mp-pastel-blue, [Which level?], [L1, L2, L3, DRAM or stores])
    #wire(119pt, 75.3pt, 0pt, 6.7pt)
    #wire(78.5pt, 82pt, 121.5pt, 0pt)
    #ckt-dot(119pt, 82pt, r: 1.35pt)
    #wire(78.5pt, 82pt, 0pt, 17pt)
    #wire(38pt, 99pt, 81pt, 0pt)
    #ckt-dot(78.5pt, 99pt, r: 1.35pt)
    #for x in (38pt, 119pt) {
      mp-varrow(x, 99pt, 109pt, both: false)
    }
    #mp-varrow(200pt, 82pt, 109pt, both: false)
    #note(26pt, 84.5pt, 51pt, [Slow loads])
    #note(133pt, 84.5pt, 64pt, [Contested lines])
    #node(0pt, 109pt, 76pt, mp-pastel-green, [Source line], [`perf mem`])
    #node(81pt, 109pt, 76pt, mp-pastel-green, [Struct field], [`perf annotate`])
    #node(162pt, 109pt, 76pt, mp-pastel-green, [Cache line], [`perf c2c`])
  ],
  kind: image,
  caption: [Tools for tracing a stall to code or data.],
) <fig-stall-diagnosis>

The `-d` option adds L1 data and last-level cache counts, a second `-d` adds TLB events, and a third adds prefetch events. An L1 TLB miss can still hit in the second-level TLB, so a raw miss count can overstate the cost of translation. Page-walk events have processor-specific names, which #box[`perf list`] prints.

If requested events outnumber available hardware counters, `perf` rotates them in groups, or _multiplexes_ them. With #box[`--no-metric-only`] (which restores per-event columns hidden by `--topdown`), a count followed by `(25.00%)` means the counter ran for a quarter of the interval and `perf` scaled the result up by four. A quarter spent in startup tells little about the hot loop, so request fewer events per run.

A miss count means little without the number of loads behind it. A million L2 misses in 100 million loads is ten per thousand, and in ten million loads it is a hundred. Leave hardware prefetch misses out of demand-miss rates, because a prefetch that misses L2 can bring a line of `idx` from DRAM early enough for every demand load of that line to hit L1.

To locate a miss, a profiler can interrupt the program each time a counter overflows and record the current instruction address. On an out-of-order core the interrupt can arrive several instructions late. This error, called _skid_, can put the blame on the loop branch. With precise sampling the hardware records the operation itself and can supply both the address it read and the time it took.

Recording with #box[`perf mem record ./scan`] and inspecting with #box[`perf mem report`] exposes those load samples. Where hardware supports a latency filter, adding #box[`--ldlat 128`] during recording selects loads slower than 128 cycles, though queueing can form part of that delay. The report shows whether each load hit L3 or went to DRAM, along with any TLB miss.

Both loads in `gather` can map to one source line, so compare the sampled addresses against the ranges of `idx` and `a`. When slow loads fall in `a` and miss L3, test several prefetch distances `d`; a useful `d` lowers both elapsed time per element and cycles stalled with an L3 miss outstanding. Keeping the latency threshold fixed ensures both runs sample the same class of loads.

For a loop over records, recent versions of `perf` offer a data-type view built from debug information. Running #box[`perf annotate --data-type=quote`] (or sorting #box[`perf mem report`] by `typeoff`) breaks samples down by field, showing whether slow loads read `price`.

== Finding false sharing and NUMA imbalance

If adding threads slows the loop, or the L3 breakdown shows contested accesses, another core may hold the only current copy of the line. Recording with #box[`perf c2c record -- ./scan`] and reporting with #box[`perf c2c report --stdio`] ranks cache lines by how often a sampled load found its line modified in another core's cache. A local hit stays on the same socket, whereas a remote hit crosses to another socket.

Grouping samples with #box[`-c tid,iaddr`] keeps thread identifiers alongside code addresses and source lines so byte offsets and stores can be checked. If one worker updates its counter at offset 0 and another reads its own at offset 8, each update invalidates the reader's copy. Different threads accessing disjoint fields on one line with at least one writer indicate false sharing; move the counters a line apart.

If both workers update the same counter at offset 0, that is true sharing. Padding cannot help there, so have each worker accumulate a local subtotal before adding to the shared count.

Samples can miss quiet lines. On a machine that prefetches adjacent lines in pairs, `--double-cl` groups each pair in the report, though the original offsets still show which fields share one line.

For remote DRAM loads, #box[`numastat -p`] prints how much memory a process holds on each NUMA node. For process 4217, #box[`/proc/4217/numa_maps`] prints one row per mapping, with `N0=` and `N1=` counting pages on nodes 0 and 1.

When workers span two NUMA nodes yet nearly all of an array's pages lie on node 0, check which thread cleared the array. Under the default first-touch policy, one thread on node 0 zeroing every page places the entire array there; pinning workers to their NUMA nodes and letting each clear its own pages splits the placement.

The counters that `numastat` prints without arguments describe allocation locality. A page that Linux supplied locally still counts as a local allocation after a worker on another NUMA node has read it a million times, so confirm runtime traffic with remote DRAM samples in #box[`perf mem`] and remote transfers in #box[`perf c2c`].

== Inspecting struct layouts, heap churn, and GPU rooflines

When samples cluster on `price`, #box[`pahole -C quote ./scan`] reads the `-g` debug information and prints the struct's exact layout. The original 40-byte quote has alignment holes of seven bytes before `time` and six before `price`, plus four bytes of tail padding. Because `pahole` describes one element, work out array line crossings by hand: in a line-aligned array the second quote starts at byte 40, so its `price` at offset 24 begins on the next 64-byte line.

The `--reorganize` option suggests a field order that minimizes size. It cannot tell which fields a loop reads together or which ones different workers write, so two independent counters may end up on the same line.

To see whether a smaller layout saved memory, read #box[`/proc/4217/smaps_rollup`], which lists resident, proportional and private totals. Virtual size includes address space the program reserved but never touched, while resident pages occupy physical memory. Private pages belong to one process alone, whereas shared pages count in full toward each sharer's resident total. A process with 10~MB private and 10~MB shared with one other process has 20~MB resident and a proportional share of 15~MB.

When delay arrives on the first pass, #box[`/usr/bin/time -v`] or `getrusage` separates minor faults from major faults. A minor fault requires no storage read, whereas a major fault can leave the thread waiting for the drive.

A small heap can hide frequent allocations. Tracing with #box[`heaptrack ./scan`] records a call stack for every heap call while leaving compute between calls at native speed, exposing peak live bytes, total calls and temporary allocations by site.

In Denis Bakhvalov's profile of the Stockfish chess engine, two long-lived blocks from one routine held about 182~MB of a 204~MB peak. Nearly half the calls returned blocks the program freed almost at once, mostly scratch space for `std::stable_sort`. An in-place stable sort removed those allocations but cost 8 percent in performance, showing that a heap fix belongs in the code only if unprofiled wall time improves.

On a small input, #box[`valgrind --tool=dhat ./scan`] instruments every memory access and writes a report viewed in `dh_view.html`, showing bytes read and written per byte allocated at each site. For sites whose blocks share one size up to 1,024 bytes, a histogram counts accesses at each byte offset; matching offsets against `pahole` separates unused fields from holes, while `--mode=copy` highlights calls that copy the most bytes.

Instruction counts from #box[`valgrind --tool=cachegrind ./scan`] (inspected with `cg_annotate`) barely vary between runs. With #box[`--cache-sim=yes`] it also simulates strict least-recently-used caches while omitting kernel activity and competing processes. Valgrind's developers quote a slowdown of 20 to 100 times, so a six-second test takes two to ten minutes; measure real misses on hardware.

For a GPU program, start with a timeline profiler (such as Nvidia's Nsight Systems or `rocprofv3`). Gaps between kernels point to host waits or communication delays. Match the longest compiled operation's shapes and layouts back to source: the compiler may fuse several steps into one operation, whereas two separate kernels often leave an intermediate array traveling to HBM and back.

On an Advanced Micro Devices GPU, #box[`rocprof-compute profile`] measures arithmetic and bandwidth ceilings on the installed device, and #box[`rocprof-compute analyze`] reads the saved metrics. Nvidia's Nsight Compute draws the same kind of chart when `ncu` collects a roofline section comparing measured throughput against L2 and HBM ceilings.

Operations per byte increase from left to right. Bandwidth limits a point just under the sloping HBM line, and arithmetic limits one near the flat roof. For the L2 roof, divide operations by L2 traffic, which may exceed HBM traffic. Uncoalesced loads add bytes and move the point left along the slope.

A point far below every roof has another limit. Too few resident warps can leave a compute unit idle during a load, and scratchpad bank conflicts serialize accesses. Check occupancy and the sampled stall reasons.

Request only the counters needed to test one explanation, since the profiler may replay a kernel several times to gather them. Profile on an otherwise idle GPU because L2 and HBM counts can include traffic from other processes.

#figure(
  {
    set text(size: 8.3pt)
    set par(justify: false, leading: 0.35em)
    table(
      columns: (52pt, 69pt, 57pt, 1fr),
      align: left,
      inset: (x: 3pt, y: 2.6pt),
      table.header([*Question*], [*Tool*], [*What to read*], [*Caveat*]),
      [Where does work stall?], [`perf stat`], [Memory stalls], [Check counter run time],
      [Which load or field?], [`perf mem` or `perf annotate`], [Address, source, field], [Queue delays count too],
      [Which line moves?], [`perf c2c`], [Threads and offsets], [Quiet lines can be absent],
      [Where are the pages?], [`numastat -p`], [Size per node], [Loads can be remote],
      [Where are the holes?], [`pahole`], [Field offsets], [Check writers],
      [Who allocates?], [`heaptrack`], [Calls and peak bytes], [Time the change],
      [Which bytes get used?], [Valgrind `dhat`], [Counts by offset], [Check block sizes],
      [How much work?], [Valgrind `cachegrind`], [Instructions], [Misses use a model],
      [Which GPU limit?], [`rocprof-compute` \ or `ncu`], [Gap to roof], [Other jobs add traffic],
    )
  },
  kind: table,
  caption: [What each tool shows and where it can mislead.],
) <tab-memory-tools>

Start at the top of the profile and trace the largest stall to the memory level and the bytes responsible (Table~9.1). In `gather`, a change of layout or access order can let one line supply several doubles. Time the same work again, including any pass needed to rearrange the data. If the program finishes sooner, measure from the top again to see what limits it now. If it does not, restore the old code and test the next explanation.
