#import "../template.typ": (
  ink, heading-blue, rule-black, rule-mid, rule-muted,
  mp-pastel-tan, mp-pastel-blue, mp-block, mp-harrow, mp-varrow,
)

= GPU and Accelerator Memory

== Hiding the latency of a load

While one group of threads waits for a load, the GPU runs another group. Both groups already have their registers on the chip.

Take a loop that adds two arrays and writes the sums to a third. While a load waits, a CPU core executes later iterations out of order. A reorder buffer with room for 500 operations holds about 100 iterations of this loop.

On a GPU the programmer writes a function that adds one pair of elements. The function is called a _kernel_ and has nothing to do with the Linux kernel. Starting the kernel with a different array index for each thread gives the hardware thousands of independent iterations to choose from.

On the GPU in this paper, a group of 32 threads forms a _warp_. One instruction tells all 32 threads to add, and each thread adds the two values in its own registers.

#figure(
  align(center)[
    #box(width: 240pt, height: 83pt)[
      #set text(size: 8pt, fill: ink)
      #set par(leading: 0.34em, justify: false)
      #place(top + left, dx: 21pt, dy: 1pt, box(width: 197pt, align(center)[Warp 0 waits for HBM]))
      #mp-harrow(21pt, 14pt, 218pt, stroke-w: 0.65pt)
      #for x in (21pt, 218pt) {
        place(top + left, dx: x, dy: 10pt, line(end: (0pt, 13pt), stroke: 0.55pt + rule-black))
      }
      #for (x, n, op) in ((1, 0, [Load]), (44, 1, [Add]), (87, 2, [Add]), (130, 3, [Add]), (198, 0, [Add])) {
        let fill = if n == 0 { mp-pastel-blue } else { mp-pastel-tan }
        place(top + left, dx: x * 1pt, dy: 23pt, mp-block(40pt, 25pt, fill, [Warp #n], sub: op))
      }
      #place(top + left, dx: 172pt, dy: 28pt, box(width: 26pt, align(center)[#text(size: 13pt)[⋯]]))
      #mp-harrow(2pt, 60pt, 239pt, both: false, stroke-w: 0.7pt)
      #for (x, cycle) in ((21, 0), (64, 1), (107, 2), (150, 3), (218, 400)) {
        place(top + left, dx: x * 1pt, dy: 57pt, line(end: (0pt, 6pt), stroke: 0.5pt + rule-black))
        place(top + left, dx: x * 1pt - 20pt, dy: 68pt, box(width: 40pt, align(center)[Cycle #cycle]))
      }
    ]
  ],
  kind: image,
  placement: auto,
  caption: [One compute unit issues arithmetic from ready warps until the data for warp 0 arrives.],
) <fig-warp-issue>

A _compute unit_ on this GPU has its own arithmetic units, a small L1 cache, and room for up to 64 warps. The GPU has 100 compute units running at 1.5 GHz, and they share an L2 cache. Allow 400 cycles for a load that misses in both caches and goes to HBM.

In Figure 7.1 warp 0 issues a load in cycle 0. Its next instruction adds the missing value to one it already has, so the scheduler picks warp 1 for cycle 1. The hardware keeps track of the next instruction for each warp and leaves its registers in place. Switching warps takes no extra cycles and no work by the operating system.

=== How many warps fit?

Each compute unit has a 256~KiB register file. At 4 bytes per register, that gives the unit 65,536 registers to divide among its threads. A kernel that uses 32 registers per thread takes 1,024 per warp. All 64 warps fit, or 2,048 threads.

A thread that works on several elements at a time might start four independent loads before using any of the results. Keeping the extra values live takes registers. If the compiler assigns 64 registers per thread, only 32 warps fit. The fraction of the 64 slots in use, called _occupancy_, has fallen to one half.

To fill the 400 cycles in Figure 7.1, 64 warps must each issue six or seven instructions for every load. With 32 warps it takes twice as many.

How many loads keep HBM busy? At 1.5 GHz, 3~TB/s is 2,000 bytes per cycle. By Little's Law, a 400-cycle wait at that rate means 800,000 bytes in flight, or 8,000 per compute unit. A warp that loads 4 bytes per thread requests 128, so each unit needs about 63 loads in flight.

With 64 warps, one load apiece is enough. At half occupancy one load per warp leaves half the bandwidth unused. Four independent loads per warp bring it back if the hardware can track all 128. Once HBM is saturated, adding warps no longer raises throughput.

== The accelerator memory hierarchy and coalescing

Table 7.1 lists the places a kernel can read from. Whether the data comes from L1, L2, or HBM, each thread gets its value in a private register. To share data, the programmer groups threads into a _block_. The warps in a block run on one compute unit and share part of its SRAM scratchpad. The program decides which values to put there and when to replace them.

#figure(
  {
    set text(size: 8.5pt)
    set par(justify: false, leading: 0.4em)
    table(
      columns: (1.12fr, 1.15fr, 1.02fr, 0.78fr, 1.48fr),
      inset: (x: 4pt, y: 3.5pt),
      align: left,
      table.header(
        [*Storage*], [*Who uses it*], [*Capacity*], [*Read latency*], [*Read bandwidth*],
      ),
      [Registers], [One thread], [256~KiB per unit], [A few cycles], [Every operand of each instruction],
      [On-chip SRAM scratchpad], [One block], [128~KiB per unit], [30 cycles], [19~TB/s per GPU],
      [Shared L2 cache], [All compute units], [48~MiB], [200 cycles], [6~TB/s per GPU],
      [Stacked HBM], [All compute units], [80~GiB], [400 cycles], [3~TB/s per GPU],
      [Host RAM over PCIe], [CPU and GPU], [256~GiB], [1,500 cycles], [64~GB/s toward the GPU],
    )
  },
  kind: table,
  scope: "parent",
  placement: top,
  caption: [Working estimates for one accelerator with 100 compute units at 1.5 GHz.],
) <tab-accelerator-storage>

The scratchpad imposes a second limit on occupancy. With 128~KiB per compute unit (Table 7.1), four blocks that use 32~KiB apiece fill it. At eight warps per block, that leaves room for only 32 warps even if the registers would hold twice as many.

=== How many bytes does a warp fetch?

Lay out a 32 by 32 matrix of 4-byte values in memory one row after another, starting on a 32-byte boundary. One warp reads the first row, one value per thread. Its load instruction supplies the hardware with 32 addresses.

The GPU combines requests for words in the same aligned 32-byte piece of memory into one transaction. This is _memory coalescing_. With nothing cached, the row takes four transactions and uses every byte they fetch.

#figure(
  align(center)[
    #box(width: 240pt, height: 141pt)[
      #set text(size: 8.2pt, fill: ink)
      #set par(leading: 0.34em, justify: false)
      #let side = 88pt
      #let cell = side / 32
      #let unused = rgb("#cbd0da")
      #for (x, title, count, col) in (
        (13pt, [One row], [4 transactions], false),
        (139pt, [One column], [32 transactions], true),
      ) {
        place(top + left, dx: x, dy: 1pt, box(width: side, align(center, title)))
        place(top + left, dx: x, dy: 14pt, rect(width: side, height: side, stroke: none, fill: white))
        if col {
          place(top + left, dx: x, dy: 14pt, rect(width: 8 * cell, height: side, stroke: none, fill: unused))
        }
        place(top + left, dx: x, dy: 14pt, rect(width: if col { cell } else { side }, height: if col { side } else { cell }, fill: heading-blue, stroke: none))
        for i in range(1, 32) {
          let grid = 0.25pt + rgb("#c2c8d2")
          place(top + left, dx: x + i * cell, dy: 14pt, line(end: (0pt, side), stroke: grid))
          place(top + left, dx: x, dy: 14pt + i * cell, line(end: (side, 0pt), stroke: grid))
        }
        place(top + left, dx: x, dy: 14pt, rect(width: side, height: side, stroke: 0.45pt + rule-black))
        place(top + left, dx: x, dy: 108pt, box(width: side, align(center, count)))
      }
      #for (x, color, label) in ((5pt, heading-blue, [Requested]), (75pt, unused, [Fetched but unused]), (174pt, white, [Not fetched])) {
        place(top + left, dx: x, dy: 126pt, rect(width: 8pt, height: 8pt, fill: color, stroke: 0.4pt + rule-mid))
        place(top + left, dx: x + 12pt, dy: 127pt, label)
      }
    ]
  ],
  kind: image,
  placement: auto,
  caption: [A warp reads 32 words. Each square holds 4 bytes, and each transaction fetches eight squares of one row.],
) <fig-warp-coalescing>

Assign the same threads to the first column instead (Figure 7.2). Successive addresses now lie 128 bytes apart, so each thread needs its own transaction. HBM supplies $32 times 32 = "1,024"$ bytes to deliver 128 useful bytes. If nobody uses the rest before eviction, at most 375~GB/s of the 3~TB/s carries useful data.

What if the program sums each column? Give thread 0 column 0, thread 1 column 1, and so on. Each thread takes a stride of 128 bytes between loads, yet at each step the warp reads one whole row and wastes nothing.

=== Reading a column on chip

To transpose the matrix, the program must also write it out with rows and columns exchanged. Reading a row together leaves the threads writing a column. A block copies a small rectangle of the input, called a _tile_, into the scratchpad one row at a time. After all threads in the block finish the copy, each warp reads a column of the tile and writes a row of the output. Both the loads and the stores now use every byte they move.

The scratchpad has 32 SRAM banks. Each bank supplies one 4-byte word per cycle, and consecutive words go to consecutive banks, starting over at bank 0 after bank 31. All 32 banks serve a row in one cycle. The result takes 30 cycles to reach the threads, but another row can start through the banks on the next cycle.

Put the first word of a 32 by 32 tile in bank 0. Each row starts 32 words after the previous one, so all 32 rows start in bank 0. Reading the first column takes 32 passes through that bank. This _bank conflict_ occurs when threads request different words in one bank. If all 32 ask for the same word, the bank reads it once and broadcasts it.

Leave one unused word at the end of each row in SRAM. The rows now start 33 words apart, so their first words fall in banks 0, 1, 2, and so on through 31. The column takes one pass. The extra column costs 128 bytes of scratchpad space and changes neither matrix in HBM.

== Arithmetic intensity, rooflines, and host transfers

When multiplying two matrices, a kernel uses each element of the left matrix for an entire row of results. A block copies a tile into SRAM once, and dozens of threads reuse its values to form different sums in their registers.

How much reuse would keep the arithmetic units busy at full speed? Count the floating-point operations in the kernel and divide by the bytes it reads from HBM and writes back. This ratio is its _arithmetic intensity_. A second read that hits in L2 adds nothing to the byte count. A read after eviction counts again.

Give the GPU a peak rate of 600 trillion operations per second on 16-bit floating-point values, nearly all of it from units built for matrix multiplication. At 3~TB/s, HBM supplies or accepts 3 trillion bytes per second. To keep up with the arithmetic, each byte must account for

$ (600 times 10^12 "operations/s") / (3 times 10^12 "bytes/s") = 200 "operations/byte." $

Multiplying bandwidth by arithmetic intensity gives the highest rate HBM will support. At one operation per byte the limit is 3 trillion operations per second. At ten it rises to 30 trillion.

The lower of this limit and the arithmetic peak gives the _roofline_ in Figure 7.3. The sloping line meets the horizontal one at 200 operations per byte, the _ridge point_. Beyond it, doubling the work done per byte leaves the ceiling at 600 trillion operations per second.

#figure(
  align(center)[
    #box(width: 240pt, height: 195pt)[
      #set text(size: 8pt, fill: ink)
      #set par(leading: 0.35em, justify: false)
      #let x(i) = 26pt + (calc.log(i) + 1) * 47pt
      #let y(p) = 159pt - calc.log(p / 0.2) * 37pt
      #let segment(a, b, pen) = place(top + left, line(start: a, end: b, stroke: pen))
      #let label(dx, dy, body) = place(top + left, dx: dx, dy: dy, body)
      #let point(i, p, color) = label(x(i) - 2.5pt, y(p) - 2.5pt, circle(radius: 2.5pt, fill: color, stroke: 0.45pt + white))
      #let guide = (paint: rule-muted, thickness: 0.5pt, dash: "dashed")
      #label(26pt, 1pt, [Trillion operations per second])
      #for p in (1, 10, 100, 600) {
        label(0pt, y(p) - 3pt, box(width: 20pt, align(right)[#p]))
        segment((23pt, y(p)), (26pt, y(p)), 0.55pt + rule-black)
        segment((26pt, y(p)), (232pt, y(p)), 0.32pt + rgb("#d5dae0"))
      }
      #for (i, t) in ((0.1, [0.1]), (1, [1]), (10, [10]), (100, [100]), (1000, [1,000])) {
        segment((x(i), 159pt), (x(i), 162pt), 0.55pt + rule-black)
        label(x(i) - 13pt, 166pt, box(width: 26pt, align(center, t)))
      }
      #label(26pt, 182pt, box(width: 206pt, align(center)[Operations per byte of HBM traffic]))
      #mp-varrow(26pt, 159pt, 15pt, both: false, stroke-w: 0.65pt)
      #mp-harrow(26pt, 159pt, 237pt, both: false, stroke-w: 0.65pt)
      #segment((x(200), y(600)), (x(200), 159pt), guide)
      #segment((x(0.1), y(0.3)), (x(200), y(600)), 1.5pt + heading-blue)
      #segment((x(200), y(600)), (232pt, y(600)), 1.5pt + heading-blue)
      #label(70pt, 16pt, [Ridge at 200 operations/byte])
      #segment((165pt, 21pt), (x(200), y(600)), 0.5pt + rule-mid)
      #point(200, 600, heading-blue)
      #label(49pt, 68pt, text(fill: heading-blue)[HBM at 3 TB/s])
      #segment((98pt, 74pt), (x(8), y(24)), 0.5pt + heading-blue)
      #point(1/6, 0.5, ink)
      #label(x(1/6) + 6pt, y(0.5) - 1pt, [Vector addition])
      #point(1, 3, ink)
      #label(x(1) + 6pt, y(3) - 1pt, [One token])
      #point(819.2, 600, ink)
      #segment((x(819.2), y(600) + 3pt), (x(819.2), 39pt), 0.5pt + rule-mid)
      #label(186pt, 41pt, box(width: 52pt, align(center)[Matrix product 1,024 tokens]))
    ]
  ],
  kind: image,
  placement: auto,
  caption: [The roofline for 16-bit arithmetic. Both axes use logarithmic scales. The dots give upper bounds.],
) <fig-gpu-roofline>

=== Counting the bytes

Adding two arrays of 16-bit numbers reads two 2-byte values and writes one for each sum. In one pass over large arrays, each addition costs 6 bytes. Even at full HBM bandwidth the GPU tops out at 500 billion additions per second. Doubling its arithmetic speed saves no time at that rate.

A language model usually generates text one piece, or _token_, at a time. To see what limits the rate for a single request, take one layer that multiplies a vector of 8,192 numbers by a square matrix of weights. Each weight takes 2 bytes and contributes one multiplication and one addition. The weights occupy 128~MiB, well beyond the 48~MiB L2 cache. Reading them once per token gives about one operation per byte. At 3~TB/s the layer takes at least 45 µs per token, however fast the arithmetic.

In processing a prompt, the layer has the inputs for many tokens at once. Put 1,024 input vectors side by side and the same calculation becomes a matrix multiplication. Each weight now contributes to 1,024 results. The inputs occupy 16~MiB, and the outputs take another 16~MiB.

The inputs and outputs fit in the L2 cache together, so the kernel can read each weight from HBM once. Its intensity is

$ (2 times 8192^2 times 1024) / ((128 + 16 + 16) times 2^20) approx 819 "operations/byte." $

At that intensity arithmetic sets the limit. Process the prompt 64 tokens at a time and the kernel reads all the weights 16 times. Traffic grows to 2,080~MiB, intensity falls to 63, and the ceiling drops to 189 trillion operations per second, under a third of the peak.

A kernel far below the sloping line may be waiting for memory too. For instance, one warp following a chain of pointers does little arithmetic per byte yet leaves most of the bandwidth idle. Following several independent chains at once puts more of that bandwidth to use. Once the kernel reaches the sloping line, further gains require moving fewer bytes for the same work or increasing bandwidth.

=== Getting the data to the GPU

The roofline in Figure 7.3 assumes the inputs already reside in HBM. If the CPU supplies a fresh 64~MB for each batch, the 64~GB/s PCIe link takes at least 1 ms per batch in that direction. If the kernel takes 0.5 ms and starts after the copy, the arithmetic units sit idle for at least two thirds of the time.

The GPU's DMA engine needs the physical pages of its source buffer to stay put throughout the transfer. Linux is free to move or reclaim ordinary pageable host RAM. For a pageable buffer the driver first uses the CPU to copy the data into a temporary buffer locked in RAM. This extra copy delays DMA. If it blocks the thread that submits the next kernel, the transfer and the computation may run one after the other.

Allocate two page-locked, or _pinned_, host buffers and fill them in turn. DMA reads directly from each one. Reuse the pair, because pinning takes time and Linux cannot reclaim pinned RAM.

A _stream_ is a sequence of operations the GPU executes in order. Queue a copy and the kernel that consumes its data in one stream. Put the next pair in a second stream with a separate destination in HBM. With a free DMA engine the GPU copies the second batch over PCIe while it computes on the first. After the first batch, perfect overlap cuts the interval between results from 1.5 ms to 1 ms.

An asynchronous copy returns control to the CPU before DMA finishes. Wait for completion before filling that host buffer again or the GPU may receive parts of two batches.

A common address space lets the CPU and GPU use the same pointer. On a discrete GPU, the first access may still fault and bring a page over PCIe. A coherent link lets the GPU fetch individual lines from host RAM, so a kernel that reads one word avoids moving the whole page.

On the GPU the program decides what stays in the scratchpad, so a tile is safe until a thread overwrites it. A CPU cache makes that choice on its own. How large can a tile grow before the cache evicts part of it between two passes?
