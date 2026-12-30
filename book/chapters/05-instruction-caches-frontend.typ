#import "../memfig.typ": *

= Instruction Caches, Frontend Stalls, and Code Layout

Once its decoded-instruction buffer drains, a core that can issue four instructions per cycle wastes all four issue slots on every cycle that no instructions arrive, even when every byte of the program's data sits in L1.

== L1i, the decoded-op cache, and fetch bandwidth <sec-instruction-supply>

Take a request handler whose data fits in the L1 data cache and whose branches are all predicted correctly. It can still slow to a fraction of the core's width once its hot code outgrows the L1 instruction cache (L1i). A load that misses in L1 leaves an out-of-order core with hundreds of younger instructions to work on while it waits (@sec-littles-law), but a missing line of instructions leaves only what was already fetched, and once that drains, every later stage of the pipeline goes idle together.

Suppose instructions average 4 bytes, so that a 64-byte line holds 16 of them, or four cycles of work for the reference model's 4-wide core. If every line has to come from L2 in 14 to 17 cycles and no two requests overlap, the core receives about one instruction per cycle, a quarter of its width. Fetching the next sequential line early hides part of that delay in straight-line code, much as a data prefetcher does for an array scan, but after a taken branch the next line is the wrong one. Fetch can run ahead only as far as the core can predict where branches lead, which is the job of the structures in @sec-branch-targets.

Instructions that hit in L1i still have to be decoded. On x86-64, decoding is slow because instruction lengths vary and the core must translate variable-length bytes into fixed-format internal steps called micro-operations: a near `ret` occupies one byte and a direct `call` five, so the start of the second instruction stays unknown until the first is measured. Decoding several instructions per cycle means locating boundaries across a wide block of bytes at once in power-hungry circuits. A decoded-op cache saves the finished micro-operations so a returning loop reads straight from it, bypassing both L1i and the decoders.

#figure(
  mf-canvas(240pt, 130pt)[
    // Row 1: where the next address comes from
    #mf-at(0pt, 0pt, mf-node(240pt, 18pt, [Predicted fetch address], neutral: true))

    // Left column: legacy decode path (accented)
    #mf-ortho(50pt, 18pt, 50pt, 36pt, accent: true)
    #mf-at(56pt, 22.5pt, text(size: 7pt, fill: mf-accent)[not in µop cache])
    #mf-at(0pt, 36pt, mf-node(100pt, 22pt, [L1i], sub: [32 KiB of raw bytes], accent: true))
    #mf-ortho(50pt, 58pt, 50pt, 76pt, accent: true)
    #mf-at(56pt, 62.5pt, text(size: 7pt, fill: mf-accent)[32 bytes/cycle])
    #mf-at(0pt, 76pt, mf-node(100pt, 18pt, [Six decoders], accent: true))
    #mf-ortho(50pt, 94pt, 50pt, 112pt, accent: true)
    #mf-at(56pt, 98.5pt, text(size: 7pt, fill: mf-accent)[up to 6 instructions/cycle])

    // Right column: decoded-op cache
    #mf-ortho(180pt, 18pt, 180pt, 36pt)
    #mf-at(186pt, 22.5pt, text(size: 7pt, fill: mf-muted)[hit])
    #mf-at(150pt, 36pt, mf-node(90pt, 58pt, [Decoded-op cache], sub: [4K µops]))
    #mf-ortho(180pt, 94pt, 180pt, 112pt)
    #mf-at(186pt, 98.5pt, text(size: 7pt, fill: mf-muted)[8 µops/cycle])

    // Decoders fill the decoded-op cache
    #mf-ortho(100pt, 85pt, 150pt, 85pt)
    #mf-at(100pt, 75pt, box(width: 48pt, align(center, text(size: 7pt, fill: mf-muted)[fill])))

    // Row 4: the queue both paths feed
    #mf-at(0pt, 112pt, mf-node(240pt, 18pt, [Micro-operation queue], neutral: true))
  ],
  kind: image,
  caption: [Golden Cove fills its micro-operation queue either through L1i and the decoders (accented) or directly from the decoded-op cache, which holds micro-operations (µops) that were decoded earlier.],
) <fig-frontend-path>

On Intel's Golden Cove core (@fig-frontend-path), a 32 KiB L1i sends 32 bytes per cycle to six decoders, whereas the decoded-op cache delivers up to eight micro-operations per cycle @intel-opt and holds about 4,096 of them @bakhvalov-2024. The gap is wider on AMD's cores. Zen 4 decodes four instructions per cycle but reads nine operations per cycle from a cache of 6.75K @amd-sog-zen4, and Zen 5 reads twelve instructions per cycle from a cache of 6K, against four per thread from its decoders @amd-sog-zen5. Falling back to the decoders can also outlast the code that caused it, since both AMD cores return from L1i to the decoded-op cache only at a taken branch.

Code footprint is therefore a working set, with a staircase like the one in @plt-latency-staircase. If each 4-byte instruction decodes to one micro-operation, Golden Cove's 4,096 entries cover roughly 16 KiB of code at best.#footnote[That 16 KiB figure is an approximate upper bound, since branch-target alignment and way packing limit how tightly decoded-op entries fill in practice.] A compact hot loop inside that bound streams from the decoded-op cache, a loop between 16 and 32 KiB hits in L1i yet passes through the decoders on every pass, and a larger one waits for L2. Redwood Cove's 64 KiB L1i moves that last step further out @intel-opt. Unrolling moves a loop up the staircase. A 300-operation body unrolled sixteen times becomes 4,800 operations, more than the cache holds, so measure an unrolled loop inside the program that will contain it as well as on its own.

ARM64 instructions are all 32 bits wide, so every boundary in a fetched block is known in advance and a wide decoder can start on all of them in parallel. With less to gain from saving decoded output, a designer can spend the area on raw instruction bytes. Host A reports 192 KiB of L1i on a performance core and 128 KiB on an efficiency core, room for 49,152 and 32,768 instructions. The last step of the staircase arrives later there, but code the size of Clang's 5,042 KB (@tab-code-footprints) would still overflow the larger cache more than 25 times.

#figure(
  {
    set text(size: 8.6pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (84pt, 72pt, 84pt),
      align: (left, right, right),
      stroke: none,
      inset: (x: 4pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Program], [Non-cold code], [Frontend Bound]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [Clang 17], [5,042 KB], [52.3%],
      [Blender], [313 KB], [29.4%],
      [CloverLeaf], [104 KB], [5.3%],
      [Stockfish], [99 KB], [25.8%],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Published code footprints on an Intel Alder Lake processor, with the share of pipeline slots lost to the frontend @bakhvalov-2024.],
) <tab-code-footprints>

In @tab-code-footprints, Frontend Bound is the share of pipeline slots, four per cycle on our model core, that the frontend left empty while the rest of the core could have accepted work. Compiling with Clang loses more than half of them, with about 150 times as much non-cold code as a 32 KiB L1i can hold. Footprint alone does not predict the loss, however. CloverLeaf and Stockfish each run roughly 100 KB of code, three times that L1i, yet Stockfish loses 25.8% of its slots and CloverLeaf only 5.3% @bakhvalov-2024. The footprint counts every line that is not cold, whereas stalls depend on how much of it is live at the same moment and how often branches redirect fetch from one piece to another.

Server code can overflow L2 as well. Across Google's warehouse-scale applications, instruction fetches missed in L2 between 5 and 20 times per thousand instructions @kanev-2015. At ten misses per thousand, our 4-wide model core has 25 cycles of work between misses, and each miss waits 45 to 80 cycles for L3. Fetching ahead hides some of that wait. Because L2 holds code and data together, a growing data working set can also evict instructions from it.

== Branch targets and the BTB <sec-branch-targets>

The loop in @lst-jump-chain contains almost nothing but direct jumps, each landing on the next. Every unconditional jump is taken on every pass (only the closing `jnz` falls through on exit), so the core never mispredicts a direction, and every target is a constant stored in the instruction itself. Past a certain number of jumps, each one starts to cost extra cycles anyway. That same failure bites large Go, Java, and C++ web services whose request path threads through dozens of middleware layers, interface calls, and generated serialization helpers, overflowing the target table even while branch direction prediction looks nearly spotless.

#figure(
  mf-code(
    ```asm
    ; one taken jump in every 16 bytes
    b0:   jmp b1     ; bytes 0-1
          align 16
    b1:   jmp b2     ; bytes 16-17
          align 16
    b2:   jmp b3     ; bytes 32-33
          align 16
    ; [...] thousands more
    last: dec ecx
          jnz b0
    ```,
  ),
  kind: raw,
  caption: [A chain of taken jumps at 16-byte spacing puts four branch targets in each 64-byte line and uses 8 of its bytes.],
) <lst-jump-chain>

Why would a direct jump, whose target is written in the instruction, need a predictor? The core can read that target only after decoding the jump, and decoding finishes several cycles after the bytes were fetched, while the fetch unit has to choose a new address every cycle. It chooses by looking up the address of the previous fetch block in a Branch Target Buffer (BTB), a cache that records where branches were found and where they went. A hit supplies the target before the jump has been decoded, or even recognized as a jump.

Direction and target are separate predictions, held in separate structures. A direction predictor decides whether a conditional branch will be taken, whereas the BTB says that a branch exists at all and where it leads. The jump chain gives the first nothing to do and fills the second. When the BTB has no entry for a direct jump, fetch carries on down the sequential path until the decoders find the jump, compute its target, and send fetch back, discarding the bytes read in between. An indirect jump takes longer to correct, because its target sits in a register or in memory and is known only once the jump executes.

Like data caches, BTBs come in levels. Zen 4 redirects fetch to a direct branch's target without losing a cycle when the target is among the 1,536 entries of its first level, whereas a hit in the 7,680-entry second level leaves three empty fetch cycles, called bubbles @amd-sog-zen4. At 16-byte spacing, 1,536 jumps occupy only 24 KiB. A chain of 2,000 jumps occupies 31 KiB, which still fits in a 32 KiB L1i, but if every target then comes from the second level, each pass loses 6,000 cycles to bubbles. Zen 5 raises the first level to 16K entries and pays eight bubbles for a hit in its 8K-entry second level @amd-sog-zen5. At the same spacing, 16K jumps span 256 KiB, so this chain would run out of L1i long before it ran out of targets.

A mispredicted branch costs more, commonly 13 cycles on Zen 4 within a range of 11 to 18 @amd-sog-zen4, and commonly 15 on Zen 5 within a range of 12 to 18 @amd-sog-zen5. Profilers count mispredictions separately from bubbles, so a program can report a nearly perfect prediction rate and still spend much of its time waiting for targets.

Untaken branches avoid most of this machinery. Fetch continues to the next address, and the bytes behind the branch are the ones the program needs. A conditional branch that has never been taken occupies no BTB entry on Intel cores @intel-opt, and on Zen 4 it occupies none until it is first taken @amd-sog-zen4. A taken branch also wastes fetch bandwidth, since the core discards the bytes after the jump in one block and those before the target in the next. Skylake can process two untaken branches per cycle but only one taken branch every two cycles @bakhvalov-2024. Ten well-predicted branches on a hot path therefore need at least 5 cycles if they all fall through and 20 if they are all taken.

The cheapest hot path is thus a straight line. When the common case falls through every test and only rare cases jump away, its instructions sit next to each other in fewer lines, each fetched block is used to the end, and BTB entries remain free for the calls and loops that have to be taken. A programmer can mark one branch as likely by hand, but which side is common is a fact about the workload, and @sec-code-layout takes it from a profile.

== Instruction translation, huge-page text, and shared-library calls <sec-itlb-text>

A 64 MiB program image spans 16,384 pages of 4 KiB, and fetch needs a translation for each page it enters. Those translations come from an instruction TLB (ITLB), separate from the data TLB of @sec-tlb-reach. Golden Cove's has 256 entries and reaches 1 MiB of code, twice the 512 KiB that Skylake reached with 128 @intel-opt. Code outside that reach falls back to the second-level TLB, whose 2,048 entries cover 8 MiB in the reference model and also serve data, and after that to a page walk (@sec-page-walk), while fetch waits. Host A's 16 KiB pages divide the count by four, to 4,096.

Mapped with 2 MiB pages, the same image needs only 32 translations, though the number of ITLB entries they occupy depends on the core. Intel lists the 64-entry ITLB of its Crestmont efficiency core as caching 4 KiB and 256 KiB translations @intel-opt, which implies that one 2 MiB page takes eight entries and that the whole ITLB reaches 16 MiB, a quarter of this image. Ivy Bridge E5 v2 servers had just eight ITLB entries for large pages, and Intel warns that mapping all of a program's text with large pages could slow it down there. Where the entries suffice, the gain can be worth having: in Intel's study of Ghost.js, large text pages cut ITLB stalls from 6.47% to 2.87% and improved performance by 5% @intel-opt.

Program text is mapped from a file, so huge pages for it depend on the filesystem and the linker as well as the kernel. In Linux 7.4, file-backed transparent huge pages apply to regular files on filesystems that support folios as large as 2 MiB on x86-64 @linux-thp. Older tuning guides instead recommend the kernel build option `CONFIG_READ_ONLY_THP_FOR_FS`, which 7.1 still offered. Linux 7.2 removed it. The linker also has to align the code to a 2 MiB boundary:

#block(breakable: false, mf-code[
```sh
-Wl,-zcommon-page-size=2097152
-Wl,-zmax-page-size=2097152
```
])

Alignment costs some padding. With these flags, the Clang binary grew from 111 MB to 114 MB @bakhvalov-2024.

Shared libraries spread hot code across still more lines and pages. When one library calls a function in another, the linker does not know where the callee will be loaded, so it directs the call to a short stub in the Procedure Linkage Table (PLT). The stub jumps through a slot in the Global Offset Table (GOT), an array of addresses kept in data memory (@lst-plt-call). On the first call, that slot leads into the dynamic linker, which finds the function and writes its address into the slot for later calls; setting `LD_BIND_NOW` resolves every slot at program startup instead @sysv-abi.

#figure(
  mf-code(
    ```asm
    ; direct call, resolved by the linker
      call lookup

    ; the same call into another library
      call lookup@plt
    lookup@plt:                ; 16-byte stub
      jmp  [rip+lookup@GOTPCREL]
      push 0                   ; first call only
      jmp  plt0                ; dynamic linker

    ; compiled with -fno-plt
      call [rip+lookup@GOTPCREL]
    ```,
  ),
  kind: raw,
  caption: [A direct call, a call through a PLT stub that loads its target from the GOT, and the same call with the stub removed.],
) <lst-plt-call>

Once the slot is filled, each call still executes one extra jump, loads eight bytes from the GOT, occupies another BTB entry, and usually touches another line of code, because the stubs sit together, away from their callers. A single call through the PLT is cheap when all of that hits. Suppose a service makes hot calls to 3,000 different library functions. Its stubs alone occupy 48,000 bytes, more than a 32 KiB L1i, and their jumps need nearly twice as many targets as Zen 4's first-level BTB holds. Compiling with #box[`-fno-plt`] makes the caller load the slot itself, which removes the stub along with its jump, BTB entry, and code line. The indirect load remains, and the program gives up lazy binding.

On about 20,000 Ivy Bridge machines at Google, frontend stalls took 15 to 30% of pipeline slots @kanev-2015. The study reports instruction footprints growing by around 30% a year for many key workloads, though the two series it plots differ widely, at 27.77% for `search2` and 3.23% for `bigtable`. Compounded, the first rate doubles a footprint in under three years and the second in about 22. In a large service with that profile, layers of tiny functions spread across dozens of shared libraries cost real throughput, and no data-cache tuning will recover it. Link the service's own internal libraries into one binary with Link-Time Optimization (LTO), which can also inline across the old library boundaries, and compile the remaining dynamic calls with #box[`-fno-plt`]. Keep libc, other system libraries, and true plugin boundaries dynamic, so that a security fix does not require relinking every program that uses them.

A small binary whose hot code already fits in L1i rarely sees instruction-cache gains from relinking (though LTO can still help through cross-file inlining). The Google study also found that data stalls cost more than frontend stalls @kanev-2015, so profile both on your own service before changing how it is linked.

== Hot and cold code: PGO, LTO, and BOLT <sec-code-layout>

Keeping rarely used data fields out of a hot record stops a scan from dragging dead bytes into cache (@sec-play-layout), and compiled code obeys the same rule. Consider a lookup function that begins with 16 bytes of setup and a test, followed by a 48-byte error handler that almost never runs. Together they fill one 64-byte line (@fig-hot-cold-layout), so every L1i fill brings in 48 bytes the CPU will not execute, wasting three quarters of the line and forcing a jump over them to reach the probe.

#figure(
  mf-canvas(240pt, 132pt)[
    // 64 bytes = 192pt, so one byte is 3pt. Rows start at x = 47pt.
    #let x0 = 47pt
    #let blk(byte, y, bytes, label, accent: false, neutral: false) = mf-at(
      x0 + byte * 3pt,
      y,
      rect(
        width: bytes * 3pt,
        height: 18pt,
        inset: 0pt,
        fill: if accent { mf-accent-fill } else if neutral { mf-bg-neutral } else { mf-bg-white },
        stroke: mf-stroke-w + if accent { mf-accent } else { mf-stroke },
        align(center + horizon, text(size: 7.4pt, fill: if accent { mf-accent } else { mf-stroke }, label)),
      ),
    )
    #let row(y, label) = mf-at(0pt, y, box(width: 43pt, height: 18pt, align(left + horizon, text(
      size: 7.4pt,
      fill: mf-muted,
      label,
    ))))

    #mf-at(0pt, 0pt, text(size: 7.6pt, weight: "bold")[Before: the hot path spans two lines])
    #row(13pt, [line 0])
    #blk(16, 13pt, 48, [error handler, 48 B], accent: true)
    #blk(0, 13pt, 16, [setup, 16 B], neutral: true)
    #row(35pt, [line 1])
    #blk(44, 35pt, 20, [next function])
    #blk(0, 35pt, 44, [probe, 44 B], neutral: true)

    #mf-at(0pt, 69pt, text(size: 7.6pt, weight: "bold")[After: the hot path fills one line])
    #row(82pt, [line 0])
    #blk(0, 82pt, 20, [setup, 20 B], neutral: true)
    #blk(20, 82pt, 44, [probe, 44 B], neutral: true)
    #row(104pt, [cold section])
    #blk(48, 104pt, 16, [other cold])
    #blk(0, 104pt, 48, [error handler, 48 B], accent: true)
  ],
  kind: image,
  caption: [Moving the error handler (accented) into a cold section lets the setup and probe code of one lookup share a single 64-byte line.],
) <fig-hot-cold-layout>

@lst-cold-split moves the handler to a section of cold code elsewhere in the binary and inverts the test, so that a successful lookup falls through. The conditional jump grows from two bytes to six because its target is now far away, yet setup and probe together take 20 + 44 = 64 bytes, exactly one line where the hot path used to need two. Repeated over thousands of functions, the same move packs hot code into fewer pages as well, which relieves the ITLB.

#figure(
  mf-code(
    ```asm
    ; before
    lookup:
      mov  rax, rsi
      and  rax, [rdi+8]
      mov  rdx, [rdi+16]
      test rdx, rdx
      jne  probe       ; taken every time
      ; [...] 48-byte error handler
    probe:
      ; [...] 44 bytes, ending in ret

    ; after: the same first four instructions
      je   lookup.cold ; never taken
      ; [...] 44 bytes, ending in ret
    ```,
  ),
  kind: raw,
  caption: [Inverting one test and moving the error handler away turns a jump taken on every lookup into a fall-through.],
) <lst-cold-split>

From source code alone, a compiler has to guess which side of a branch is rare and which of a thousand call sites is hot. Profile-Guided Optimization (PGO) replaces those guesses with counts. The program is built once with instrumentation, run under a representative load, and then built again with the recorded profile @llvm-pgo. The second build can inline the calls that ran often, move blocks that never ran out of line, and arrange the rest so that the most frequent successor of each block comes next in memory.

Marking known hot functions `always_inline` looks like a tempting shortcut around profiling, yet forced inlining copies the whole callee into every caller, error handler included. At twenty call sites, that 48-byte dead handler multiplies into 960 bytes, or 15 cache lines of code that never executes, quietly pushing hot code out of L1i. The authors of BOLT, the Binary Optimization and Layout Tool, examined cold blocks still mixed into hot code in finished binaries and traced most of them to inlining @panchenko-bolt-2019. Turn on PGO before hand-tuning functions or adding `always_inline`, and collect the profile under production-like load: Go ships built-in profile-guided builds (`default.pgo`), Rust exposes `-C profile-use`, and managed JIT runtimes like the JVM apply the same hot/cold layout continuously at run time. A stale or unrepresentative profile can hurt, because it moves blocks out of line that the current workload needs.

For performance work, Clang's manual recommends #box[`-fprofile-generate`], which instruments the compiler's intermediate representation, over #box[`-fprofile-instr-generate`], which suits coverage reports @llvm-pgo. An ordinary profile adds up a function's counts over all its callers. A second, context-sensitive round with #box[`-fcs-profile-generate`] instruments the program after inlining, so each inlined copy gets counts of its own and a block that is cold for only one caller can move out of that caller. Instrumented programs run 5 to 10 times slower while they collect @bakhvalov-2024, which usually rules out collecting on live traffic with tight latency limits.

An ordinary build compiles each source file separately, so even a good profile cannot inline a hot callee defined in another file. LTO postpones optimization until the linker can see every module. Full LTO merges them all into one module and optimizes it as a unit, whereas ThinLTO merges only a summary of each module and then optimizes the modules in parallel, so extra build cores shorten the link @llvm-thinlto.

BOLT runs last, on the linked binary, where the copies made by inlining already have their final addresses, and it reorders blocks and functions according to a profile of that same binary @panchenko-bolt-2019. The binary must keep its symbols and, for the full gain, be linked with #box[`--emit-relocs`]. BOLT's documentation also asks for #box[`-fno-reorder-blocks-and-partition`] when the compiler is GCC 8 or later.

Published BOLT results depend heavily on the build they started from @panchenko-bolt-2019. Facebook's data-center binaries improved by 5.4% on average and by 8.0% at most, for the HipHop Virtual Machine (HHVM). They had been compiled with GCC and given a profile-guided function order by a tool called HFSort, without PGO, and only HHVM used LTO. Clang had already been built with both PGO and LTO, yet BOLT sped it up by 15.0% on a full build and by up to 20.4% on a single input, while cutting taken branches by 44.3%. GCC, built with PGO but without LTO, gained 7.45%.

Top-down analysis shows whether any of these tools has something to fix. It charges a pipeline slot to Frontend Bound when the frontend supplied no operation although the backend could have accepted one, then divides the total in two @yasin-2014. Fetch latency covers cycles in which nothing arrived, as after an L1i miss, an ITLB miss, or a branch target that came late. Many of Google's workloads were starved that completely in 5 to 10% of all cycles @kanev-2015. Fetch bandwidth covers cycles in which some operations arrived but too few, as when a loop overflows the decoded-op cache and falls back to the decoders. Better layout and huge-page text mainly reduce the first, while the second calls for smaller hot loops, often through less unrolling. Tuning in @sec-is-it-memory begins with the same accounting, which sets Frontend Bound beside the data stalls of Chapters 3 and 4.

Everything up to this point assumed one core owned every cache line it touched until capacity forced an eviction. Add a second core writing to the same address, and private caches become replicated state that hardware has to keep consistent across the chip (@sec-coherence-directory).
