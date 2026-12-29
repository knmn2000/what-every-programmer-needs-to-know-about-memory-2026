#import "../template.typ": (
  ink, heading-blue, rule-black, rule-muted,
  mp-pastel-blue, mp-pastel-tan, mp-harrow, mp-varrow,
)

= What Programmers Can Do

== Working-set budgeting and streaming stores

A _tile_ is a short slice of an array processed before moving on. A tile of 768 doubles takes 6~KiB, so charging two input tiles and one output tile in full comes to 18~KiB in the 32~KiB L1 data cache. Each array still looks small at 3,072 doubles (24~KiB), yet three of them ask for 72~KiB.

To find out what has to fit, follow one line of the output. Start at the store that brings it into L1 and count the distinct lines the CPU touches before it reads that line again. Count a line once even if the loop uses it a hundred times. Include lines the loop reads once on the way past, since they also occupy space when the cache has to choose a line to evict.

On the CPU in this paper a line holds 64~bytes, enough for eight doubles. With the arrays aligned on line boundaries, charging all three 768-double tiles in full gives a first bound of

$ 3 times 768 / 8 = 288 "lines out of" 512. $

That uses 56 percent of L1 and leaves 224 lines for the stack, other data, and a second hardware thread on the core. Leaving a third to a half of the cache free is a useful first trial, though nine lines will still compete for eight places if they all map to the same set.

To check the estimate, time the job at 768, 1,536 and 3,072 doubles per tile and count L1 fills per element. When the largest size loses, test sizes between the last winner and the first loser.

=== Moving the second pass closer

A recorder copies a batch of samples, then clips each copy to its own upper limit. When the batch is much larger than L3, the first sample has already gone out to DRAM by the time clipping reaches it. Processing the batch one tile at a time keeps the copy in L1 without changing when the recorder delivers the batch.

#block(breakable: false)[
```c
#include <stddef.h>
#include <string.h>

void record(double *restrict out,
            const double *restrict in,
            const double *restrict limit,
            size_t n)
{
    while (n) {
        size_t m = n < 768 ? n : 768;
        memcpy(out, in, m * sizeof *out);
        for (size_t i = 0; i < m; ++i)
            if (out[i] > limit[i])
                out[i] = limit[i];
        out += m;
        in += m;
        limit += m;
        n -= m;
    }
}
```
]

The `restrict` qualifiers state that the three arrays do not overlap. Between the store and the reread the loop touches 192 lines: 96 of output plus 96 split between unread input and already-used limits. The budget of 288 also charges for input already copied and limits not yet read, leaving room for clipping to hit in L1 without refills.

A library routine that expects a full buffer might force two passes, but for clipping we can combine them: store `in[i] > limit[i] ? limit[i] : in[i]` directly in `out[i]`, so the CPU never loads the sample back.

When the routine needs more space, repeat the count for L2 or L3. Two hardware threads on one core share the 2~MiB L2 as well as L1, and two cores working on separate batches share the 32~MiB L3, so equal loads start around 1~MiB of L2 per thread and 16~MiB of L3 per core before allowing for other uses. Because neither cache reserves a share, the sizing test has to run alongside the other workers.

=== When the copy is the last operation

The recorder has 256~MiB of clipped samples to append to an archive in memory. No thread will read the archive until much later.

As with the copy in Section~3, ordinary stores to cold buffers cost three transfers per line (source read, destination ownership read, and dirty writeback), while streaming, or _non-temporal_, stores collect consecutive writes into a full line and send it to memory in two transfers. Streaming also keeps the archive from displacing useful data, such as the recorder's limits, from the caches. For 256~MiB at 60~GB/s of combined read and write bandwidth, ordinary stores take at least 13.4~ms against 8.95~ms with streaming stores.

In C, make one `memcpy` call for the whole append. The library sees the length and alignment and may choose streaming stores for a large copy, whereas splitting it into 6~KiB calls hides the total length.

To tell which case applies, compare the bytes read from DRAM with the bytes copied. The extra ownership read doubles the read count. Fault in both buffers before timing so the cost of clearing fresh pages stays out of the comparison.

C11 has no portable way to request a streaming store. In a machine-specific copy routine, write complete aligned lines in succession and use ordinary stores for the two partial ends. If the machine allows later stores to pass streaming stores, issue the required store fence before publishing the result to another thread.

Using streaming stores inside `record` would defeat tiling: bypassing all caches forces clipping to fetch each output line back from DRAM almost as soon as it is written, and if the destination is already writable in L1 there is no ownership read to save. Only measuring the copy together with its first reader settles the choice.

== Struct packing and array layout

Tiling limits what a loop touches between uses; layout decides how much of each fetched line it uses. The fields of `struct quote` add up to 23~bytes, yet a scan of a million quotes reads 40~MB. Where did the extra 17~MB come from?

#block(breakable: false)[
```c
#include <stdbool.h>
#include <stdint.h>

struct quote {
    bool live;
    uint64_t time;
    uint16_t venue;
    double price;
    uint32_t key;
};
```
]

Here a `bool` takes one byte. The other fields each require alignment to their size. After `live` the compiler skips seven bytes to start `time` at offset 8. The two bytes of `venue` end at offset 17, so the compiler skips another six to start `price` at 24. The last field ends at 35. Four more bytes put the next quote on an eight-byte boundary.

Ordering the fields by decreasing alignment leaves one byte of trailing padding and no interior holes. A compile-time check catches a later change that makes the record grow.

#block(breakable: false)[
```c
struct compact {
    uint64_t time;
    double price;
    uint32_t key;
    uint16_t venue;
    bool live;
};
_Static_assert(sizeof(struct compact) == 24,
               "check quote layout");
```
]

In `compact` the fields start at offsets 0, 8, 16, 20 and 22. Only the last byte goes unused. Eight consecutive quotes used to take five lines and now take three. A full scan starting on a line boundary drops from 625,000 lines to 375,000, a saving of 40 percent with the same loop.

On another machine, check `sizeof` and use `offsetof` from `<stddef.h>` to find padding. Because reordering changes what a positional initializer means, initialize fields by name, and leave the layout alone when another program expects fixed offsets in a file or in shared memory.

=== Splitting hot and cold fields

Consider a richer order record of 128~bytes aligned to a cache line: an eight-byte price, a 56-byte name, a four-byte key, four bytes of flags, and 56~bytes of audit data. A loop that reads the price, key and flags uses 16~bytes, yet the key starts on the second line.

Four records cost eight line fills on a cold scan. Moving the fields the loop uses every time, the _hot_ fields, into their own array brings the count down to one. The less frequently used, or _cold_, fields keep the same index in a second array.

#block(breakable: false)[
```c
struct hot {
    double price;
    uint32_t key, flags;
};

struct cold {
    char name[56];
    unsigned char audit[56];
};
```
]

For a million records the scan drops from 128~MB of DRAM reads to 16~MB. Had the three hot fields already sat together at the front of the old record, the CPU would have fetched only the first line and splitting would save a factor of four, whereas counting `sizeof` alone predicts eight in both cases.

Because 112~bytes does not divide a 64-byte line, some cold records start 48~bytes into a line and span three lines. If one order in a thousand needs inspection, that adds at most 3,000 line reads on top of the 250,000 hot-array lines; if every order is inspected, the two arrays together read 2,000,000 lines, the same as before.

Sorting the hot array alone would attach orders to the wrong names. To keep the two together through a sort, each hot record could hold a pointer to its cold record. That costs eight bytes on a 64-bit machine. A `uint32_t` index into a common array costs four and remains valid if the whole array moves. Reserving one value for a missing record leaves 4,294,967,295 usable indices.

Check the size again before adding the link. Placing either a pointer or a four-byte index inside `struct hot` rounds it to 24~bytes, raising the scan from 16~MB to 24~MB because four bytes of padding consume the saving on the index. A separate array of links fits sixteen indices to a line against eight pointers, provided the sort permutes that link array alongside the hot records.

=== Reading one field at a time

A loop that finds the leftmost of a million particles needs only the $x$ coordinate. The left declaration below keeps the coordinates and mass of one particle together in an _array of structures_ (AoS). The right groups all the values of each field in a _structure of arrays_ (SoA).

#block(breakable: false)[
  #grid(
    columns: (1fr, 1fr),
    [
```c
#define N 1048576
struct point {
    double x;
    double y;
    double z;
    double mass;
};
struct point p[N];
```
    ],
    [
```c
#define N 1048576
struct cloud {
    double x[N];
    double y[N];
    double z[N];
    double mass[N];
};
struct cloud q;
```
    ],
  )
]

#figure(
  align(center)[
    #box(width: 240pt, height: 85pt)[
      #set text(size: 8.4pt, fill: ink)
      #set par(justify: false, leading: 0.35em)
      #let label(x, y, width, body) = place(top + left, dx: x, dy: y, box(width: width, align(center)[#body]))
      #mp-harrow(4pt, 11pt, 236pt, stroke-w: 0.6pt)
      #label(77pt, 0pt, 86pt, [One 64-byte line])
      #for (y, title, useful) in ((25pt, [AoS], [16 useful bytes]), (64pt, [SoA], [64 useful bytes])) {
        place(top + left, dx: 4pt, dy: y - 10pt, title)
        place(top + left, dx: 160pt, dy: y - 10pt, box(width: 76pt, align(right)[#useful]))
        for i in range(8) {
          let x = 4pt + i * 29pt
          let hot = y == 64pt or calc.rem(i, 4) == 0
          let name = if y == 64pt { $x_#i$ } else {
            let j = calc.floor(i / 4)
            ($x_#j$, $y_#j$, $z_#j$, $m_#j$).at(calc.rem(i, 4))
          }
          place(top + left, dx: x, dy: y, rect(
            width: 29pt, height: 18pt, inset: 0pt,
            stroke: 0.5pt + rule-black, fill: if hot { mp-pastel-blue } else { white },
            align(center + horizon)[#text(size: 9pt)[#name]],
          ))
        }
        if y == 25pt {
          place(top + left, dx: 120pt, dy: y, line(end: (0pt, 18pt), stroke: 1.1pt + rule-black))
        }
      }
    ]
  ],
  kind: image,
  caption: [Shading marks the bytes read by a scan of $x$. Each box holds one double and $m$ denotes mass.],
) <fig-particle-lines>

In Figure~8.1, `p[i].x` advances 32~bytes at a time so each AoS line supplies two coordinates, while `q.x[i]` steps by eight bytes and each SoA line supplies eight. For the $2^20$ particles above, AoS brings in 32~MiB and SoA brings in 8~MiB; reading $y$ as well doubles the SoA traffic while leaving AoS unchanged.

A vector instruction applies one operation to several values at once, a form of parallelism called _single instruction, multiple data_ (SIMD). A SIMD load of four consecutive doubles from `q.x` gives four values ready for comparison. The same load from `p` gives all four fields of one particle. A compiler that uses SIMD for the AoS scan has to pick out the coordinates it wants.

For a random lookup that uses all four fields, the choice reverses. One aligned AoS line supplies the particle. With SoA, its four fields occupy four lines on four different pages. A miss in the TLB for one field does nothing to translate the other three.

If the program alternates between scans and whole-particle lookups, group eight particles at a time: eight $x$ values fill the first line, eight $y$ values the second, and the whole group fits in a 256-byte aligned block. A scan of $x$ still fills complete lines for SIMD loads, while a lookup touches four lines that stay on one page.

== Replacing pointer chasing with contiguous~containers

An array of 64-bit keys uses every byte it fetches. Add a pointer to each key and a list laid out in traversal order needs twice the space. Separate heap allocations also cost space for the allocator's records and for rounding up each request. Once the nodes lie on unrelated lines, each fetch supplies one key, and the address of the next fetch arrives with it.

In Section~1, chasing $2^20$ linked nodes at 75~ns each took 78.6~ms against 1.12~ms for streaming the same 64~MiB sequentially at 60~GB/s. Packing those $2^20$ eight-byte keys into a flat array cuts the transfer to 8~MiB, or 0.14~ms at that rate.

=== Keeping the live entries together

A common reason to choose a list is that removing an element from the middle of an array shifts everything after it. Removing the first of a million keys moves nearly 8~MB. If the order has no meaning, the last key makes a suitable replacement for the one removed.

#block(breakable: false)[
```c
size_t erase(uint64_t *a, size_t n, size_t i)
{
    if (i >= n)
        return n;
    --n;
    a[i] = a[n];
    return n;
}
```
]

Assign the result back to `n`. A loop removing expired entries must inspect slot `i` again after a removal or it will skip the key moved there, and any index mapping keys to slots must drop the removed key and update the moved one.

A dynamic array keeps spare capacity at the end for the next insertion, and reserving the known count up front avoids copying the array as it grows. A list still has an advantage when an insertion must preserve the addresses of all other entries, or when the program often splices whole runs together.

For a set built once and searched often, sort the array. Binary search takes at most 20 comparisons for a million keys. There are no pointers to follow, but the result of each comparison determines which half to read next. The first two probes are about 2~MB apart. Only near the end of the search do successive probes begin to share a line.

=== Following a collision

A hash table uses a function of the key to choose a starting slot. In a _chained_ table the slot holds a pointer to a list of entries that chose it. Finding the third entry in a cold chain takes a read of the bucket and three more reads if the nodes occupy separate lines.

With _open addressing_ the entries live in the table itself. The simplest search, _linear probing_, tries consecutive slots until it finds the key or an empty slot. Away from the wrap at the end, three consecutive eight-byte keys occupy at most two lines. The search starts at the key's home slot `i < cap` in a table of `cap` slots, using a separate byte per slot for its state.

#block(breakable: false)[
```c
enum { empty, full, deleted };

bool contains(const uint64_t *keys,
              const uint8_t *state,
              size_t cap, size_t i,
              uint64_t key)
{
    for (size_t left = cap; left; --left) {
        if (state[i] == empty)
            return false;
        if (state[i] == full && keys[i] == key)
            return true;
        if (++i == cap)
            i = 0;
    }
    return false;
}
```
]

The state bytes add another read, and in the loop above each full slot still costs a key comparison. In the variation used by Swiss tables, a full slot's byte holds seven bits of its key's hash, so one SIMD comparison checks an aligned group of 16~bytes (four groups per line) and rejects roughly 127 wrong keys in 128 unread. On a miss the search often reads no keys at all.

Marking a removed slot empty would hide keys that probed past it, so deletion leaves a _tombstone_ marker that keeps the search moving and makes the `left` bound necessary when tombstones fill the table. Tombstones lengthen failed lookups: at a _load factor_ of one half live keys and one quarter tombstones, only one slot in four stops a miss. Rebuilding at the same size clears the tombstones, while growing the table breaks up long runs of live keys; either operation moves entries, so pointers to slots must be discarded.

=== More keys per tree node

For an ordered set with frequent insertions, a nearly complete red-black tree of a million keys puts the deepest keys 20 nodes away, counting the root. If the tree is cold, one comparison at each node tells the CPU which child pointer to follow next, forcing it to wait for each node in turn.

A B-tree node with 15 sorted keys divides the search into 16 ranges. The keys occupy 120~bytes. Sixteen child pointers take 128~bytes and eight bytes remain for the count and other bookkeeping in a 256-byte node. Searching the node takes several comparisons, all at addresses known as soon as the node address arrives.

With $h$ full levels the tree holds $16^h - 1$ keys. For a million keys the minimum height is

$ h = ceil(log_16 (10^6 + 1)) = 5. $

That cuts a search to the bottom from 20 successive node waits (1,500~ns at 75~ns per DRAM miss) to five (375~ns). Because a line-aligned node spans four lines, pulling in all four lines per node moves as much total data as 20 separate single-line nodes, though hot upper levels in L3 confine DRAM waits to the lower levels. Partly full nodes may add a level or two.

#figure(
  {
    set text(size: 8.3pt)
    set par(justify: false, leading: 0.35em)
    table(
      columns: (1.55fr, 0.81fr, 0.85fr, 1.54fr),
      align: (left, right, right, left),
      inset: (x: 3.2pt, y: 3.1pt),
      table.header([*Layout*], [*Extra bytes*], [*Links*], [*Best fit*]),
      [Linked list], [8], [999,999], [Splicing runs],
      [Red-black tree], [32], [19], [Ordered updates with fixed nodes],
      [Chained hash table], [16], [$r$], [Fixed nodes by key],
      [Open-addressed hash table], [4], [0], [Exact matches],
      [B-tree], [9.9], [4], [Range searches with updates],
      [Flat array], [0], [0], [Scans or sorted lookups],
    )
  },
  kind: table,
  caption: [Extra bytes per eight-byte key and links followed in one lookup among a million keys.],
) <tab-container-layout>

Table~8.1 counts links after the head, root or array address is known, using the last list entry, a bottom-level tree entry and position $r >= 1$ in a chain, without counting heap overhead or array probes. The red-black node holds three pointers, a color byte and padding; the chained table averages one bucket per key; at three quarters full the open table spends $9 \/ 0.75 = 12$ bytes per live key; and the uniform 256-byte B-tree holds 69,905 nodes across five levels, where unused child pointers in the 65,536 leaves account for 8.4 of the 9.9 extra bytes (dropping child pointers from leaves cuts the overhead to 1.5~bytes).

=== Inline storage and arenas

A string of seven single-byte characters plus its terminator fits in the eight bytes a pointer would occupy, saving an allocation and a dependent read when a tag or length distinguishes inline values from heap pointers. Widening inline storage to 32~bytes adds 24~bytes to every record, including empty ones, so it pays only when enough strings avoid the heap to offset the larger scans.

When related nodes have to keep their addresses, allocate them in order out of one array. An _arena_ for the edges of a graph needs only a count of the slots already handed out and a limit.

#block(breakable: false)[
```c
struct edge {
    uint32_t to, weight;
};

struct edge *reserve_edge(struct edge *base,
                          size_t *used,
                          size_t capacity)
{
    if (*used >= capacity)
        return NULL;
    return &base[(*used)++];
}
```
]

Eight consecutive edges fit in a line if the array starts on a line boundary. Building all the edges of one vertex together lets a traversal read them in order. Interleaving the edges of unrelated vertices loses that advantage although allocation costs the same.

After the last traversal, resetting `used` to zero reclaims the whole array for another graph without visiting individual edges. Because any surviving pointer would then refer to a reused slot, edges with longer lifetimes belong in a separate arena.

== Loop order, cache blocking, and prefetching

A flat array removes pointer chasing, yet a loop over it can still waste seven eighths of every fetched line. A 2,048-by-2,048 matrix of doubles occupies 32~MiB, exceeding L2, while each 16~KiB row fills half of L1.

C stores each row in consecutive locations, in _row-major order_. With `i` fixed and `j` increasing, `a[i][j]` uses all eight doubles on a line before fetching the next one. Starting cold on a line boundary, a pass fills 256 lines per row, or 524,288 lines in L1.

With `a[j][i]` the loop walks down a column at a stride of 256 lines, sending all 2,048 loads to the same one of the 64 L1 sets. Before the loop returns for the second double in the first line, 2,047 other lines compete for its place, turning the pass under ordinary replacement into 4,194,304 L1 fills, eight times as many. L2 cannot help, because all 2,048 lines share page-offset bits 6 through 11 and compete for 512 places there. L3 may still hold them, so counting every fill as a DRAM read would overstate the cost.

On 4~KiB pages a column also needs 2,048 translations against four for an aligned row, overflowing the 64-entry first-level TLB and filling the 2,048-entry second-level TLB on its own. Larger pages ease translation pressure while leaving the L1 and L2 conflicts intact.

=== Interchanging two loops

In the product of two matrices, each entry of the result uses a row of `a` and a column of `b`. The first routine below computes all the products for one entry before starting the next. The second adds the first product to every entry of a row before going back to add the second.

#block(breakable: false)[
```c
enum { n = 2048 };
typedef double row[n];

void columns(row *restrict a, row *restrict b,
             row *restrict c)
{
    for (size_t i = 0; i < n; ++i)
        for (size_t j = 0; j < n; ++j)
            for (size_t k = 0; k < n; ++k)
                c[i][j] += a[i][k] * b[k][j];
}

void rows(row *restrict a, row *restrict b,
          row *restrict c)
{
    for (size_t i = 0; i < n; ++i)
        for (size_t k = 0; k < n; ++k)
            for (size_t j = 0; j < n; ++j)
                c[i][j] += a[i][k] * b[k][j];
}
```
]

The inner loop of `rows` holds `a[i][k]` fixed while `b[k][j]` and `c[i][j]` advance by one double, letting a SIMD operation update adjacent columns while keeping each sum's products in `k` order. Over all 2,048 rows, the column walk in `columns` drives 512~GiB of L1 fills from `b`, whereas `rows` drops that to 64~GiB.

Both routines add to the old contents of `c`, so start `c` at zero for an ordinary product and keep it separate from both inputs; if `c` overlapped `b`, either loop would overwrite values it still had to read.

There is a cost to the interchange: where `columns` needs one running sum at a time, `rows` keeps 2,048 of them, so the row of sums and one row of `b` together fill all of L1 and every new row of `b` threatens to displace part of the result.

=== Keeping a square of sums in L1

We need only a short stretch of each row at a time. In Figure~8.2 a square of $A$ supplies part of each input row and a square of $B$ supplies the corresponding parts of the columns. After multiplying the two squares we move right in $A$ and down in $B$, adding the next set of products to the same square of $C$. This is _cache blocking_, also called _tiling_.

#figure(
  align(center)[
    #box(width: 240pt, height: 101pt)[
      #set text(size: 8.3pt, fill: ink)
      #set par(justify: false, leading: 0.35em)
      #let label(x, y, w, body) = place(top + left, dx: x, dy: y, box(width: w, align(center)[#body]))
      #let cell(x, y, w, h, color, pen) = place(top + left, dx: x, dy: y, rect(
        width: w, height: h, fill: color, stroke: pen,
      ))
      #for (x, name, col, row) in ((3pt, $A$, 1, 2), (89pt, $B$, 3, 1), (175pt, $C$, 3, 2)) {
        label(x, 0pt, 60pt, name)
        if x == 3pt { cell(x, 36pt, 60pt, 12pt, rgb("#e8eefc"), none) }
        if x == 89pt { cell(x + 36pt, 12pt, 12pt, 60pt, rgb("#e8eefc"), none) }
        for i in range(1, 5) {
          place(top + left, dx: x + i * 12pt, dy: 12pt, line(end: (0pt, 60pt), stroke: 0.35pt + rule-muted))
          place(top + left, dx: x, dy: 12pt + i * 12pt, line(end: (60pt, 0pt), stroke: 0.35pt + rule-muted))
        }
        cell(x, 12pt, 60pt, 60pt, none, 0.6pt + rule-black)
        cell(x + col * 12pt, 12pt + row * 12pt, 12pt, 12pt,
          if x == 175pt { mp-pastel-tan } else { mp-pastel-blue }, 0.7pt + rule-black)
      }
      #mp-harrow(22pt, 42pt, 58pt, both: false, stroke-w: 0.85pt, col: heading-blue)
      #mp-varrow(131pt, 31pt, 67pt, both: false, stroke-w: 0.85pt, col: heading-blue)
      #label(63pt, 37pt, 26pt, $times$)
      #mp-harrow(154pt, 42pt, 170pt, both: false)
      #label(0pt, 78pt, 66pt, [Move right])
      #label(86pt, 78pt, 66pt, [Move down])
      #label(168pt, 78pt, 72pt, [Keep in L1])
      #label(3pt, 91pt, 232pt, [Each shaded square holds 32 $times$ 32 doubles.])
    ]
  ],
  kind: image,
  caption: [Successive pairs of input tiles add to one output tile. Only five tiles per side are shown.],
) <fig-three-tiles>

Distributing the tiles evenly over the sets lets us use six of the eight ways (75 percent of L1, tighter than our earlier one-third margin), giving three square tiles of side $t$ that satisfy

$ 3 times t^2 times 8 "bytes" <= 24 "KiB", quad t <= 32. $

At $t = 32$ each tile needs 128 lines and the three together leave 8~KiB free. Yet for the 2,048-column matrix, the 256-line stride sends all 32 rows of four lines each to the same four sets, demanding 32 ways per set for one tile.

Adding four unused lines to the end of every matrix row changes the stride to 260 lines. Each row now starts four sets farther along. After 16 rows we have used every set once. After 32 rows each set holds two lines of the tile, or six lines for all three tiles together.

Allocate all three padded matrices aligned to 64~bytes, for instance with `aligned_alloc`, paying 512~KiB of padding per matrix; for dimensions not divisible by 32, stop each inner loop at the matrix bound. Below, the outer loops step over output tiles `(r, s)` and advance `u` along the arrows in Figure~8.2 while the inner loops multiply one pair of tiles.

#block(breakable: false)[
```c
enum { tile = 32 };
typedef double padded[n + tile];

void blocked(padded *restrict a,
             padded *restrict b,
             padded *restrict c)
{
    const size_t t = tile;
    for (size_t r = 0; r < n; r += t)
      for (size_t s = 0; s < n; s += t)
        for (size_t u = 0; u < n; u += t)
          for (size_t i = r; i < r + t; ++i)
            for (size_t k = u; k < u + t; ++k) {
              double x = a[i][k];
              for (size_t j = s; j < s + t; ++j)
                c[i][j] += x * b[k][j];
            }
}
```
]

In `rows`, computing one output row reads the whole of $B$, costing 2,048 passes over 32~MiB, or 64~GiB, with no reuse between rows. In `blocked` one tile of $B$ supplies 32 output rows before we drop it, cutting the fills to

$ "2,048" / 32 times 32 "MiB" = 2 "GiB." $

This factor of 32 applies to reads of $B$ at any cache boundary where `rows` lost reuse, and to DRAM only if L3 also lost that reuse. Between two uses of a line of $A$, the loop reads those 32 rows of $A$ and a 32-column strip of $B$, 512~KiB each, which fits in L2 only if no other thread needs the other half.

=== How far ahead to prefetch

The hardware prefetcher already tracks the consecutive inner loop in `blocked`, so software hints there add work without helping. A graph traversal poses a different problem: when `idx` holds destination vertex indices copied from the `to` fields of our edge arena, the hardware prefetcher follows `idx` but misses the scattered loads in `a`, although the program knows those addresses as soon as it reads `idx`.

Section~3 showed that a 300-cycle DRAM load at 12 cycles of independent work per edge needs up to $300 \/ 12 = 25$ edges of lead, while the core's 500-operation window already overlaps nearby loads on its own. Software hints help only past that window, and the core's one or two dozen L1 miss slots make 25 the upper end of a trial rather than a guarantee. In the loop below, `hint` stands for the target machine's prefetch operation, since standard C defines none.

#block(breakable: false)[
```c
void hint(const double *address);

double gather(const double *a,
              const uint32_t *idx,
              size_t count, size_t d)
{
    double sum = 0;
    for (size_t i = 0; i < count; ++i) {
        if (d < count - i)
            hint(&a[idx[i + d]]);
        sum += a[idx[i]];
    }
    return sum;
}
```
]

The test keeps the lookahead inside `idx` near the end of the batch, and every index must name a valid element of `a`. A linked list gives no such lookahead, because following 25 links incurs the very waits we meant to hide.

At one new line per edge, a lead of 25 puts 1,600~bytes in flight or waiting: starting too late leaves the load stalled, exceeding the miss slots stalls on slot exhaustion, and starting too early lets the cache evict the line before use. Measuring elapsed time and DRAM traffic with hints removed tests whether fewer misses at the load instruction actually saved memory work.

If the caller builds a fresh index array for every vertex, allocating and freeing the array may cost more than reading it. How much traffic do the heap allocator and, in a managed language, the garbage collector add for each batch?

== Heap allocators and garbage-collection traffic

For $2^20$ vertices with 16 outgoing edges apiece, building a fresh array for every vertex costs 1,048,576 calls to `malloc` and as many to `free`. Each call requests 16 four-byte indices, totaling 64~MiB, yet `gather` finishes with each array before the next vertex starts. Only 64~bytes of indices need to stay live at once.

A free list often hands back the same address a million times, so little of that 64~MiB reaches DRAM, yet the CPU still pops and pushes a block on every vertex. Keeping one buffer across calls removes that overhead.

Each worker holds a pointer to its scratch space and its capacity in `struct idx_buf`, stored separately from the edge array. Because `prepare` overwrites every needed entry, growing the buffer requires no copy of older indices. Start each worker with #box[`struct idx_buf b = {0};`] outside its loop, call #box[`gather(a, b.idx, count, d)`] after `prepare` succeeds (reading only the first `count` entries even if `b.cap` is larger), and call `free(b.idx)` on exit. On overflow or allocation failure, `b` retains its prior storage.

#block(breakable: false)[
```c
#include <stdlib.h>

struct idx_buf {
    uint32_t *idx;
    size_t cap;
};

bool prepare(struct idx_buf *restrict b,
             const struct edge *restrict e,
             size_t count)
{
    if (count > b->cap) {
        if (count > SIZE_MAX / sizeof *b->idx)
            return false;
        uint32_t *v = malloc(count * sizeof *v);
        if (!v)
            return false;
        free(b->idx);
        b->idx = v;
        b->cap = count;
    }
    for (size_t i = 0; i < count; ++i)
        b->idx[i] = e[i].to;
    return true;
}
```
]

For a regular graph that leaves one allocation and one free per worker, though the loop still writes 64~MiB of indices and reads them back, mostly in L1. Lookahead alone does not require that copy, since `hint(&a[e[i + d].to])` prefetches directly from the edge array; copying into `idx` pays when indices are filtered, reused across passes, or passed to a routine expecting a packed array.

On irregular graphs, `prepare` reallocates whenever a vertex has more neighbors than the previous maximum, so visiting degrees 1, 2, 3, and upward allocates on every step. Rounding capacity up to a power of two caps growth at 21 allocations for a million neighbors, and reserving a known maximum avoids growth altogether. When one outlier vertex has a million neighbors, a temporary 4~MB allocation for that vertex leaves the ordinary per-worker buffers small.

=== Where a freed block goes

Suppose one thread builds batches while another consumes them. The producer needs fresh buffers before the consumer frees earlier ones; if each thread hoarded every block it freed, the consumer would pile up memory while the producer ran dry.

Modern allocators use three tiers to move those blocks back without a global lock on every call. Most small requests hit a private cache rounded up to a _size class_ (a 12-byte request takes a 16-byte slot), so any freed slot of that class fits the next request. Keeping one cache per CPU instead of per thread caps total cached memory when thousands of threads share a few cores.

A central pool drains full private caches and refills empty ones in batches. When the consumer returns 32 blocks at once and the producer fetches 32, both share two visits to the central pool over 32 buffers.

When the central pool runs low, the backend requests runs of pages from the operating system and carves them into slots. An 8~KiB run holds sixteen 512-byte slots; one long-lived object in that run leaves fifteen slots reusable yet prevents returning the run to the kernel. Separating temporary batches from long-lived graph storage lets whole runs empty together.

Free-list placement also shapes locality. After hours of churn, one long free list per size class scatters consecutive allocations across unrelated pages, whereas a short free list per page keeps nearby allocations on the same page until it fills.

Promptly returning empty runs shrinks resident memory, yet giving back 8~KiB inside a 2~MiB huge page can split it into ordinary pages. Packing new allocations into partly filled huge pages first lets other huge pages empty whole.

On Linux, preloading another allocator's shared library tests these choices in a dynamically linked program without recompiling. Evaluate resident size alongside total traversal time, because allocator layout affects TLB and cache misses long after `malloc` returns.

=== What the collector reads

In a managed language, allocating a short array often advances a bump pointer and zeros the new bytes. To estimate the full cost of a tracing garbage collector (GC), separate the work per collection from how often collections run.

Starting from stacks and globals, a tracing GC follows references to find live objects, so each full cycle costs a fixed overhead plus work proportional to live reachable bytes and pointer density. In Go, the GC skips an array of integer indices completely, whereas an array of pointers forces a scan of every slot and lets a stale pointer in an unused entry keep its target alive.

Temporary arrays that die before the GC runs still drive how soon the next cycle starts. At four traversals per second, allocating 64~MiB of temporary indices per pass creates #box[256~MiB/s] of churn (excluding headers), triggering roughly four full traces per second under a 64~MiB growth allowance. If the graph stores 16 eight-byte pointers per vertex, each trace scans 128~MiB of pointer fields, or #box[512~MiB/s] of GC read traffic at four traces per second; storing the same edges as integer indices lets a pointer-aware GC skip the edge array almost completely.

Reusing the index buffer removes that churn. A small fixed-size array often stays on the stack when the compiler proves no reference escapes the function, avoiding even the first heap allocation.

A _generational_ GC scans young objects frequently and compacts survivors into older generations visited less often, trading copying and pointer updates for tighter locality. To avoid copying large arrays, some runtimes place them on a separate heap reclaimed only during full collections, so short-lived large arrays trigger full sweeps unless borrowed from a pool. Pooled buffers still count against the live heap because the pool keeps them reachable.

== Huge pages, memory hints, and choosing an I/O path

Suppose `gather` reads scattered doubles from a 20~MiB array. The array fits inside the 32~MiB L3 cache, yet spans more than twice as many ordinary pages as the 2,048-entry second-level TLB holds, so a load hitting in L3 still stalls whenever its translation misses.

For an array aligned to 2~MiB, the two page counts are

$ (20 "MiB") / (4 "KiB") = "5,120", quad (20 "MiB") / (2 "MiB") = 10. $

Processors usually provide fewer first-level TLB entries for huge pages. Even with 32 entries, huge-page reach is 64~MiB against 256~KiB for the 64 ordinary entries in Section~4, so all ten translations fit with 22 entries free.

A sequential pass consumes 512 doubles before crossing a 4~KiB boundary, whereas scattered indices across 20~MiB cross one on almost every load. The 5,120 page-table entries take 40~KiB and fit in L2, so each TLB miss adds roughly 15 cycles of page-walk latency onto a 45 to 80 cycle L3 hit, though huge pages still fetch the same cache line on a data miss. When all indices stay inside an aligned 128~KiB region, 32 ordinary translations cover the set and huge pages add nothing.

Sparse heaps also pay a memory penalty. Touching 128~KiB inside each of ten separate 2~MiB regions uses 1.25~MiB of data yet commits 20~MiB under huge pages, wasting 18.75~MiB for little gain because those ten stretches need 320 ordinary translations whether packed or scattered, well inside the second-level TLB.

=== Paying for pages before the first request

For a large, dense array, Linux lets a program mark an aligned range for transparent huge pages. At Section~6's 2~µs per ordinary fault, 5,120 small-page faults take roughly 10~ms on the first write; ten huge-page faults take about 370~µs (35~µs of zeroing plus fault overhead apiece) when contiguous memory is free, though fragmented RAM can stall faults in compaction or fall back to small pages.

Servers with strict latency ceilings reserve explicit huge pages at boot and fault them during startup, trading idle RAM for steady latency. Excluding small, short-lived heap allocations from transparent huge pages avoids compaction stalls where translation savings are tiny.

Once a phase finishes, a program may keep the virtual address range of a large private scratch buffer while releasing its physical frames through a discard hint. Its contents are lost and the next write pays fresh faults; discarding only part of a huge page can also split it.

=== When a load waits for storage

When a file of doubles is mapped into memory, access hints tell the kernel what pattern to expect: sequential advice enables read-ahead, random advice suppresses it, and a will-need hint starts fetching chosen ranges ahead of use. On a cold random probe for one eight-byte double, a single 4~KiB page reads 512 times the needed data, and Section~6's default 128~KiB read-ahead fetches 16,384 times as much. Sorting a batch of independent probes by file offset lets nearby probes share a page before eviction, while storing each probe's original index restores the caller's order.

#figure(
  {
    set text(size: 8.3pt)
    set par(justify: false, leading: 0.35em)
    table(
      columns: (0.84fr, 1.17fr, 1.16fr, 1.26fr),
      align: left,
      inset: (x: 3pt, y: 3.1pt),
      table.header([*Decision*], [*Buffered I/O*], [*Mapped file*], [*Direct I/O*]),
      [Working set], [Page cache holds hot data], [Hot pages should fit], [Program sizes its buffer pool],
      [Write order], [Sync between stages], [Linux may write early], [Order requests and sync],
      [Errors], [Return value or later `fsync`], [Signal on a failed load], [Status at completion],
      [Readers], [Copy into each reader's buffer], [Eviction causes TLB shootdowns], [Queue parallel reads into slots],
      [Best fit], [File scans and appends], [Resident lookup table], [Large random workloads],
    )
  },
  kind: table,
  caption: [Buffered and mapped files use the page cache. Asynchronous direct I/O uses an application buffer pool.],
) <tab-file-access>

Buffered #box[I/O] (Table~8.2) copies bytes out of the page cache on every read, yet the program controls where reads block, which locks stay held, and where errors are handled.

Durability ordering separates the paths as well. A database that must persist a new tree node before writing a pointer to it calls `fsync` between explicit writes (direct #box[I/O] skips the page cache and still needs `fsync`). In a shared writable mapping, Section~6 noted that Linux may flush any dirty page early, so a pointer update can reach storage before the node it names.

For an active index larger than RAM, asynchronous direct #box[I/O] puts eviction in the program's own buffer pool, reusing slots without altering page tables or causing TLB shootdowns. Readers must release an old block before the slot is reused, and only a successful completion exposes the new block. Section~6 showed that saturating 900,000 random reads per second at 100~µs each needs 90 independent reads in flight (against 10,000 reads per second for a serial pointer chain). If readers already pin 90 active blocks while 90 more arrive, the pool needs at least 180 slots; fewer slots leave the drive idle waiting for buffers.

== Multicore scaling and NUMA placement

A worker returning a buffer to the pool increments a shared counter of completed reads. Every increment requires exclusive ownership of that cache line (the true sharing of Section~5), so even a relaxed atomic addition serializes across cores.

A once-per-second progress report does not need a global sum on every completion. Giving each worker its own counter removes true sharing, yet packing eight eight-byte counters into one 64-byte line reproduces the false sharing of Section~5.

The C11 declaration below puts each worker's atomic counter on its own 64-byte line; allocate an array of slots with `aligned_alloc` so its base satisfies the 64-byte alignment.

#block(breakable: false)[
```c
#include <stdatomic.h>

struct slot {
    _Alignas(64) _Atomic uint64_t done;
};
```
]

For 32 workers the array grows from 256~bytes (four lines) to 2~KiB (32 lines), so one full read per second moves at most 2~KiB/s. Under Section~5's coherence model, a reader polling after one worker's update refetches only that worker's invalidated 64-byte line (64~MB/s at a million polls per second), whereas all 32 lines miss only when every worker writes between polls, costing 32 coherence handoffs of 20 to 70~ns each, or 0.64 to 2.2~µs serially.

Plain integers suffice when the caller sums them after joining all workers; reading plain fields during updates is a data race in C11. For live reports, each worker increments a local variable and stores it periodically into its aligned atomic slot, while the reporter sums slots with relaxed atomic loads. Because each count lags and slots are sampled at different times, the total is an estimate and tells nothing about when a buffer is safe to reuse.

Cache lines span 32 to 256~bytes across machines, so 64-byte spacing still pairs writers on a 128-byte-line CPU. Reserve padding for the few hot fields written by distinct threads; padding every four-byte index to 64~bytes would multiply scan traffic sixteenfold.

A lock with many spinning threads also belongs on its own cache line, because sharing a line with protected data lets the holder's writes invalidate waiting cores and lets waiters pull the line back from the holder. When contention is rare, keeping a lock beside its data saves a line fill.

=== Publishing a result

Section~5 showed a one-shot release-acquire flag for handing off one result. A reusable single-producer, single-consumer slot needs release-acquire handoffs in both directions so the producer never overwrites a value the consumer is still reading. Before either thread starts, initialize the flag with #box[`atomic_init(&s.full, false)`].

#block(breakable: false)[
```c
struct slot_msg {
    double sum;
    atomic_bool full;
};

bool offer(struct slot_msg *s, double sum)
{
    if (atomic_load_explicit(
            &s->full, memory_order_acquire))
        return false;
    s->sum = sum;
    atomic_store_explicit(
        &s->full, true,
        memory_order_release);
    return true;
}

bool take(struct slot_msg *s, double *out)
{
    if (!atomic_load_explicit(
            &s->full, memory_order_acquire))
        return false;
    *out = s->sum;
    atomic_store_explicit(
        &s->full, false,
        memory_order_release);
    return true;
}
```
]

When `take` observes `true`, its acquire load pairs with `offer`'s release store, so the write to `sum` happens before `*out = s->sum` even though `sum` is an ordinary double. When `take` finishes copying and release-stores `false`, the producer's next acquire load sees the empty slot and can safely store the next sum. Neither function marks `s` as `restrict`, because another thread modifies `s->full` through a separate pointer while the call runs.

=== Which socket supplies a page

Workers that never share a cache line still stall on bandwidth when every page lands on one NUMA node. In Section~5, scanning a 256~GiB array across two sockets dropped from at least 0.69~s to 0.30~s once each socket's threads initialized their own half under Linux's first-touch policy.

Ordinary 4~KiB pages allow alternating aligned 16~KiB matrix rows between sockets, yet a 2~MiB huge page binds 128 such rows to one placement decision. Assigning each socket contiguous strips in multiples of 128 rows on a huge-page boundary prevents cross-socket contention.

First touch acts only when Linux supplies a fresh backing frame. Reusing an old buffer on the opposite socket leaves its pages on the original node, so long-lived pools keep per-node arenas or allocate fresh buffers after work moves.

When both sockets frequently read a small immutable table, a replica on each NUMA node removes cross-link traffic; for writable summaries, combining per-thread slots within each node leaves only two totals to add across sockets. Whenever one thread already meets the latency budget, a serial loop skips both the extra storage and the reduction.

== Feeding GPUs and accelerators efficiently

Suppose the recorder in Section~8.1 scales each sample by a constant before clipping it to a common upper limit, with both constants held in registers. Launching one GPU kernel per operation sends every intermediate product through HBM although nothing else reads it.

For 64 million four-byte samples on the reference GPU (Section~7), each array occupies 256~MB, far larger than its 48~MiB L2. If all products spill to HBM before clipping starts, scaling reads and writes 256~MB and clipping repeats both transfers, costing at least

$ (4 times 256 "MB") / (3 "TB/s") approx 341 "µs." $

#figure(
  align(center)[
    #import "../template.typ": mp-block, mp-ram
    #box(width: 240pt, height: 175pt)[
      #set text(size: 8.3pt, fill: ink)
      #set par(justify: false, leading: 0.35em)
      #let unit(x, y, w, h, tint, name, sub: none) = place(
        top + left, dx: x, dy: y,
        mp-block(w, h, tint, name, sub: sub, border: 0.55pt + rule-black),
      )
      #for (y, fused) in ((0pt, false), (89pt, true)) {
        place(top + left, dx: 4pt, dy: y, if fused { [One kernel] } else { [Two kernels] })
        place(top + left, dx: 80pt, dy: y, box(width: 155pt, align(right)[
          #if fused { [8~bytes per sample] } else { [16~bytes per sample] }
        ]))
        if fused {
          unit(17pt, y + 13pt, 206pt, 26pt, mp-pastel-tan, [Scale and clip], sub: [Keep the product in a register])
        } else {
          unit(17pt, y + 13pt, 91pt, 26pt, mp-pastel-tan, [Scale])
          unit(132pt, y + 13pt, 91pt, 26pt, mp-pastel-tan, [Clip])
          unit(73pt, y + 61pt, 94pt, 18pt, mp-pastel-blue, [Temporary in HBM])
          mp-varrow(94pt, y + 42pt, y + 60pt, both: false)
          mp-varrow(146pt, y + 60pt, y + 42pt, both: false)
        }
        unit(3pt, y + 61pt, 63pt, 18pt, mp-ram, [HBM input])
        unit(174pt, y + 61pt, 63pt, 18pt, mp-ram, [HBM output])
        mp-varrow(35pt, y + 60pt, y + 42pt, both: false)
        mp-varrow(205pt, y + 42pt, y + 60pt, both: false)
      }
    ]
  ],
  kind: image,
  caption: [Each arrow transfers four bytes per sample. Fusion removes the two middle transfers.],
) <fig-fused-clip>

In Figure~8.3 each thread clips its own product while it sits in a register. This _kernel fusion_ halves HBM traffic to 512~MB and lowers the time bound to 171~µs because no other thread depends on that product.

When the clip limit equals the mean of all products, scaling must finish before clipping begins. Recomputing the products during the second pass reads the input twice and writes one output, or 12~bytes per sample (256~µs at 3~TB/s), saving a 256~MB HBM write over storing temporaries.

Fusion also keeps registers occupied longer. If higher register count reduces resident warps per compute unit, the scheduler has less work available during an HBM miss, so check elapsed time alongside HBM bytes rather than assuming lower traffic guarantees higher speed.

=== Changing direction on chip

Section~7 showed why a matrix transpose cannot coalesce both loads and stores directly in HBM: a warp reads a 32-float row in four aligned 32-byte sectors and scatters transposed writes across 32 sectors. Staging a 32-by-32 tile through the on-chip SRAM scratchpad keeps both global transfers coalesced, and declaring `float tmp[32][33]` adds 128~bytes per tile so column reads hit all 32 SRAM banks at once rather than colliding on bank zero.

Matrix multiplication uses the same staging to multiply data reuse. Two unpadded 32-by-32 tiles of four-byte floats occupy 8~KiB of SRAM and deliver 8 operations per byte loaded from HBM; doubling the tile side to 64 doubles reuse to 16 operations per byte, yet quadruples each pair to 32~KiB. Only four such pairs fit in a 128~KiB scratchpad even before row padding or double-buffering the next pair.

=== Sharing weights across requests

Section~7 put the reference GPU's roofline ridge point at 200 operations per byte (600 trillion 16-bit matrix operations per second over 3~TB/s of HBM). How many requests must share one fetch of a weight matrix to reach that point?

Consider one generation step for a batch of $b$ requests, each producing one token through Section~7's 8,192-by-8,192 layer. Each 16-bit weight contributes one multiplication and one addition per request, yielding $2 b$ operations per two-byte weight, or $b$ operations per byte when counting weights alone; the first batch to hit the ridge has 200 requests.

Storing an approximation to each weight in eight bits, or _quantizing_ it, shrinks the matrix from 128~MiB to 64~MiB. At #box[3~TB/s] the GPU fetches twice as many weights per second, so when weights are converted on chip and arithmetic remains at the 16-bit rate, the critical batch falls to 100 requests (ignoring conversion overhead and scale factors).

Counting the 32~KiB of 16-bit inputs and outputs each request also moves raises those thresholds only slightly, to 211 requests for 16-bit weights and 106 for 8-bit weights. Beyond that point, larger batches add latency without lifting throughput past 600 trillion operations per second.

Other layers read per-request state saved from earlier tokens in a _key-value cache_. Reading $W$ bytes of shared weights and $K$ bytes of private cache per request costs $W \/ b + K$ bytes per token. With $W = 128$~MiB and $K = 1$~MiB per sequence, private state matches shared weights at $b = 128$, well before the 200-request ridge, and once $K > W \/ b$, doubling the batch cuts traffic per token by less than a quarter.

=== Overlapping transfers with computation

Moving 256~MB over the 64~GB/s PCIe link takes at least 4~ms, against 171~µs for the fused recorder's HBM traffic. Applying Section~7's two-stream pinned-DMA overlap cuts the batch interval from 4.17~ms to 4~ms, only 4 percent, because PCIe dominates; keeping results on the GPU for subsequent stages (such as the transpose) or sending fewer bytes is the only way past that wall.

Two host-side habits still matter whenever batches cross PCIe. Allocate and reuse pinned host buffers up front or in a loader worker rather than pinning a fresh buffer on the submitting thread right before each copy, which stalls submission on a synchronous CPU copy. Wait for input DMA before refilling a host buffer, and synchronize explicitly after GPU-to-CPU transfers before reading results, because an asynchronous copy call returns before the bytes arrive.

Suppose `gather` runs no faster after reusing its index buffer. Which counter confirms that memory still limits the loop, which level of the hierarchy holds the stall, and how do measurement tools trace the wait back to one source line or struct field?
