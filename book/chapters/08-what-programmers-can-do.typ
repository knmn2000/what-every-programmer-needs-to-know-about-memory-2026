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
