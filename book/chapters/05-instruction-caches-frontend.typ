#import "../memfig.typ": *

= Instruction Caches, Frontend Stalls, and Code Layout

Once its decoded-instruction buffer drains, a core that can issue four instructions per cycle wastes all four issue slots on every cycle that no instructions arrive, even when every byte of the program's data sits in L1.

== L1i, the decoded-op cache, and fetch bandwidth <sec-instruction-supply>

Take a request handler whose data fits in the L1 data cache and whose branches are all predicted correctly. It can still slow to a fraction of the core's width once its hot code outgrows the L1 instruction cache (L1i).

A load that misses in L1 still leaves an out-of-order core with hundreds of younger instructions to run while it waits (@sec-littles-law). A missing line of instructions leaves only what was already fetched, and once that drains, every later stage of the pipeline goes idle together.

Suppose instructions average 4 bytes, so a 64-byte line holds 16 of them, or four cycles of work for the reference model's 4-wide core. If every line comes from L2 in 14 to 17 cycles with no overlap between requests, the core receives about one instruction per cycle, a quarter of its width.

Fetching the next sequential line early hides part of that delay in straight-line code, much as a data prefetcher does for an array scan, yet after a taken branch the next line is the wrong one. Fetch can run ahead only as far as the core predicts where branches lead (@sec-branch-targets).

Instructions that hit in L1i still have to be decoded. On x86-64, decoding is slow because instruction lengths vary and the core must translate variable-length bytes into fixed-format internal steps called micro-operations. A near `ret` takes one byte and a direct `call` takes five, so the start of the second instruction stays unknown until the first is measured.

Decoding several instructions per cycle means finding boundaries across a wide block of bytes at once in power-hungry circuits. A decoded-op cache saves the finished micro-operations so a returning loop reads straight from it, bypassing both L1i and the decoders.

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

On Intel's Golden Cove core (@fig-frontend-path), a 32 KiB L1i feeds 32 bytes per cycle to six decoders, whereas the decoded-op cache delivers up to eight micro-operations per cycle @intel-opt and holds about 4,096 of them @bakhvalov-2024. The gap is wider on AMD's cores. Zen 4 decodes four instructions per cycle yet reads nine operations per cycle from a 6.75K-operation cache @amd-sog-zen4, and Zen 5 reads twelve instructions per cycle from a 6K-instruction cache against four per thread from its decoders @amd-sog-zen5.

Falling back to the decoders can also outlast the code that caused it: both AMD cores return from L1i to the decoded-op cache only at a taken branch @amd-sog-zen4 @amd-sog-zen5.

Code footprint is a working set, with a staircase like @plt-latency-staircase. If each 4-byte instruction decodes to one micro-operation, Golden Cove's 4,096 entries cover roughly 16 KiB of code at best.#footnote[That 16 KiB figure is an approximate upper bound, since branch-target alignment and way packing limit how tightly decoded-op entries fill in practice.] A compact hot loop that fits can stream from the decoded-op cache; a loop between 16 and 32 KiB hits in L1i yet passes through the decoders on every pass; a larger loop waits for L2.

Redwood Cove's 64 KiB L1i moves that last step further out @intel-opt. Unrolling moves a loop up the staircase: a 300-operation body unrolled sixteen times becomes 4,800 operations, more than Golden Cove's decoded-op cache holds. Measure an unrolled loop inside the program that will contain it, not just on its own.

ARM64 instructions are all 32 bits wide, so every boundary in a fetched block is known up front and a wide decoder can start on all of them in parallel. With less to gain from saving decoded output, a designer can spend that silicon area on raw instruction bytes.

Host A reports 192 KiB of L1i on a P-core and 128 KiB on an efficiency core, room for 49,152 and 32,768 instructions. Even there, code the size of Clang's 5,042 KB (@tab-code-footprints) would overflow the larger cache more than 25 times.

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

In @tab-code-footprints, Frontend Bound is the share of pipeline slots, four per cycle on our model core, that the frontend left empty while the rest of the core could have accepted work. Compiling with Clang loses over half of them, with about 150 times as much non-cold code as a 32 KiB L1i holds.

Footprint alone doesn't predict the loss. CloverLeaf and Stockfish each run roughly 100 KB of code, three times that L1i, yet Stockfish loses 25.8% of its slots and CloverLeaf only 5.3% @bakhvalov-2024. The footprint counts every line that is not cold, whereas stalls depend on how much is live at the same moment and how often branches redirect fetch.

Server code can overflow L2 as well. Across Google's warehouse-scale applications, instruction fetches missed in L2 between 5 and 20 times per thousand instructions @kanev-2015. At ten misses per thousand, our 4-wide model core gets 25 cycles of work between misses, and each miss waits 45 to 80 cycles for L3. Fetching ahead hides part of that wait, yet because L2 holds code and data together, a growing data working set can evict instructions from it too.

== Branch targets and the BTB <sec-branch-targets>

The loop in @lst-jump-chain contains almost nothing but direct jumps, each landing on the next. Every unconditional jump is taken on every pass (only the closing `jnz` falls through on exit), so those jumps need no direction prediction and every target is a constant inside the instruction. Past a certain number of jumps, each one costs extra cycles anyway.

That same failure hits large Go, Java, and C++ web services whose request path threads through dozens of middleware layers, interface calls, and generated serialization helpers. The target table overflows even while branch direction prediction looks nearly spotless.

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

Why would a direct jump, whose target is written in the instruction, need a predictor? The core reads that target only after decoding the jump, which finishes several cycles after fetch, while the fetch unit must choose a new address every cycle.

It chooses by looking up the previous fetch block's address in a Branch Target Buffer (BTB), a cache recording where branches were found and where they went. A hit supplies the target before the jump is decoded, or even recognized as a jump.

Direction and target are separate predictions held in separate structures. A direction predictor decides whether a conditional branch will be taken, whereas the BTB says that a branch exists and where it leads. The jump chain gives the direction predictor nothing to do and fills the BTB.

When the BTB lacks an entry for a direct jump, fetch keeps reading down the sequential path until the decoders spot the jump, compute its target, and redirect fetch, discarding the bytes in between. An indirect jump takes longer to recover because its target sits in a register or memory and isn't known until the jump executes.

Like data caches, BTBs come in levels. Zen 4 redirects fetch to a direct branch's target with zero lost cycles when the target sits in its 1,536-entry first level, whereas a hit in its 7,680-entry second level leaves three empty fetch cycles, called bubbles @amd-sog-zen4. At 16-byte spacing, 1,536 jumps occupy only 24 KiB.

A chain of 2,000 jumps spans 31 KiB, fitting inside a 32 KiB L1i, yet if every target comes from the second level, each pass on Zen 4 loses 6,000 cycles to bubbles. Zen 5 raises the first level to 16K entries and pays eight bubbles for a hit in its 8K-entry second level @amd-sog-zen5. At the same spacing, 16K jumps span 256 KiB, so that chain would exhaust L1i long before the BTB.

A mispredicted branch costs more: commonly 13 cycles on Zen 4 within a range of 11 to 18 @amd-sog-zen4, and commonly 15 on Zen 5 within a range of 12 to 18 @amd-sog-zen5. Profilers count mispredictions separately from bubbles, so your program can report very few mispredictions and still spend much of its time waiting on targets.

Untaken branches skip most of this machinery: fetch keeps moving sequentially, and the bytes behind the branch are the ones the program needs. A conditional branch that has never been taken occupies no BTB entry on Intel cores @intel-opt, and on Zen 4 it takes none until first taken @amd-sog-zen4.

A taken branch also wastes fetch bandwidth, because the core discards the bytes after the jump in one block and those before the target in the next. Skylake handles two untaken branches per cycle yet only one taken branch every two cycles @bakhvalov-2024. Ten well-predicted branches on a hot path need at least 5 cycles if they all fall through and 20 if they are all taken.

The cheapest hot path is a straight line. When the common case falls through every test and only rare cases jump away, its instructions pack into fewer lines, each fetched block is used to the end, and BTB entries stay free for calls and loops that must be taken. You can mark one branch as likely by hand, yet which side is common depends on the workload, so @sec-code-layout takes that answer from a profile.

== Instruction translation, huge-page text, and shared-library calls <sec-itlb-text>

A 64 MiB program image spans 16,384 pages of 4 KiB, and fetch needs a translation for each page it enters. Those translations come from an instruction TLB (ITLB), separate from the data TLB of @sec-tlb-reach.

Golden Cove's ITLB holds 256 entries and reaches 1 MiB of code, twice the 512 KiB that Skylake reached with 128 @intel-opt. Code past that reach falls back to the 2,048-entry second-level TLB shared with data accesses (covering 8 MiB in our model), and then to a page walk (@sec-page-walk) while fetch stalls. Host A's 16 KiB pages divide the page count by four, to 4,096.

Mapped with 2 MiB pages, the same image needs only 32 translations, though how many ITLB entries they take depends on the core. Intel lists its Crestmont efficiency core's 64-entry ITLB as caching 4 KiB and 256 KiB translations @intel-opt, implying that one 2 MiB page takes eight entries and the whole ITLB reaches 16 MiB, a quarter of this image.

Ivy Bridge E5 v2 servers had just eight ITLB entries for large pages, and Intel warns that mapping all text with large pages could slow code down there @intel-opt. The benefit depends on having enough ITLB entries. In Intel's study of Ghost.js, large text pages cut ITLB stalls from 6.47% to 2.87% and lifted performance by 5% @intel-opt.

Program text is mapped from a file, so huge pages for it depend on the filesystem and linker as well as the kernel. In Linux 7.4, file-backed transparent huge pages apply to regular files on filesystems that support folios as large as 2 MiB on x86-64 @linux-thp. Older guides recommend the kernel build option `CONFIG_READ_ONLY_THP_FOR_FS`, which Linux 7.1 still offered; Linux 7.2 removed it. The linker must also align the code to a 2 MiB boundary:

#block(breakable: false, mf-code[
```sh
-Wl,-zcommon-page-size=2097152
-Wl,-zmax-page-size=2097152
```
])

Alignment costs some padding. With these flags, the Clang binary grew from 111 MB to 114 MB @bakhvalov-2024.

Shared libraries spread hot code across still more lines and pages. When one library calls a function in another, the linker doesn't know where the callee will be loaded, so it routes the call to a short stub in the Procedure Linkage Table (PLT).

That stub jumps through a slot in the Global Offset Table (GOT), an array of addresses kept in data memory (@lst-plt-call). On the first call, the jump through that slot leads into the dynamic linker, which finds the function and writes its address into the slot for later calls; setting `LD_BIND_NOW` resolves every slot at program startup instead @sysv-abi.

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

Once the slot is filled, each call still runs one extra jump, loads eight bytes from the GOT, takes another BTB entry, and usually touches another code line because the stubs sit together, away from their callers. One PLT call is cheap when all of that hits.

Suppose a service makes hot calls to 3,000 different library functions. Those stubs alone fill 48,000 bytes, larger than a 32 KiB L1i, and their jumps need nearly twice as many targets as Zen 4's first-level BTB holds. Compiling with #box[`-fno-plt`] makes the caller load the slot itself, dropping the stub, its jump, its BTB entry, and its code line; the indirect load stays, and you give up lazy binding.

On about 20,000 Ivy Bridge machines at Google, frontend stalls took 15 to 30% of pipeline slots @kanev-2015. The study reports instruction footprints growing around 30% a year for many key workloads, though its two plotted series differ widely, at 27.77% for `search2` and 3.23% for `bigtable` @kanev-2015. Compounded, the first doubles a footprint in under three years and the second in about 22.

In a large service with that profile, layers of tiny functions split across dozens of shared libraries cost real throughput, and data-cache tuning won't bring it back. Link the service's own internal libraries into one binary with Link-Time Optimization (LTO), which can inline across the old boundaries, and compile remaining dynamic calls with #box[`-fno-plt`]. Keep libc, system libraries, and true plugin boundaries dynamic so security fixes do not require relinking every binary that uses them.

A small binary whose hot code already fits in L1i rarely gains instruction-cache relief from relinking, though LTO can still help through cross-file inlining. The Google study also found that data stalls cost more than frontend stalls @kanev-2015, so profile both on your own service before changing how it links.

== Hot and cold code: PGO, LTO, and BOLT <sec-code-layout>

Keeping rarely used fields out of a hot record stops a scan from dragging dead bytes into cache (@sec-play-layout), and compiled code obeys the same rule. Picture a lookup function that starts with 16 bytes of setup and a test, followed by a 48-byte error handler that almost never runs. Together they fill one 64-byte line (@fig-hot-cold-layout), so the hot path wastes 48 bytes per L1i fill (three quarters of the line) and jumps over the handler to reach the probe.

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

From source code alone, a compiler has to guess which side of a branch is rare and which of a thousand call sites is hot. Profile-Guided Optimization (PGO) replaces those guesses with counts. You build once with instrumentation, run a representative load, and rebuild with the recorded profile @llvm-pgo. The second build can inline frequent calls, move unexecuted blocks out of line, and place each block's hottest successor next in memory.

Marking hot functions `always_inline` looks like a shortcut around profiling, yet forced inlining copies the whole callee into every caller, error handler included. Across twenty call sites, that 48-byte error handler multiplies into 960 bytes, or 15 cache lines of code that never executes pushing hot instructions out of L1i.

The authors of BOLT, the Binary Optimization and Layout Tool, inspected cold blocks still mixed into hot code in finished binaries and traced most of them to inlining @panchenko-bolt-2019. Turn on PGO before hand-tuning functions or adding `always_inline`, and collect the profile under production-like load: Go ships built-in profile-guided builds (`default.pgo`), Rust exposes `-C profile-use`, and managed JIT runtimes like the JVM apply the same hot/cold layout continuously at run time. A stale or unrepresentative profile can hurt by moving blocks out of line that the current workload needs.

For performance work, Clang's manual recommends #box[`-fprofile-generate`], which instruments the compiler's intermediate representation, over #box[`-fprofile-instr-generate`], which suits coverage reports @llvm-pgo. An ordinary profile sums a function's counts across all its callers.

A second, context-sensitive round with #box[`-fcs-profile-generate`] instruments the program after inlining, so each inlined copy gets its own counts and a block cold for only one caller can move out of that caller @llvm-pgo. Instrumented programs run 5 to 10 times slower during collection @bakhvalov-2024, which usually rules out collecting on live traffic with tight latency limits.

An ordinary build compiles each source file separately, so even a good profile can't inline a hot callee defined in another file. LTO defers optimization until the linker sees every module. Full LTO merges them into one module and optimizes it as a unit, whereas ThinLTO merges only module summaries and optimizes modules in parallel, so extra build cores shorten the link @llvm-thinlto.

BOLT runs last, on the linked binary, where inlined copies already have their final addresses, reordering blocks and functions from a profile of that binary @panchenko-bolt-2019. The binary must keep its symbols and, for the full gain, be linked with #box[`--emit-relocs`]. BOLT's documentation also asks for #box[`-fno-reorder-blocks-and-partition`] on GCC 8 or later.

Published BOLT results depend heavily on the starting build @panchenko-bolt-2019. Facebook's data-center binaries improved by 5.4% on average and up to 8.0% for the HipHop Virtual Machine (HHVM); they used GCC and HFSort's profile-guided function ordering without PGO, and only HHVM used LTO.

Clang was already built with both PGO and LTO, yet BOLT still sped it up by 15.0% on a full build and up to 20.4% on a single input while cutting taken branches by 44.3% @panchenko-bolt-2019. GCC, built with PGO without LTO, gained 7.45% @panchenko-bolt-2019.

Top-down analysis shows whether any of these tools has real work to fix. It charges a pipeline slot to Frontend Bound when the frontend supplied no operation while the backend could have accepted one, then splits that total in two @yasin-2014.

Fetch latency covers cycles where nothing arrived, as after an L1i miss, an ITLB miss, or a late branch target. Many of Google's workloads stalled that completely in 5 to 10% of all cycles @kanev-2015. Fetch bandwidth covers cycles where some operations arrived yet too few, as when a loop overflows the decoded-op cache and falls back to the decoders.

Better layout and huge-page text mainly cut fetch latency, while fetch bandwidth calls for smaller hot loops, often with less unrolling. Tuning in @sec-is-it-memory starts with that same accounting, placing Frontend Bound beside the data stalls of Chapters 3 and 4.

Everything so far assumed one core owned every cache line it touched until capacity forced an eviction. Add a second core writing to the same address, and private caches become replicated state that hardware must keep consistent across the chip (@sec-coherence-directory).
