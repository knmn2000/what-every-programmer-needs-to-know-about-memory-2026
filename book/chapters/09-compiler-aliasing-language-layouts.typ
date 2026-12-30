#import "../memfig.typ": *

= Compiler Aliasing, Auto-Vectorization, and Language Memory Layouts

Two programs that compute the same result from the same arrays can send very different streams of loads and stores to the hardware, because the compiler, the standard library, and the language runtime each add memory traffic that the source code does not show.

== Pointers, provenance, and what the compiler may assume <sec-provenance>

In @lst-column-walk, the inner loop of `columns` kept its running sum in a local variable. @lst-column-sum-c moves that loop into a helper that adds each product directly to `*total`, which reads like a change of style. GCC 13.3 at #box[`-O3 -mavx2`] compiles it into the loop in @lst-column-sum-asm, which loads `*total` once and then stores it back to memory on every one of the 512 iterations, although a caller normally wants only the last value.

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

The compiler has to allow for a caller that passes `&row[5]` as `total`. In that call, the store in iteration 0 changes the value that iteration 5 loads, and C defines the result, so the compiled code must produce it. Declaring `row` as `const` does not help, since `const` stops this function from writing through `row` and says nothing about writes through other pointers. Every store must take effect before the next pair of loads. That costs more than the store itself: the compiler cannot load four elements of `row` in advance, blocking vectorization (processing several array elements in one vector instruction).

Types settle some of these questions. C gives each object an effective type and allows access to it only through a compatible type, with a few exceptions such as the character types @c11-n1570. A store through a `double *` therefore cannot change an `int`. Take a loop that zeroes `out[i]` while `i < *n`, where `n` points to an `int`. If `out` is a `double *`, both GCC 13.3 and Clang 18.1.3 read `*n` once and call `memset`. If `out` is a `char *`, they reload `*n` on every iteration, because a character store may modify any object, including the count. The exception runs in one direction only: reading a declared array of `char` through an `int *` is still undefined behavior. In `add_column`, all three pointers lead to doubles, so types rule nothing out.

Comparing addresses does not settle the question either. Take two neighboring integers `x = 1` and `y = 2` where `y` sits directly after `x` in memory, so that `p = &x + 1` and `q = &y` hold the exact same address bits. Even after the program checks `p == q` and stores 11 through `p`, GCC 8.1 and GCC 13.3 at `-O2` both print #box[`x=1 y=2 *p=11 *q=2`], so one address appears to hold two values at once @memarian-2019.#footnote[Memarian et al. documented this one-past-the-end puzzle in their formal investigation of C pointer provenance @memarian-2019.] The compiler had recorded that `p` was derived from `x`, concluded that a store through it could not reach `y`, and went on using the old value of `y`. The allocation a pointer was derived from is called its provenance, and the pointer's bits do not contain it. ISO C allows a pointer just past one object to compare equal to a pointer to the next @c11-n1570, but it does not allow a store through that pointer, so the fault lies with the program. Adding #box[`-fno-strict-aliasing`] turns off only the type rule and leaves the output unchanged. Code that computes every address from one base pointer, as an arena with integer indices does, stays inside a single allocation and never raises the question.

Before moving the store out of `add_column`, check whether any caller can pass a `total` pointing inside `row` or `b`. When `total` cannot overlap either input, initialize a local `double sum = *total;`, accumulate into `sum`, and store it back once after the loop, preserving the incoming value while telling the compiler in plain C that nobody observes intermediate totals. Declaring the parameter as #box[`double *restrict total`] expresses the same non-overlap contract directly. GCC 13.3 generates the same inner loop for both versions: the store moves out, and four multiplications run at a time, while the additions still run one by one for a reason that @sec-restrict-mut explains.

A final path leaves the source unchanged and lets the compiler emit an address comparison ahead of the loop, branching to a vector version when the arrays are far enough apart and a scalar fallback otherwise. For simple two-array loops, GCC generates this guard at `-O3` and Clang from `-O2`, whereas GCC's `-O2` cost model declines loops that require a runtime check @gcc-optimize. For `add_column`, neither compiler attempts it even at `-O3`, and both keep the store inside the loop, so only a source edit removes it.

== `restrict`, `&mut`, and the vectorizer <sec-restrict-mut>

The C function in @lst-axpy-pair adds a multiple of one 2,048-float array to another. Without `restrict`, GCC 13.3 at #box[`-O2 -mavx2`] processes one float per instruction; adding `restrict` widens each instruction to eight floats across a 256-bit AVX2 register (@lst-axpy-x86). On ARM64, Clang 18.1.3 already emits a runtime overlap guard at `-O2`, so compiling for size with `-Os` suppresses that extra fallback loop and isolates the effect of `restrict`, widening the kernel from one float to four in a 128-bit NEON register (@lst-axpy-arm). The inner loop of `rows` has the same shape on `double` elements, widening from one to four on x86-64 and from one to two on ARM64.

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

At `-O3` most of that difference disappears, because both compilers then vectorize the plain version behind the overlap check from @sec-provenance. GCC compares the two addresses in five instructions before the loop and keeps the scalar loop as a fallback, so all that `restrict` removes is the comparison and the second copy. The check is cheap for two arrays and 2,048 elements. It costs relatively more in a loop of a few iterations, and each further array adds comparisons against every array the loop writes, so GCC at `-O2` and Clang at `-Os` leave it out.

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

No compiler verifies the promise that `restrict` makes. If an object reached through a restricted pointer is modified, every access to that object during the call has to go through that pointer, and otherwise the behavior is undefined @c11-n1570. Suppose a variable-length version of `axpy` receives a `buf` filled with 41 ones and a caller invokes #box[`axpy(buf+1, buf, 1, 40)`]. Without `restrict`, each element adds its left neighbor and the last element ends at 41. With `restrict` attached to the overlapping call, GCC 13.3 returns 41 at `-O2` where the loop stays scalar, yet returns 2 at `-O3`. Clang 18.1.3 returns 2 at both levels, and 10 once `-mavx2` is added, because it loads 32 elements before storing any of them and finishes the last eight one at a time. With #box[`-Wall -Wextra`], neither compiler prints a warning. Keep `restrict` on small leaf kernels and out of public APIs, where the author of the kernel cannot see the calls that would break it.

Rust makes the same promise and enforces it in safe code. While an exclusive reference (`&mut`) is live, no other reference to the same data may be used, so `rustc` rejects the overlapping call above with an error. It can therefore mark `c` with LLVM's `noalias` attribute, the one Clang emits for a `restrict` parameter. Unsafe code can still break the rule @rust-reference. Suppose a function takes two mutable references `x` and `y`, writes 42 through `x`, writes 13 through `y`, and returns `*x`. A compiler that trusts the two references may fold the return value to the constant 42, so unsafe code that passes the same address twice reads 42 from a slot that holds 13 @jung-stacked-2020.#footnote[Jung et al. used this example to formalize Rust's aliasing rules in Stacked Borrows @jung-stacked-2020.] The guarantee also proved hard to exploit. LLVM miscompiled some of the code that relied on it, so `rustc` stopped emitting `noalias` for `&mut` in February 2016, tried again in May 2018, withdrew it that September, and enabled it for good in Rust 1.54 on 29 July 2021 @rust-noalias. That release left out types that are not `Unpin`, which may contain pointers into themselves.

Aliasing is one of several reasons a loop stays scalar (@tab-vec-blockers). In Clang, #box[`-Rpass-missed=loop-vectorize`] prints only "loop not vectorized", and the reason comes from #box[`-Rpass-analysis=loop-vectorize`] @llvm-vectorizers, as shown in @lst-vec-remarks for `add_column` and a plain sum. GCC prints its reasons with #box[`-fopt-info-vec-missed`] @gcc-optimize. The first row of the table is also what held back the additions in the repaired `add_column`. Floating-point addition is not associative, so keeping four partial sums and combining them at the end can round differently from adding in source order. The compiler may not change the result on its own. Clang vectorizes the sum once a function begins with #box[`#pragma clang fp reassociate(on)`], or when the file is compiled with #box[`-fassociative-math`], #box[`-fno-signed-zeros`], and #box[`-fno-trapping-math`]. For the early exit in the second row, a loop can compare a block of 64 elements without leaving, combine the results with a bitwise OR, and only then test whether to stop, which gives the inner loop a known length.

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

One extra pointer, an early exit, or a compiler upgrade can return a loop to scalar code, and by default neither compiler says so. Auto-vectorization that no test checks is therefore luck. If a loop's speed matters, fail the build when it stops vectorizing, or write the vector code yourself. The test has to disassemble the function and find packed arithmetic in the hot loop, such as `vaddps` on `ymm` registers or `fadd v0.4s`, because both of the ordered sums above would pass a check for a success message or for any vector register. That is work to maintain, so reserve it for the few loops that a profile identifies.

Wider instructions help only while data arrives fast enough. For each float, `axpy` moves 12 bytes: 4 from `b`, and 4 in each direction for `c`. On the 4-wide reference core, the scalar loop's six instructions need at least 1.5 cycles, setting a modeled execution ceiling of #box[32 GB/s], while the eight-wide loop could consume #box[256 GB/s]. With both arrays in L1, the wider loop can approach the full factor of eight. From DRAM, both versions share the #box[60 GB/s] system ceiling, capping the modeled gain at 60 / 32 = 1.9 times, and less when one core's miss slots saturate before the channels do (@sec-littles-law). Vector width pays off for data in L1 or L2, so a larger working set has to be tiled first, as @sec-case-gemm does.

== Inline storage versus the heap <sec-inline-storage>

A C++ `std::string` that holds `cache-line-size` occupies 32 bytes in libstdc++ 13, text included. Make the word plural, and the sixteenth character pushes the whole text into a separate heap block, so constructing the string calls the allocator and reading it touches a second cache line (@fig-inline-string). The two accesses cannot overlap, because the first has to deliver the pointer that the second needs. In the reference model, the extra line costs up to 300 cycles when it comes from DRAM. Memory use grows too. A million of the shorter strings occupy 32 MB, whereas each longer one also requests 17 bytes, which glibc's `malloc` serves from a 32-byte chunk, so the total doubles to 64 MB.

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

The object consists of a pointer, a length, and 16 bytes that hold either the characters with their terminating zero or the capacity of a heap block. For a short string, the pointer aims at those 16 bytes inside the same object, so a read follows it without first testing which form the string has. Moves pay for that convenience. A raw `memcpy` of the object would leave the pointer aimed at the old copy, so a growing `std::vector` has to run a move constructor on every element to correct it. In libc++ 18.1.3 there is no such pointer: the object packs 22 characters into 24 bytes, marks its long form with one flag bit, and tests that bit on every access. The characters begin at offset 1 on x86-64, after a byte that holds the flag and the length, and at offset 0 in the alternate layout used on Apple's ARM64 systems @libcxx-docs.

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

An inline buffer of 64 or 128 bytes would keep more strings off the heap, but every object then carries the full buffer, including short strings and those that still overflow. Consider a record with an 8-byte key and a name. With the 32-byte string it occupies 40 bytes, and scanning one million keys reads 40 MB, or 0.67 ms at #box[60 GB/s]. With a 128-byte buffer the string grows to 144 bytes and the record to 152 bytes, wider than a 64-byte line, so every key pulls in its own cache line. That scan now moves 64 MB in 1.07 ms, and every swap during a sort copies 152 bytes instead of 40. Inline storage suits short values read alongside the rest of their object. When a loop reads only the key, the name belongs in a separate array (@sec-play-layout).

Indices remove a pointer without enlarging anything. In the `struct edge` arena of @sec-play-allocation, an edge names its destination vertex with a 4-byte index where a pointer would take eight, so an edge with its weight fits in 8 bytes and a line holds eight of them. An index also stays valid when the array it refers to is copied or grown, which a pointer to one of the elements does not.

== Escape analysis and what a collector scans <sec-gc-scan>

Suppose a Go service holds 1 GiB of long-lived, pointer-rich records in a cache that no request is currently using. Every garbage collection still has to inspect the pointers inside those records, and streaming 1 GiB, or 1.07 GB, across #box[60 GB/s] takes about 18 ms. That is only a bandwidth floor: Go skips trailing scalar fields past an object's last pointer @go-gc-guide, yet real marking also chases pointers, updates mark bits, and coordinates concurrent workers, and the scan repeats on every cycle for as long as the cache lives.

Values on a stack stay off the heap, disappearing automatically when their function returns (though live pointers stored on a stack still act as collector roots). The compiler places a value on the stack only if it can prove the value's lifetime ends with the call, and otherwise lets it escape to the heap @go-gc-guide. Building with #box[`-gcflags=-m`] prints each decision, as in @lst-go-escape: `newEdge` returns the address of `e`, moving `e` to the heap, whereas `fill` writes into memory that its caller already owns. The notes describe each function compiled on its own. When Go 1.26.9 inlined `newEdge` into a caller that soon dropped the pointer, the call allocated nothing, so a note on a constructor does not prove that a particular call to it allocates.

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

Among the objects that remain on the heap, the collector follows pointers from stacks and global variables, marks everything it can reach, and spends CPU time in proportion to the live bytes it has to scan @go-gc-guide. Objects of a type without pointers are kept in separate blocks of memory, which the runtime calls `noscan` spans, and are marked without reading their contents. Go 1.26 also made the Green Tea collector the default, with an expected 10 to 40% less collection overhead in programs that rely heavily on the collector @go-1-26. A better collector scans the same bytes more cheaply, whereas a layout without pointers takes them out of the scan.

@tab-gc-scan shows how much of the same 64 MiB counts as scannable in five layouts. A slice's backing array is a single object whose last pointer lies in its final element, so almost all of it counts, even though half of the bytes are plain integers. Linked together as separate 16-byte nodes with no outer slice, each node counts only for its leading 8-byte pointer, yet the collector now has four million objects to find and mark. Replacing the pointer with an index removes the data from the scan entirely. In the last two rows, moving one pointer from offset 120 to offset 0 cuts the scannable part of each 128-byte object to 8 bytes, leaving the 4 MiB slice of pointers that keeps those objects alive.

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

In Go, remove pointers from large long-lived data before reaching for `sync.Pool`. Nodes that link to each other through `*Node` can live in one flat slice and link by integer index, as in `struct edge`, and the collector then has nothing in them to scan. The program takes on work in exchange: the collector no longer frees single nodes, so unused slots have to be tracked by hand, and an index into the wrong slice compiles without complaint. `sync.Pool` recycles short-lived buffers, which lowers the allocation rate and so the number of collections, though the runtime may drop pooled items at any collection. It is the right fix when such buffers make up most of the garbage. For the idle 1 GiB cache, it leaves the work in each cycle unchanged.

The runtime's own settings likewise change how often a cycle runs and leave its size alone. Doubling `GOGC` lets the heap grow about twice as far between collections, which roughly halves their frequency @go-gc-guide. Pointer-free data still counts toward the live heap that sets this pace, so a large index-based table makes collections less frequent as well as cheaper. `GOMEMLIMIT` works in the other direction, running the collector more often as total memory approaches the limit. To keep a program from doing nothing but collecting, the runtime holds the collector to roughly 50% of CPU time, so sustained allocation can push memory past what is only a soft limit @go-gc-guide.

Knowing how caches, page tables, coherence fabric, OS queues, and compilers treat a single load is still only diagnosis. Turning those mechanisms into faster code means budgeting lines, records, and allocations before editing a loop, then timing each stage against what the arithmetic predicted. That playbook begins in @sec-play-budgets.
