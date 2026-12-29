#import "../template.typ": (
  ink, ink-muted, rule-black, rule-muted,
  mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-red,
  mp-harrow, mp-varrow, ckt-dot, ckt-ground, wf-hex,
)

= Main Memory

Reading 64 bytes from DRAM can take about 14 ns or more than 40 ns, depending on which addresses were read just before. The difference comes from the way DRAM chips store their bits.

== Why computers use both SRAM and DRAM

Figure 2.1 shows one bit in each technology. In the SRAM cell, four transistors form a latch, a loop that holds itself in one of two states. Two more connect the latch to a pair of data lines when the select line turns on. The latch drives those lines itself, so a read is fast and leaves the bit unchanged. The cell keeps its bit for as long as the power is on. Six transistors per bit take up a lot of chip area, which keeps SRAM scarce.

#figure(
  align(center)[
    #box(width: 236pt, height: 112pt)[
      #set text(font: "Libertinus Serif", size: 7pt, fill: ink)

      // ----- SRAM cell (x = 0..112) -----
      #place(top + left, dx: 0pt, dy: 0pt, box(width: 112pt, align(center, text(size: 8.2pt, weight: "bold")[SRAM cell])))
      #place(top + left, dx: 0pt, dy: 12pt, box(width: 112pt, align(center)[Select line]))
      #place(top + left, dx: 6pt, dy: 22pt, line(end: (100pt, 0pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: 14pt, dy: 16pt, line(end: (0pt, 80pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: 98pt, dy: 16pt, line(end: (0pt, 80pt), stroke: 0.8pt + rule-black))

      // Left access transistor between the data line (x = 14) and the latch (x = 38)
      #ckt-dot(14pt, 56pt)
      #ckt-dot(25pt, 22pt)
      #place(top + left, dx: 25pt, dy: 22pt, line(end: (0pt, 27pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: 20pt, dy: 49pt, line(end: (10pt, 0pt), stroke: 0.9pt + rule-black))
      #place(top + left, dx: 14pt, dy: 56pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 20pt, dy: 52pt, line(end: (0pt, 4pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 20pt, dy: 52pt, line(end: (10pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 30pt, dy: 52pt, line(end: (0pt, 4pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 30pt, dy: 56pt, line(end: (8pt, 0pt), stroke: 0.75pt + rule-black))

      // Right access transistor between the latch (x = 74) and the data line (x = 98)
      #ckt-dot(98pt, 56pt)
      #ckt-dot(87pt, 22pt)
      #place(top + left, dx: 87pt, dy: 22pt, line(end: (0pt, 27pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: 82pt, dy: 49pt, line(end: (10pt, 0pt), stroke: 0.9pt + rule-black))
      #place(top + left, dx: 74pt, dy: 56pt, line(end: (8pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 82pt, dy: 52pt, line(end: (0pt, 4pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 82pt, dy: 52pt, line(end: (10pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 92pt, dy: 52pt, line(end: (0pt, 4pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 92pt, dy: 56pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))

      // Latch: two inverters, each driving the other's input
      #ckt-dot(38pt, 56pt)
      #ckt-dot(74pt, 56pt)
      #place(top + left, dx: 38pt, dy: 44pt, line(end: (0pt, 24pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 74pt, dy: 44pt, line(end: (0pt, 24pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 38pt, dy: 44pt, line(end: (11pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, polygon(fill: mp-pastel-blue, stroke: 0.7pt + rule-black, (49pt, 38pt), (49pt, 50pt), (60pt, 44pt)))
      #place(top + left, dx: 60pt, dy: 42.2pt, circle(radius: 1.8pt, fill: white, stroke: 0.7pt + rule-black))
      #place(top + left, dx: 63.6pt, dy: 44pt, line(end: (10.4pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 63pt, dy: 68pt, line(end: (11pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, polygon(fill: mp-pastel-blue, stroke: 0.7pt + rule-black, (63pt, 62pt), (63pt, 74pt), (52pt, 68pt)))
      #place(top + left, dx: 48.4pt, dy: 66.2pt, circle(radius: 1.8pt, fill: white, stroke: 0.7pt + rule-black))
      #place(top + left, dx: 38pt, dy: 68pt, line(end: (10.4pt, 0pt), stroke: 0.75pt + rule-black))

      #place(top + left, dx: 18pt, dy: 77pt, box(width: 76pt, align(center)[6-transistor latch]))
      #mp-harrow(38pt, 91pt, 15pt, both: false, stroke-w: 0.5pt, head: 3pt)
      #mp-harrow(74pt, 91pt, 97pt, both: false, stroke-w: 0.5pt, head: 3pt)
      #place(top + left, dx: 36pt, dy: 87.5pt, box(width: 40pt, align(center)[Data lines]))
      #place(top + left, dx: 0pt, dy: 102pt, box(width: 112pt, align(center, text(style: "italic", fill: ink-muted)[Fast, large, no refresh])))

      #place(top + left, dx: 119pt, dy: 4pt, line(end: (0pt, 104pt), stroke: (paint: rule-muted, thickness: 0.5pt, dash: "dotted")))

      // ----- DRAM cell (x = 126..236) -----
      #place(top + left, dx: 126pt, dy: 0pt, box(width: 110pt, align(center, text(size: 8.2pt, weight: "bold")[DRAM cell])))
      #place(top + left, dx: 126pt, dy: 12pt, box(width: 110pt, align(center)[Select line]))
      #place(top + left, dx: 132pt, dy: 22pt, line(end: (98pt, 0pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: 142pt, dy: 16pt, line(end: (0pt, 80pt), stroke: 0.8pt + rule-black))

      // Access transistor between the data line (x = 142) and the capacitor (x = 190)
      #ckt-dot(142pt, 44pt)
      #ckt-dot(162pt, 22pt)
      #place(top + left, dx: 162pt, dy: 22pt, line(end: (0pt, 15pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: 156pt, dy: 37pt, line(end: (12pt, 0pt), stroke: 0.9pt + rule-black))
      #place(top + left, dx: 142pt, dy: 44pt, line(end: (14pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 156pt, dy: 40pt, line(end: (0pt, 4pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 156pt, dy: 40pt, line(end: (12pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 168pt, dy: 40pt, line(end: (0pt, 4pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 168pt, dy: 44pt, line(end: (22pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 145pt, dy: 48pt, box(width: 32pt, align(center)[Access]))
      #place(top + left, dx: 145pt, dy: 55.5pt, box(width: 32pt, align(center)[transistor]))

      // Capacitor to ground
      #place(top + left, dx: 190pt, dy: 44pt, line(end: (0pt, 14pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 180pt, dy: 58pt, line(end: (20pt, 0pt), stroke: 1.4pt + rule-black))
      #place(top + left, dx: 180pt, dy: 62.5pt, line(end: (20pt, 0pt), stroke: 1.4pt + rule-black))
      #place(top + left, dx: 190pt, dy: 62.5pt, line(end: (0pt, 10pt), stroke: 0.75pt + rule-black))
      #ckt-ground(190pt, 72.5pt)
      #place(top + left, dx: 203pt, dy: 56.5pt)[1 capacitor]

      #mp-harrow(160pt, 91pt, 143pt, both: false, stroke-w: 0.5pt, head: 3pt)
      #place(top + left, dx: 163pt, dy: 87.5pt)[Data line]
      #place(top + left, dx: 126pt, dy: 102pt, box(width: 110pt, align(center, text(style: "italic", fill: ink-muted)[Slower, small, needs refresh])))
    ]
  ],
  kind: image,
  caption: [One bit of SRAM and one bit of DRAM.],
) <fig-memory-cells>

The DRAM cell stores its bit as charge on one capacitor behind a single access transistor. It is small enough to make tens of GiB affordable, but the charge leaks away within tens of milliseconds. Every cell must therefore be read and rewritten on a schedule, a process called _refresh_.

Reading is harder too. The stored charge is so small that connecting the capacitor to its long data line barely changes the line's voltage. A _sense amplifier_ at the end of the line detects the change and amplifies it to a full 0 or 1. Because the read drains the capacitor, the amplifier must also write the value back. These steps take tens of nanoseconds, since the charge needs time to move and settle.

Readers who want only the software consequences can skip to the end of this section, knowing that SRAM is fast and scarce, while DRAM is dense, needs refresh, and must restore every bit it reads.

== Rows, columns, banks, and bursts

DRAM cells sit in two-dimensional grids called _banks_ (Figure 2.2). A select line runs along each row, and a data line runs down each column to its own sense amplifier. Selecting a row connects all of its cells at once, and the amplifiers read the whole row and hold it. The row is then _open_, and the amplifiers holding it are called the _row buffer_.#footnote[Data sheets call an open row a _page_. This paper reserves _page_ for the unit of virtual memory and uses _row_ for DRAM.]

Several chips work in lockstep, each supplying a few bits of every transfer, so one open row holds 4 to 8 KiB across the group. The memory controller picks a position within that row, and the chips send 64 bytes in a short _burst_.

#figure(
  align(center)[
    #box(width: 226pt, height: 152pt)[
      #set text(font: "Libertinus Serif", size: 7.4pt, fill: ink)
      // Row number entering the row selector
      #mp-harrow(17pt, 52pt, 30pt, both: false, head: 3.5pt)
      #place(top + left, dx: 1pt, dy: 48pt)[Row]
      #place(
        top + left,
        dx: 30pt,
        dy: 10pt,
        rect(
          width: 22pt,
          height: 86pt,
          fill: mp-pastel-green,
          stroke: 0.6pt + rule-black,
          align(center + horizon, rotate(-90deg, reflow: true, text(weight: "bold", size: 7.6pt)[Row Selection])),
        ),
      )

      // Select lines (the open row is red) and data lines
      #for ry in (24pt, 52pt, 80pt) {
        let is-open = ry == 52pt
        place(
          top + left,
          dx: 52pt,
          dy: ry,
          line(end: (142pt, 0pt), stroke: (if is-open { 1.1pt + mp-red } else { 0.65pt + rule-black })),
        )
      }
      #place(top + left, dx: 197pt, dy: 48pt, text(weight: "bold", fill: mp-red)[Open row])
      #for cx in (82pt, 126pt, 170pt) {
        place(top + left, dx: cx, dy: 12pt, line(end: (0pt, 88pt), stroke: 0.65pt + rule-black))
      }

      // One small transistor-and-capacitor cell at each crossing
      #for ry in (24pt, 52pt, 80pt) {
        for cx in (82pt, 126pt, 170pt) {
          place(top + left, dx: cx + 7pt, dy: ry, line(end: (0pt, 4.3pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 4pt, dy: ry + 4.3pt, line(end: (6pt, 0pt), stroke: 0.7pt + rule-black))
          place(top + left, dx: cx, dy: ry + 7pt, line(end: (4.5pt, 0pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 4.5pt, dy: ry + 5.7pt, line(end: (0pt, 1.3pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 4.5pt, dy: ry + 5.7pt, line(end: (5pt, 0pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 9.5pt, dy: ry + 5.7pt, line(end: (0pt, 1.3pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 9.5pt, dy: ry + 7pt, line(end: (6.5pt, 0pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 16pt, dy: ry + 7pt, line(end: (0pt, 3.5pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 12.5pt, dy: ry + 10.5pt, line(end: (7pt, 0pt), stroke: 0.85pt + rule-black))
          place(top + left, dx: cx + 12.5pt, dy: ry + 13pt, line(end: (7pt, 0pt), stroke: 0.85pt + rule-black))
          place(top + left, dx: cx + 16pt, dy: ry + 13pt, line(end: (0pt, 3.5pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 13.5pt, dy: ry + 16.5pt, line(end: (5pt, 0pt), stroke: 0.55pt + rule-black))
        }
      }

      // Row buffer
      #place(
        top + left,
        dx: 58pt,
        dy: 100pt,
        rect(
          width: 138pt,
          height: 15pt,
          fill: mp-pastel-blue,
          stroke: 0.6pt + rule-black,
          align(center + horizon, text(weight: "bold", size: 7.3pt)[Row Buffer (Sense Amplifiers)]),
        ),
      )
      #for cx in (82pt, 126pt, 170pt) {
        place(top + left, dx: cx, dy: 115pt, line(end: (0pt, 5pt), stroke: 0.65pt + rule-black))
      }

      // Column number entering the column selector
      #mp-harrow(40pt, 127.5pt, 58pt, both: false, head: 3.5pt)
      #place(top + left, dx: 12pt, dy: 123.5pt)[Column]
      #place(
        top + left,
        dx: 58pt,
        dy: 120pt,
        rect(
          width: 138pt,
          height: 15pt,
          fill: mp-pastel-tan,
          stroke: 0.6pt + rule-black,
          align(center + horizon, text(weight: "bold", size: 7.3pt)[Column Selection]),
        ),
      )

      // Data leaving or entering the bank
      #mp-varrow(127pt, 135pt, 148pt, both: true, head: 3.6pt)
      #place(top + left, dx: 134pt, dy: 139pt, text(weight: "bold")[Data burst])
    ]
  ],
  kind: image,
  caption: [DRAM bank with one open row.],
) <fig-dram-array>

=== Row hits and row conflicts

A read from a row that is already open is a _row hit_. The controller sends a read command, the data starts to arrive about 14 ns later, and the burst lasts 2.5 ns. Further reads from the same row can be issued back to back. Their bursts follow one another without a gap, so a long run of hits pays the 14 ns once.

A read from a different row in the same bank is a _row conflict_. The bank has only one row buffer, so the controller must close the old row, open the new one, and then read. Each step takes about 14 ns:

$ 14 "ns" + 14 "ns" + 14 "ns" = 42 "ns" $

#figure(
  placement: top,
  scope: "parent",
  align(center)[
    #box(width: 492pt, height: 122pt)[
      #set text(font: "Libertinus Serif", size: 7.6pt, fill: ink)
      // Phase bands: every 14 ns step is 84pt wide, each burst is 28pt wide
      #place(top + left, dx: 62pt, dy: 12pt, rect(width: 84pt, height: 88pt, fill: rgb("#e3ebfb"), stroke: none))
      #place(top + left, dx: 146pt, dy: 12pt, rect(width: 56pt, height: 88pt, fill: rgb("#eef2fb"), stroke: none))
      #place(top + left, dx: 202pt, dy: 12pt, rect(width: 84pt, height: 88pt, fill: rgb("#e2f2e2"), stroke: none))
      #place(top + left, dx: 286pt, dy: 12pt, rect(width: 84pt, height: 88pt, fill: rgb("#fae7dc"), stroke: none))
      #place(top + left, dx: 370pt, dy: 12pt, rect(width: 84pt, height: 88pt, fill: rgb("#e3ebfb"), stroke: none))
      #place(top + left, dx: 454pt, dy: 12pt, rect(width: 28pt, height: 88pt, fill: rgb("#eef2fb"), stroke: none))
      #for gx in (62pt, 146pt, 202pt, 286pt, 370pt, 454pt, 482pt) {
        place(top + left, dx: gx, dy: 12pt, line(end: (0pt, 88pt), stroke: (paint: rule-muted, thickness: 0.45pt, dash: "dotted")))
      }

      // Case headings
      #place(top + left, dx: 62pt, dy: 1pt, box(width: 140pt, align(center, text(weight: "bold")[Row A already open])))
      #place(top + left, dx: 202pt, dy: 1pt, box(width: 280pt, align(center, text(weight: "bold")[Next read needs row B (row conflict)])))

      // Lane labels
      #place(top + left, dx: 4pt, dy: 22pt, text(weight: "bold")[Command])
      #place(top + left, dx: 4pt, dy: 51pt, text(weight: "bold")[Row buffer])
      #place(top + left, dx: 4pt, dy: 80pt, text(weight: "bold")[Data bus])

      // Commands
      #place(top + left, dx: 54pt, dy: 26pt, line(end: (434pt, 0pt), stroke: 0.65pt + rule-black))
      #wf-hex(62pt, 18pt, 27pt, 16pt, [Read], fill-col: mp-pastel-blue, text-size: 7pt)
      #wf-hex(90pt, 18pt, 27pt, 16pt, [Read], fill-col: mp-pastel-blue, text-size: 7pt)
      #wf-hex(202pt, 18pt, 46pt, 16pt, [Close row], fill-col: mp-pastel-green, text-size: 7pt)
      #wf-hex(286pt, 18pt, 46pt, 16pt, [Open row], fill-col: mp-pastel-tan, text-size: 7pt)
      #wf-hex(370pt, 18pt, 27pt, 16pt, [Read], fill-col: mp-pastel-blue, text-size: 7pt)

      // Row held by the sense amplifiers
      #place(top + left, dx: 54pt, dy: 55pt, line(end: (434pt, 0pt), stroke: 0.65pt + rule-black))
      #wf-hex(62pt, 47pt, 140pt, 16pt, [Row A], text-size: 7pt)
      #wf-hex(370pt, 47pt, 112pt, 16pt, [Row B], text-size: 7pt)

      // Data bus
      #place(top + left, dx: 54pt, dy: 84pt, line(end: (434pt, 0pt), stroke: 0.65pt + rule-black))
      #wf-hex(146pt, 76pt, 28pt, 16pt, [64 B], fill-col: mp-pastel-blue, text-size: 6.8pt)
      #wf-hex(174pt, 76pt, 28pt, 16pt, [64 B], fill-col: mp-pastel-blue, text-size: 6.8pt)
      #wf-hex(454pt, 76pt, 28pt, 16pt, [64 B], fill-col: mp-pastel-blue, text-size: 6.8pt)
      #place(top + left, dx: 202pt, dy: 74pt, box(width: 252pt, align(center, text(style: "italic")[no data for about 42 ns])))

      // Step durations
      #mp-harrow(62pt, 107pt, 146pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 62pt, dy: 111pt, box(width: 84pt, align(center, text(weight: "bold", fill: mp-red)[Read, $approx$ 14 ns])))
      #mp-harrow(202pt, 107pt, 286pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 202pt, dy: 111pt, box(width: 84pt, align(center, text(weight: "bold", fill: mp-red)[Close row, $approx$ 14 ns])))
      #mp-harrow(286pt, 107pt, 370pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 286pt, dy: 111pt, box(width: 84pt, align(center, text(weight: "bold", fill: mp-red)[Open row, $approx$ 14 ns])))
      #mp-harrow(370pt, 107pt, 454pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 370pt, dy: 111pt, box(width: 84pt, align(center, text(weight: "bold", fill: mp-red)[Read, $approx$ 14 ns])))
    ]
  ],
  kind: image,
  caption: [Two row hits followed by a row conflict in one bank (burst width not to scale).],
) <fig-dram-timing>

Figure 2.3 shows the data bus sitting idle for all three steps. A program that caused a conflict on every read in one bank would transfer data for 2.5 ns out of every 44.5 ns, using less than 6 percent of the available bandwidth.

The 75 ns load assumed earlier covers more than the DRAM chip. The request first checks the caches, may wait in the controller's queue, and crosses the processor package and the circuit board in both directions. If those parts take 30 ns, a load that meets a row conflict takes about 75 ns, and a row hit takes about 47 ns.

=== Overlapping work across banks

A DRAM chip typically has dozens of banks, and each can open and close rows independently. While one bank changes rows, the others can send their bursts over the shared data bus. Seventeen bursts of 2.5 ns are enough to fill a 42 ns gap.

The controller can arrange this only when several requests are waiting. An array scan supplies them, because the addresses are known in advance. A pointer chase supplies one address at a time, so the other banks have nothing to send while its row changes.

== Refresh, bandwidth scaling, and error correction

A typical DDR5 cell must be refreshed every 32 ms. The controller spreads that work out by issuing a refresh command every few microseconds, and each command covers a batch of rows.#footnote[Opening one row many thousands of times between refreshes can flip bits in neighboring rows, a fault called _Rowhammer_ that current chips and controllers try to detect and prevent.] A bank cannot serve reads while it refreshes. A load that arrives at that moment has to wait, which is why a few loads take much longer than the average even when nothing else is running.

Over about twenty years, the bandwidth of a memory module grew roughly tenfold while the latency of a single read barely changed. Newer chips fetch more bits from the open row at once and send them over faster wires. The capacitors and sense amplifiers behind those wires still need about as long to settle.

Fetching more bits per read helps only if the program can use them. On a 64-bit module, a burst of 16 transfers would deliver 128 bytes, twice the size of a cache line. DDR5 therefore splits each module into two independent 32-bit sub-channels, and a burst on one of them delivers exactly one line:

$ 16 "transfers" times 4 "bytes" = 64 "bytes" $

At 6.4 billion transfers per second, that burst takes the 2.5 ns used above. The split also lets one module serve two requests at once.

Stored bits occasionally flip. An _error-correcting code_ (ECC) keeps extra bits alongside the data so that hardware can detect and repair small errors. DDR5 chips include _on-die ECC_, which repairs errors inside the chip. It does not protect data on its way between the chip and the CPU, and it does not report what it repaired to the operating system.

Full protection requires end-to-end ECC memory, in which the CPU's memory controller checks the extra bits on every transfer and logs the errors it finds. If silent corruption would matter, as it would for a database or a long simulation, check that the machine has it. A data sheet that mentions only on-die ECC does not promise it.

== What main-memory physics means for software

Four consequences reach ordinary programs:

1. DRAM moves 64 bytes at a time. A loop that reads one 4-byte integer from each line uses a sixteenth of the data it transfers, so store fields together when the program uses them together.
2. Sequential access finds most rows already open. Scattered access over a large range keeps paying to close one row and open another.
3. Independent loads can overlap across banks. Loads in a pointer chain cannot, because each address comes from the load before it.
4. Refresh and device DMA occupy the same banks and channels as the program. Individual loads sometimes take longer for reasons outside the code, so compare many measurements before blaming a change. The same interruptions help keep sustained bandwidth below the peak on a data sheet.

Even with all of this in a program's favor, a DRAM load is slow. The row hit above still takes about 47 ns, or 188 cycles at 4 GHz. Processors avoid most of these trips by keeping recently used 64-byte lines in SRAM on the same chip as the cores.
