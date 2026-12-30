#import "../memfig.typ": *

= Compiler Aliasing, Auto-Vectorization, and Language Memory Layouts

Two programs that compute the same result from the same arrays can send very different streams of loads and stores to the hardware, because the compiler, the standard library, and the language runtime each add memory traffic that the source code does not show.

== Pointers, provenance, and what the compiler may assume <sec-provenance>

In @lst-column-walk, the inner loop of `columns` kept its running sum in a local variable. @lst-column-sum-c moves that loop into a helper that adds each product directly to `*total`, which reads like a change of style. GCC 13.3 at #box[`-O3 -mavx2`] turns it into @lst-column-sum-asm, loading `*total` once and storing it back to memory on every one of the 512 iterations, even though callers normally want only the last value.

#figure(
  mf-code(
    ```c
    enum { N = 512, PAD = 32 };
    typedef double padded_row[N + PAD];

    // The inner loop of columns(), as a helper
    void add_column(const double *row,
                    double *total,
                    const padded_row *b, int j)
    {
        for (int k = 0; k < N; k++)
            *total += row[k] * b[k][j];
    }
    ```,
  ),
  kind: raw,
  caption: [This version of the `columns` inner loop accumulates through a pointer instead of a local variable.],
) <lst-column-sum-c>

#figure(
  mf-code(
    ```asm
    ; rdi = row, rsi = total, rax = &b[k][j]
      vmovsd xmm1, QWORD PTR [rsi]  ; once
      ; [...]
    .L2:
      vmovsd xmm0, QWORD PTR [rdi]
      vmulsd xmm0, xmm0, QWORD PTR [rax]
      add    rax, 4352
      add    rdi, 8
      vaddsd xmm1, xmm1, xmm0
      vmovsd QWORD PTR [rsi], xmm1  ; every pass
      cmp    rax, rdx
      jne    .L2
    ```,
  ),
  kind: raw,
  caption: [GCC 13.3 at #box[`-O3 -mavx2`] stores `*total` on every iteration of `add_column`.],
) <lst-column-sum-asm>

The compiler has to allow for a caller passing `&row[5]` as `total`. In that call, the store in iteration 0 changes what iteration 5 loads, and C defines the result, so the compiled code must produce it. Declaring `row` as `const` doesn't help: `const` stops this function from writing through `row` and says nothing about writes through other pointers.

Every store must take effect before the next pair of loads. That costs more than the store itself: the compiler can't load four elements of `row` in advance, blocking vectorization (processing several array elements in one vector instruction).

Types settle some of these questions. C gives each object an effective type and allows access only through a compatible type, with a few exceptions such as the character types @c11-n1570. A store through a `double *` cannot change an `int`.

Take a loop that zeroes `out[i]` while `i < *n`, where `n` points to an `int`. If `out` is a `double *`, GCC 13.3 and Clang 18.1.3 read `*n` once and call `memset`. If `out` is a `char *`, they reload `*n` on every iteration because a character store may modify any object, including the count.

The exception runs one way only: reading a declared array of `char` through an `int *` is still undefined behavior. In `add_column`, all three pointers lead to doubles, so types rule nothing out.

Comparing addresses doesn't settle the question either. Take two neighboring integers `x = 1` and `y = 2` where `y` sits right after `x` in memory, so `p = &x + 1` and `q = &y` hold the exact same address bits. Even after the program checks `p == q` and stores 11 through `p`, GCC 8.1 and GCC 13.3 at `-O2` both print #box[`x=1 y=2 *p=11 *q=2`], making one address appear to hold two values at once @memarian-2019.#footnote[Memarian et al. documented this one-past-the-end puzzle in their formal investigation of C pointer provenance @memarian-2019.]

The compiler recorded that `p` came from `x`, concluded a store through `p` couldn't reach `y`, and kept using the old value of `y`. The allocation a pointer came from is its provenance, and the pointer's bits do not carry it. ISO C lets a pointer just past one object compare equal to a pointer to the next @c11-n1570, yet forbids storing through `p`, so the fault lies with the program. Adding #box[`-fno-strict-aliasing`] turns off only the type rule and leaves the output unchanged; code that computes every address from one base pointer, such as an arena with integer indices, stays inside one allocation and never raises the question.

Before moving the store out of `add_column`, check whether any caller can pass a `total` pointing inside `row` or `b`. When `total` cannot overlap either input, initialize a local `double sum = *total;`, accumulate into `sum`, and store it back once after the loop. That preserves the incoming value while telling the compiler in plain C that nobody sees intermediate totals.

Declaring the parameter #box[`double *restrict total`] expresses the same non-overlap contract directly. GCC 13.3 emits the same inner loop for both versions: the store moves out, and four multiplications run at a time, while the additions stay scalar for a reason @sec-restrict-mut explains.

A final path leaves the source unchanged and lets the compiler emit an address check before the loop, branching to a vector version when the check rules out unsafe dependencies and a scalar fallback otherwise. For simple two-array loops, GCC emits this guard at `-O3` and Clang from `-O2`, whereas GCC's `-O2` cost model skips loops needing a runtime check @gcc-optimize. For `add_column`, neither compiler attempts it even at `-O3`, so only a source edit moves the store out of the loop.

== `restrict`, `&mut`, and the vectorizer <sec-restrict-mut>

The C function in @lst-axpy-pair adds a multiple of one 2,048-float array to another. Without `restrict`, GCC 13.3 at #box[`-O2 -mavx2`] processes one float per instruction; adding `restrict` widens each instruction to eight floats across a 256-bit AVX2 register (@lst-axpy-x86).

On ARM64, Clang 18.1.3 already emits a runtime overlap guard at `-O2`. Compiling for size with `-Os` drops that extra fallback loop and isolates the effect of `restrict`, widening the kernel from one float to four in a 128-bit NEON register (@lst-axpy-arm). The inner loop of `rows` has the same shape on `double` elements, widening from one to four on x86-64 and from one to two on ARM64.

#figure(
  mf-code(
    ```c
    // C: the caller promises no overlap
    void axpy(float *restrict c,
              const float *restrict b, float x)
    {
        for (int j = 0; j < 2048; ++j)
            c[j] += x * b[j];
    }

    // Rust: the compiler rejects overlap
    fn axpy(c: &mut [f32], b: &[f32], x: f32) {
        for (cj, bj) in c.iter_mut().zip(b) {
            *cj += x * bj;
        }
    }
    ```,
  ),
  kind: raw,
  caption: [The same kernel in C with `restrict` and in Rust with an exclusive reference.],
) <lst-axpy-pair>

#figure(
  mf-code(
    ```asm
    ; plain pointers: one float per pass
    .L2:
      vmulss  xmm1, xmm0, DWORD PTR [rsi+rax]
      vaddss  xmm1, xmm1, DWORD PTR [rdi+rax]
      vmovss  DWORD PTR [rdi+rax], xmm1
      add     rax, 4
      cmp     rax, 8192
      jne     .L2

    ; with restrict: eight floats per pass
    .L6:
      vmulps  ymm0, ymm1, YMMWORD PTR [rsi+rax]
      vaddps  ymm0, ymm0, YMMWORD PTR [rdi+rax]
      vmovups YMMWORD PTR [rdi+rax], ymm0
      add     rax, 32
      cmp     rax, 8192
      jne     .L6
    ```,
  ),
  kind: raw,
  caption: [GCC 13.3 at #box[`-O2 -mavx2`] compiles `axpy` to a scalar loop without `restrict` and to a packed loop with it.],
) <lst-axpy-x86>

At `-O3` most of that gap vanishes, because both compilers vectorize the plain version behind the overlap check from @sec-provenance. GCC compares the two addresses in five instructions before the loop and keeps the scalar loop as a fallback, so `restrict` removes only the check and the second copy.

That check is cheap for two arrays and 2,048 elements, yet costs relatively more in short loops. Each extra array adds comparisons against every array the loop writes, so GCC at `-O2` and Clang at `-Os` skip it.

#figure(
  mf-code(
    ```asm
    // plain pointers: one float per pass
    .LBB0_1:
      ldr   s1, [x1, x8]
      ldr   s2, [x0, x8]
      fmadd s1, s0, s1, s2
      str   s1, [x0, x8]
      add   x8, x8, #4
      // [...] cmp with 8192, then b.ne

    // with restrict: four floats per pass
    .LBB1_1:
      ldr   q1, [x1, x8]
      ldr   q2, [x0, x8]
      fmla  v2.4s, v1.4s, v0.4s
      str   q2, [x0, x8]
      add   x8, x8, #16
      // [...] cmp with 8192, then b.ne
    ```,
  ),
  kind: raw,
  placement: auto,
  caption: [Clang 18.1.3 at `-Os` for ARM64 makes the same change, from `fmadd` on one float to `fmla` on four.],
) <lst-axpy-arm>

Compilers can miss `restrict` violations. If an object reached through a restricted pointer is modified, every access to it during the call must use that pointer or one derived from it; otherwise behavior is undefined @c11-n1570.

Suppose a variable-length `axpy` receives a `buf` filled with 41 ones and a caller invokes #box[`axpy(buf+1, buf, 1, 40)`]. Without `restrict`, each element adds its left neighbor and the last element ends at 41. With `restrict`, GCC 13.3 returns 41 at `-O2` (where the loop stays scalar) yet returns 2 at `-O3`. Clang 18.1.3 returns 2 at both levels, and 10 with `-mavx2`, because it loads 32 elements before storing any and finishes the last eight one at a time. Under #box[`-Wall -Wextra`], neither compiler warns. Keep `restrict` on small leaf kernels and out of public APIs, where you cannot see every caller that might break it.

Rust makes the same promise and enforces it in safe code. While an exclusive reference (`&mut`) is live, no other reference to the same data may be used, so `rustc` rejects the overlapping call above. That lets `rustc` mark `c` with LLVM's `noalias` attribute, the same one Clang emits for a `restrict` parameter.

Unsafe code can still break the rule @rust-reference. Suppose a function takes two mutable references `x` and `y`, writes 42 through `x`, writes 13 through `y`, and returns `*x`. Trusting `noalias`, a compiler may fold the return value to 42, so unsafe code passing the same address twice reads 42 from a slot holding 13 @jung-stacked-2020.#footnote[Jung et al. used this example to formalize Rust's aliasing rules in Stacked Borrows @jung-stacked-2020.]

LLVM miscompiled some code relying on `noalias`: `rustc` disabled it for `&mut` in February 2016, tried again in May 2018, pulled it that September, and enabled it for good in Rust 1.54 on 29 July 2021 (excluding types that are not `Unpin`, which may hold self-pointers) @rust-noalias.

Aliasing is only one reason a loop stays scalar (@tab-vec-blockers). In Clang, #box[`-Rpass-missed=loop-vectorize`] prints only "loop not vectorized", and #box[`-Rpass-analysis=loop-vectorize`] prints why @llvm-vectorizers (@lst-vec-remarks). GCC prints its reasons with #box[`-fopt-info-vec-missed`] @gcc-optimize.

The first row of @tab-vec-blockers also held back the additions in the repaired `add_column`. Floating-point addition is not associative, so combining four partial sums at the end can round differently from source order, and the compiler may not change the result on its own. Clang vectorizes the sum once a function begins with #box[`#pragma clang fp reassociate(on)`], or when you compile with #box[`-fassociative-math`], #box[`-fno-signed-zeros`], and #box[`-fno-trapping-math`]. For the early exit in the second row, compare a fixed block of 64 elements, combine matches with a bitwise OR, and only then test whether to exit, giving the inner loop a known length.

#figure(
  mf-code(
    ```text
    $ clang -O3 -mavx2 -c vec.c \
        -Rpass-missed=loop-vectorize \
        -Rpass-analysis=loop-vectorize
    vec.c:10:16: remark: loop not vectorized:
      cannot prove it is safe to reorder
      floating-point operations; [...]
      [-Rpass-analysis=loop-vectorize]
       10 |   *total += row[k] * b[k][j];
    vec.c:9:5: remark: loop not vectorized
      [-Rpass-missed=loop-vectorize]
        9 |   for (int k = 0; k < N; k++)
    ```,
  ),
  kind: raw,
  caption: [Clang 18.1.3 remarks on `add_column` (`vec.c`), wrapped to column width; `-Rpass-missed` reports the failure and `-Rpass-analysis` names the floating-point ordering block.],
) <lst-vec-remarks>

#figure(
  {
    set text(size: 8.2pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (70pt, 88pt, 82pt),
      align: (left, left, left),
      stroke: none,
      inset: (x: 3pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Loop body], [Clang's reason], [What unblocks it]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [`s += a[i]` \ (floating point)],
      [cannot prove it is safe to reorder floating-point operations],
      [permission to reassociate],

      [`if (a[i] == key)` \ `  return i`],
      [could not determine number of loop iterations],
      [test fixed blocks, then search one block],

      [`a[i] = g(a[i])`],
      [call instruction cannot be vectorized],
      [make `g` visible for inlining],

      [`a[i] +=` \ `  0.5f * a[i-1]`],
      [unsafe dependent memory operations in loop],
      [a different algorithm],

      [`y[i] += x[k[i]]`],
      [cannot identify array bounds],
      [`restrict` on `y`, with AVX2],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Five loops that Clang 18.1.3 leaves scalar at #box[`-O3 -mavx2`], with the reason that #box[`-Rpass-analysis=loop-vectorize`] prints.],
) <tab-vec-blockers>

A report of success can mislead as well. GCC announces that it vectorized the repaired `add_column` "using 32 byte vectors", yet that loop multiplies four pairs at once with `vmulpd` and then adds the four products one at a time with `vaddsd` to preserve their order. On ARM64, Clang reports the plain sum in @tab-vec-blockers as vectorized too, although it loads four doubles into two vector registers and adds them with four scalar `fadd` instructions.

One extra pointer, an early exit, or a compiler upgrade can drop a loop back to scalar code, and by default neither compiler says so. Auto-vectorization with no test behind it is luck. If a loop's speed matters, fail the build when it stops vectorizing or write the vector code yourself.

Your check has to disassemble the function and look for packed arithmetic in the hot loop, such as `vaddps` on `ymm` registers or `fadd v0.4s`. Both ordered sums above would fool a check that looked only for a success remark or any vector register. Because disassembly checks take upkeep, reserve them for the few loops a profile flags.

Wider instructions help only while data arrives fast enough. For each float, `axpy` moves 12 bytes: 4 from `b`, and 4 in each direction for `c`. On the 4-wide reference core, the scalar loop's six instructions need at least 1.5 cycles, setting a modeled execution ceiling of #box[32 GB/s], while the eight-wide loop could consume #box[256 GB/s].

With both arrays in L1, the wider loop can approach the full factor of eight. From DRAM, both versions share the #box[60 GB/s] system ceiling, capping the modeled gain at 60 / 32 = 1.9 times, and less when one core's miss slots fill before the channels do (@sec-littles-law). Vector width pays off for data in L1 or L2, so larger working sets must be tiled first (@sec-case-gemm).

== Inline storage versus the heap <sec-inline-storage>

A C++ `std::string` holding `cache-line-size` takes 32 bytes in libstdc++ 13, text included. Make the word plural, and the sixteenth character pushes the text into a separate heap block: constructing the string calls the allocator, and reading it touches a second cache line (@fig-inline-string).

Those two loads can't overlap, because the first supplies the pointer the second needs. In the reference model, that extra line costs up to 300 cycles from DRAM. Memory use doubles too: a million shorter strings take 32 MB, whereas each longer one also requests 17 bytes, which glibc's `malloc` serves from a 32-byte chunk, totaling 64 MB.

#figure(
  mf-canvas(240pt, 146pt)[
    // One byte is 7.5pt, so a 32-byte object spans 240pt.
    #let idx(x, y, body) = mf-at(x, y, text(size: 6.4pt, fill: mf-muted, body))
    #let title(y, body) = mf-at(0pt, y, text(size: 7.6pt, weight: "bold", body))
    #let chars(body) = text(font: mf-mono, size: 6.4pt, weight: "regular", body)

    // Row 1: inline form
    #title(0pt)[15 characters: one 32-byte object]
    #idx(1pt, 11pt)[0]
    #idx(61pt, 11pt)[8]
    #idx(121pt, 11pt)[16]
    #mf-at(0pt, 19pt, mf-node(60pt, 22pt, [pointer]))
    #mf-at(60pt, 19pt, mf-node(60pt, 22pt, [length], sub: [15]))
    #mf-at(120pt, 19pt, mf-node(120pt, 22pt, chars("cache-line-size\\0"), neutral: true))
    #mf-ortho(30pt, 41pt, 30pt, 50pt, arrow: false)
    #mf-ortho(30pt, 50pt, 180pt, 50pt, arrow: false)
    #mf-ortho(180pt, 50pt, 180pt, 41pt)
    #mf-at(30pt, 53pt, box(width: 150pt, align(center, text(size: 6.8pt, fill: mf-muted)[aims at its own bytes])))

    // Row 2: heap form
    #title(70pt)[16 characters: the object and a heap block]
    #idx(1pt, 81pt)[0]
    #idx(61pt, 81pt)[8]
    #idx(121pt, 81pt)[16]
    #idx(181pt, 81pt)[24]
    #mf-at(60pt, 89pt, mf-node(60pt, 22pt, [length], sub: [16]))
    #mf-at(120pt, 89pt, mf-node(60pt, 22pt, [capacity], sub: [16]))
    #mf-at(180pt, 89pt, mf-node(60pt, 22pt, text(weight: "regular")[unused], neutral: true))
    #mf-at(0pt, 89pt, mf-node(60pt, 22pt, [pointer], accent: true))
    #mf-ortho(30pt, 111pt, 60pt, 134pt, mode: "vh", accent: true)
    #mf-at(60pt, 123pt, mf-node(120pt, 22pt, chars("cache-line-sizes\\0"), accent: true))
    #mf-at(186pt, 125.5pt, box(width: 54pt, text(size: 7pt, fill: mf-accent)[second \ cache line]))
  ],
  kind: image,
  caption: [In libstdc++ 13, a 16th character moves the text out of the `std::string` object, and the pointer to it (accented) leads to a second cache line.],
) <fig-inline-string>

The object holds a pointer, a length, and 16 bytes storing either the characters with their terminating zero or a heap capacity. For a short string, the pointer aims at those 16 bytes inside the same object, so a read follows it without first testing which form the string has.

A raw `memcpy` would leave the pointer aimed at the old copy, so a growing `std::vector` must run a move constructor on every element to fix it. In libc++ 18.1.3 there is no self-pointer: the object packs 22 characters into 24 bytes, marks the long form with one flag bit, and tests that bit on every access. Characters begin at offset 1 on x86-64 (after the flag-and-length byte) and at offset 0 in the alternate layout used on Apple's ARM64 systems @libcxx-docs.

Rust's `String` and Go's `string` keep nothing inline (@tab-sbo-sizes). Rust moves every value by copying its bytes, which rules out a pointer into the object itself. Go's header contains only a pointer and a length, so a substring can share the bytes of the original string without copying them.

#figure(
  {
    set text(size: 8.6pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (94pt, 36pt, 48pt, 62pt),
      align: (left, right, right, left),
      stroke: none,
      inset: (x: 4pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([String type], [Object], [Inline], [Short form]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [libstdc++ 13], [32 B], [15 chars], [self-pointer],
      [libc++ 18.1.3], [24 B], [22 chars], [flag bit],
      [Rust `String`], [24 B], [0], [none],
      [Go `string`], [16 B], [0], [none],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Object size and inline capacity of four string types on 64-bit targets, checked by compiling. The first two rows are `std::string`.],
) <tab-sbo-sizes>

An inline buffer of 64 or 128 bytes would keep more strings off the heap, yet every object would carry the full buffer, even short strings and ones that still overflow. Consider a record with an 8-byte key and a name. With the 32-byte string it takes 40 bytes, and scanning a million keys reads 40 MB, or 0.67 ms at #box[60 GB/s].

With a 128-byte buffer, the string grows to 144 bytes and the record to 152 bytes, wider than a 64-byte line so every key pulls its own line. That scan now moves 64 MB in 1.07 ms, and every swap during a sort copies 152 bytes instead of 40. Inline storage fits short values read alongside the rest of their object; when a loop reads only the key, the name belongs in a separate array (@sec-play-layout).

Indices drop a pointer without enlarging anything. In the `struct edge` arena of @sec-play-allocation, an edge names its destination vertex with a 4-byte index where a pointer would take eight, so an edge and its weight fit in 8 bytes and one line holds eight of them. An index also stays valid when its array is copied or grown, unlike a pointer to one element.

== Escape analysis and what a collector scans <sec-gc-scan>

Suppose a Go service holds 1 GiB of long-lived, pointer-rich records in a cache no request is touching. Every garbage collection still has to inspect the pointers inside those records, and streaming 1 GiB (1.07 GB) at #box[60 GB/s] takes about 18 ms. That is only a bandwidth floor: Go skips trailing scalar fields past an object's last pointer @go-gc-guide, yet marking also chases pointers, updates mark bits, and coordinates concurrent workers on every cycle while the cache lives.

Values on a stack stay off the heap and vanish when their function returns, though live pointers on a stack still act as collector roots. The compiler keeps a value on the stack only if it can prove the value's lifetime ends with the call; otherwise it escapes to the heap @go-gc-guide.

Building with #box[`-gcflags=-m`] prints each decision (@lst-go-escape): `newEdge` returns `&e` and moves `e` to the heap, whereas `fill` writes into caller-owned memory. Those notes describe each function in isolation. When Go 1.26.9 inlined `newEdge` into a caller that soon dropped the pointer, that call allocated nothing, so a note on a constructor doesn't prove that a given call allocates.

#figure(
  mf-code(
    ```go
    // go build -gcflags=-m
    type edge struct{ to, weight uint32 }

    func newEdge(to, w uint32) *edge {
        e := edge{to, w}  // moved to heap: e
        return &e
    }

    // dst does not escape
    func fill(dst []edge, w uint32) {
        for i := range dst {
            dst[i] = edge{uint32(i), w}
        }
    }
    ```,
  ),
  kind: raw,
  caption: [Go's escape notes for a function that returns a pointer and one that fills a slice supplied by the caller.],
) <lst-go-escape>

Some habits from older releases no longer apply. A call such as #box[`make([]int, n)`], with `n` known only at run time, used to allocate on the heap every time, whereas recent compilers place more of these backing arrays on the stack @go-1-26. In Go 1.26.9, a non-escaping one stays there for up to four 8-byte integers, and the fifth sends it to the heap.

Among heap objects, the collector follows pointers from stacks and globals, marks everything reachable, and spends CPU time in proportion to live bytes it must scan @go-gc-guide. Objects of a pointer-free type live in separate blocks of memory, which the runtime calls `noscan` spans, and are marked without reading their contents.

Go 1.26 also made the Green Tea collector the default, with an expected 10 to 40% less collection overhead in GC-heavy programs @go-1-26. A better collector scans the same bytes more cheaply; a pointer-free layout removes them from the scan.

@tab-gc-scan shows how much of the same 64 MiB counts as scannable in five layouts. A slice's backing array is one object whose last pointer sits in its final element, so almost all of it counts even though half the bytes are plain integers. Linked as separate 16-byte nodes with no outer slice, each node counts only for its leading 8-byte pointer, yet the collector now finds and marks four million objects.

Replacing the pointer with an index removes the data from the scan entirely (@tab-gc-scan). In the last two rows, moving one pointer from offset 120 to offset 0 cuts each 128-byte object's scannable part to 8 bytes, leaving the 4 MiB slice of pointers that keeps those objects alive.

#figure(
  {
    set text(size: 8.6pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (154pt, 34pt, 52pt),
      align: (left, right, right),
      stroke: none,
      inset: (x: 4pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Layout], [Live], [Scannable]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [One slice of `{ptr, u32, u32}`], [64.1], [64.1],
      [Separate 16-byte nodes, pointer first], [64.1], [32.1],
      [One slice of `{u32, u32, u32, u32}`], [64.1], [0.1],
      [128-byte objects, pointer at offset 120], [68.1], [68.1],
      [128-byte objects, pointer at offset 0], [68.1], [8.1],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Deterministic live and scannable heap byte accounting (in MiB, including a 0.1 MiB runtime baseline) reported by Go 1.26.9 on a 64-bit target for 64 MiB of data in five layouts.],
) <tab-gc-scan>

In Go, remove pointers from large long-lived data before reaching for `sync.Pool`. Nodes linked through `*Node` can live in one flat slice and link by integer index, like `struct edge`, giving the collector nothing inside them to scan. You take on bookkeeping in exchange: the collector no longer frees single nodes, so you track unused slots by hand, and an index into the wrong slice compiles without complaint.

`sync.Pool` recycles short-lived buffers, cutting allocation rate and collection frequency, though the runtime may drop pooled items at any collection. Use it when short-lived buffers make up most of your garbage. For that idle 1 GiB cache, it leaves the work per cycle unchanged.

The runtime's own knobs likewise change how often a cycle runs without shrinking it. Doubling `GOGC` lets the heap grow roughly twice as far between collections, roughly halving their frequency @go-gc-guide; a large pointer-free index table still counts toward the live heap that sets this pace, so it can space collections farther apart while adding little scan work. As total memory approaches `GOMEMLIMIT`, the runtime collects more often. To prevent continuous collection, the runtime holds the collector to roughly 50% of CPU time, so sustained allocation can push memory past what is only a soft limit @go-gc-guide.

Knowing how caches, page tables, coherence fabric, OS queues, and compilers treat a load is still only diagnosis. Turning those rules into faster code means budgeting lines, records, and allocations before editing a loop (@sec-play-budgets), then timing each stage against your arithmetic.
