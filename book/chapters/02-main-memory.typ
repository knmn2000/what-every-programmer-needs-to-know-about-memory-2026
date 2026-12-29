#import "../template.typ": envelope-calc, diag-box, diag-link, accent, accent-soft, accent-border, ink, ink-muted, rule-muted, rule-mid, surface-tint

= Main memory

Chapter 1 treated main memory as a black box with two contrasting habits. Ask it for one unexpected address, and your processor core stalls for roughly 75 nanoseconds, sitting through more than a thousand empty instruction slots. Stream sequentially across an array, and those very same memory chips pour data across the bus at tens of gigabytes per second. On the surface, those two numbers look like they belong to different machines.

Seeing why one physical device behaves both ways requires opening up the memory chips just far enough to watch how bits are stored, wired into grids, and read out in bursts. We will stay at a clean logic level and skip the analog circuit details that only chip designers need. Readers eager to reach CPU caches right away can read Section 2.1, jump to the software rules in Section 2.4, and move on to Chapter 3, flipping back whenever row buffers or memory channels come up later. Spending twenty minutes inside a DRAM bank, though, removes the guesswork from memory slowdowns you will meet in production.

== Why computers use both SRAM and DRAM

Chapter 1 gave the economic reason computers pair small SRAM caches with large DRAM main memory: die area and cost. Placing one bit of each side by side in @fig-sram-dram shows why dropping from six transistors to one changes everything about how main memory behaves.

#figure(
  block(
    width: 100%,
    inset: (x: 8pt, y: 10pt),
    radius: 3pt,
    fill: white,
    stroke: 0.6pt + rule-muted,
  )[
    #grid(
      columns: (1fr, 1fr),
      gutter: 10pt,
      // Left panel: 6T SRAM cell
      block(
        width: 100%,
        inset: (x: 6pt, y: 8pt),
        radius: 2.5pt,
        fill: surface-tint,
        stroke: 0.5pt + rule-muted,
      )[
        #align(center)[
          #text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: ink)[(a) 6-transistor SRAM cell]
          #linebreak()
          #text(font: "DejaVu Sans", size: 6.7pt, fill: ink-muted)[Fast, stable latch · bulky silicon footprint]
        ]
        #v(4pt)
        #align(center)[
          #box(width: 212pt, height: 132pt)[
            #set text(font: "DejaVu Sans", size: 6.5pt, fill: ink)
            // Vertical bitlines BL and BL-bar
            #place(top + left, dx: 24pt, dy: 10pt, line(end: (0pt, 114pt), stroke: 0.9pt + ink-muted))
            #place(top + left, dx: 188pt, dy: 10pt, line(end: (0pt, 114pt), stroke: 0.9pt + ink-muted))
            #place(top + left, dx: 12pt, dy: 0pt, text(weight: "bold")[BL])
            #place(top + left, dx: 177pt, dy: 0pt, text(weight: "bold")[#overline[BL]])

            // Horizontal Wordline WL
            #place(top + left, dx: 8pt, dy: 24pt, line(end: (196pt, 0pt), stroke: 1pt + ink))
            #place(top + left, dx: 74pt, dy: 12pt, text(weight: "bold", size: 6.6pt)[Wordline · WL])

            // Gate drops from WL to M5 and M6
            #place(top + left, dx: 53pt, dy: 24pt, line(end: (0pt, 29pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 159pt, dy: 24pt, line(end: (0pt, 29pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 51pt, dy: 22pt, circle(radius: 2pt, fill: ink))
            #place(top + left, dx: 157pt, dy: 22pt, circle(radius: 2pt, fill: ink))

            // Horizontal wires from BL/BL-bar through access switches to latch
            #place(top + left, dx: 24pt, dy: 62pt, line(end: (16pt, 0pt), stroke: 0.85pt + ink))
            #place(top + left, dx: 22pt, dy: 60pt, circle(radius: 2pt, fill: ink-muted))
            #place(top + left, dx: 40pt, dy: 53pt, box(
              width: 26pt, height: 18pt, radius: 2pt, fill: white, stroke: 0.75pt + ink,
              align(center + horizon, text(weight: "bold", size: 6.4pt)[M5]),
            ))
            #place(top + left, dx: 66pt, dy: 62pt, line(end: (14pt, 0pt), stroke: 0.85pt + ink))

            #place(top + left, dx: 132pt, dy: 62pt, line(end: (14pt, 0pt), stroke: 0.85pt + ink))
            #place(top + left, dx: 146pt, dy: 53pt, box(
              width: 26pt, height: 18pt, radius: 2pt, fill: white, stroke: 0.75pt + ink,
              align(center + horizon, text(weight: "bold", size: 6.4pt)[M6]),
            ))
            #place(top + left, dx: 172pt, dy: 62pt, line(end: (16pt, 0pt), stroke: 0.85pt + ink))
            #place(top + left, dx: 186pt, dy: 60pt, circle(radius: 2pt, fill: ink-muted))

            // Central 4-transistor bistable cross-coupled latch box
            #place(top + left, dx: 75pt, dy: 38pt, box(
              width: 62pt, height: 68pt, radius: 3pt,
              fill: white, stroke: (paint: rule-mid, thickness: 0.7pt, dash: "dashed"),
            ))
            #place(top + left, dx: 83pt, dy: 43pt, box(
              width: 46pt, height: 16pt, radius: 2pt, fill: surface-tint, stroke: 0.65pt + ink,
              align(center + horizon, text(size: 6pt, weight: "bold")[Inv 1 →]),
            ))
            #place(top + left, dx: 83pt, dy: 68pt, box(
              width: 46pt, height: 16pt, radius: 2pt, fill: surface-tint, stroke: 0.65pt + ink,
              align(center + horizon, text(size: 6pt, weight: "bold")[← Inv 2]),
            ))
            // Feedback loop connections inside latch
            #place(top + left, dx: 80pt, dy: 51pt, line(end: (0pt, 25pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 132pt, dy: 51pt, line(end: (0pt, 25pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 80pt, dy: 51pt, line(end: (3pt, 0pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 80pt, dy: 76pt, line(end: (3pt, 0pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 129pt, dy: 51pt, line(end: (3pt, 0pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 129pt, dy: 76pt, line(end: (3pt, 0pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 83pt, dy: 90pt, box(width: 46pt, align(center, text(size: 5.8pt, fill: ink-muted)[M1–M4 latch])))

            // Bottom annotation
            #place(top + left, dx: 28pt, dy: 113pt, box(
              width: 156pt,
              align(center, text(size: 6pt, fill: ink-muted)[Active latch drives bitlines; no refresh]),
            ))
          ]
        ]
      ],

      // Right panel: 1T1C DRAM cell
      block(
        width: 100%,
        inset: (x: 6pt, y: 8pt),
        radius: 2.5pt,
        fill: surface-tint,
        stroke: 0.5pt + rule-muted,
      )[
        #align(center)[
          #text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: ink)[(b) 1-transistor, 1-capacitor DRAM cell]
          #linebreak()
          #text(font: "DejaVu Sans", size: 6.7pt, fill: ink-muted)[Compact & cheap · leaky, destructive analog read]
        ]
        #v(4pt)
        #align(center)[
          #box(width: 212pt, height: 132pt)[
            #set text(font: "DejaVu Sans", size: 6.5pt, fill: ink)
            // Vertical Bitline BL feeding Sense Amplifier
            #place(top + left, dx: 34pt, dy: 10pt, line(end: (0pt, 88pt), stroke: 0.95pt + accent))
            #place(top + left, dx: 18pt, dy: 0pt, text(weight: "bold", fill: accent)[Bitline · BL])

            // Horizontal Wordline WL
            #place(top + left, dx: 8pt, dy: 24pt, line(end: (196pt, 0pt), stroke: 1pt + ink))
            #place(top + left, dx: 78pt, dy: 12pt, text(weight: "bold", size: 6.6pt)[Wordline · WL])

            // Gate drop to single access transistor M
            #place(top + left, dx: 88pt, dy: 24pt, line(end: (0pt, 23pt), stroke: 0.75pt + ink))
            #place(top + left, dx: 86pt, dy: 22pt, circle(radius: 2pt, fill: ink))

            // Connection from BL through M to Capacitor C
            #place(top + left, dx: 34pt, dy: 56pt, line(end: (38pt, 0pt), stroke: 0.85pt + accent))
            #place(top + left, dx: 32pt, dy: 54pt, circle(radius: 2pt, fill: accent))
            #place(top + left, dx: 72pt, dy: 47pt, box(
              width: 32pt, height: 18pt, radius: 2pt, fill: white, stroke: 0.75pt + ink,
              align(center + horizon, text(weight: "bold", size: 6.4pt)[M]),
            ))
            #place(top + left, dx: 104pt, dy: 56pt, line(end: (42pt, 0pt), stroke: 0.85pt + accent))

            // Capacitor C plates & ground
            #place(top + left, dx: 146pt, dy: 56pt, line(end: (0pt, 14pt), stroke: 0.85pt + accent))
            #place(top + left, dx: 133pt, dy: 70pt, line(end: (26pt, 0pt), stroke: 1.7pt + accent))
            #place(top + left, dx: 133pt, dy: 76pt, line(end: (26pt, 0pt), stroke: 1.7pt + accent))
            #place(top + left, dx: 146pt, dy: 76pt, line(end: (0pt, 13pt), stroke: 0.85pt + ink-muted))
            // Ground bars
            #place(top + left, dx: 138pt, dy: 89pt, line(end: (16pt, 0pt), stroke: 0.85pt + ink-muted))
            #place(top + left, dx: 141pt, dy: 92.5pt, line(end: (10pt, 0pt), stroke: 0.85pt + ink-muted))
            #place(top + left, dx: 144pt, dy: 96pt, line(end: (4pt, 0pt), stroke: 0.85pt + ink-muted))

            // Capacitor label & leakage note
            #place(top + left, dx: 164pt, dy: 63pt, box(width: 48pt)[
              #set par(leading: 0.32em, justify: false)
              #text(size: 6.3pt, weight: "bold", fill: accent)[Cap C] \
              #text(size: 5.8pt, fill: ink-muted)[tiny fF charge leaks over ms]
            ])

            // Sense Amplifier at bottom of bitline
            #place(top + left, dx: 10pt, dy: 98pt, box(
              width: 114pt, height: 28pt, radius: 2.5pt,
              fill: accent-soft, stroke: 0.75pt + accent-border,
              align(center + horizon)[
                #set par(leading: 0.35em, justify: false)
                #text(size: 6.6pt, weight: "bold", fill: accent)[Sense Amplifier] \
                #text(size: 5.8pt, fill: ink-muted)[detects mV nudge & recharges C]
              ],
            ))
          ]
        ]
      ],
    )
  ],
  caption: [Logic-level view of one bit in SRAM versus DRAM. SRAM uses four transistors in a self-reinforcing loop plus two access switches; DRAM uses one access transistor and one microscopic capacitor whose faint charge must be amplified and restored on every read.],
) <fig-sram-dram>

Start with the six-transistor SRAM cell used for on-chip caches, shown in the left panel of @fig-sram-dram. At its center sit four transistors wired as two cross-coupled inverters, Inv 1 and Inv 2. The output of the first inverter feeds the input of the second, and the output of the second loops back into the first. That loop has two stable states: either the left side holds a logical 1 while the right side holds a 0, or the reverse. As long as supply power stays on, the two inverters reinforce each other and hold their bit indefinitely without external upkeep.

Two access transistors, M5 and M6, connect that latch to a pair of vertical wires called _bitlines_. While the cell is idle, the horizontal _wordline_ stays low and isolates the latch. When control logic raises the wordline to read the bit, M5 and M6 switch on, and the powered transistors inside the latch immediately pull one bitline high and its twin low. Downstream logic reads that sharp voltage split in well under a nanosecond. Writing works in reverse by driving the desired state strongly onto the bitlines so external drivers flip the small internal inverters. Six transistors plus power, ground, and dual bitlines per cell take up large areas of silicon and leak static current continuously, confining SRAM to tens or a few hundred MiB on the processor die.

Main memory reaches gigabyte scale by replacing that powered latch with the circuit in the right panel of @fig-sram-dram: one access transistor M guarding one microscopic capacitor C. A charged capacitor stores a 1; a discharged capacitor stores a 0.#footnote[Some DRAM sub-arrays invert this encoding on half their columns so differential bitlines stay electrically symmetric, a detail hidden completely behind the sense amplifiers.] Etching each capacitor as a deep microscopic cylinder or trench lets manufacturers pack sixteen billion or more DRAM cells onto a single inexpensive memory die.

Dropping from six powered transistors to one passive capacitor introduces four physical headaches that govern every main-memory timing in the computer. First, to fit billions of capacitors on one die, each cell has a capacitance of only a few femtofarads, holding roughly thirty thousand electrons when charged. When the wordline opens transistor M, that tiny charge spreads onto a long vertical bitline shared by thousands of other cells. Because the long wire has far more capacitance than the cell itself, dumping the cell onto a bitline held at half-voltage nudges the wire up or down by only a few dozen millivolts. A circuit at the end of the column called a _sense amplifier_ has to detect that faint analog nudge and drive the wire to a full digital 1 or 0.

Second, sharing charge with the bitline drains the capacitor, meaning every DRAM read destroys the stored bit in the act of reading it. As soon as the sense amplifier locks onto the amplified value, it must drive full voltage back up the bitline into the open cell to recharge the capacitor before the wordline shuts.

Third, charging and draining a capacitor through a resistive path follows a gradual exponential curve rather than snapping instantly between states. Memory controllers must wait conservative margins before trusting a read or closing a write so charge has time to settle. Fourth, no microscopic insulator stops leakage completely; electrons escape within tens of milliseconds, forcing the memory controller to pause normal traffic periodically so sense amplifiers can read and restore every row before ones fade into zeros.

Do not worry about retaining capacitor physics or millivolt numbers. The takeaway for programmers is simple: main memory is built out of microscopic leaky buckets rather than powered switches so we can afford tens or hundreds of GiB of RAM. Every delay we meet next comes from waiting on those buckets to dump, amplify, and refill.

== Rows, columns, banks, and bursts

A single modern DRAM chip holds 16 or 32 gigabits of cells. Before a sense amplifier can read anything, the chip needs a practical way to wire up and select the cells matching a physical address. Doing that as one flat list hits a hard physical limit.

#envelope-calc(title: "Back of the envelope · Why billions of DRAM cells cannot be addressed flat")[
  A single 16 Gbit x8 DRAM chip holds $2^34$ cells, or 2 GiB. Addressing 2 billion byte-locations in one flat list would require a 31-to-$2^31$ decoder driving *over two billion select wires* on the die, plus 31 dedicated address pins routed at matched lengths to every module. \
  Splitting that chip into 32 banks of two-dimensional grids, each 65,536 rows by 1,024 byte-columns, or 1 KiB per row, replaces billions of select lines with compact 16-bit row and 10-bit column decoders, and sending the row number first and column offset second over the same pins *cuts external address pins nearly in half*.
]

Chip pins and length-matched motherboard traces cost real money, so every commodity DRAM chip arranges its storage into two-dimensional grids called _DRAM banks_ and multiplexes addresses in two steps: first a row address opens an entire horizontal row, and then column addresses pick out slices from that open row.

Because a single commercial DRAM chip usually exposes only 4, 8, or 16 data pins, written x4, x8, or x16, a memory module wires several identical chips together in lockstep to form a _rank_. All chips in a rank receive the exact same command and address signals at the same instant, while each chip contributes its own slice of data wires. Across a 32-bit DDR5 sub-channel built from four x8 chips, each chip opens a 1 KiB row to form a combined 4 KiB open row; across eight x4 server chips, those slices form an 8 KiB open row.

@fig-dram-bank traces one logical bank across an 8 KiB rank row and shows why reading from an already-open row runs roughly three times faster inside the DRAM array than switching rows.

#figure(
  block(
    width: 100%,
    inset: (x: 10pt, y: 10pt),
    radius: 3pt,
    fill: white,
    stroke: 0.6pt + rule-muted,
  )[
    #grid(
      columns: (1.22fr, 1.05fr),
      gutter: 10pt,
      align: top,
      // Left side: Inside one DRAM bank
      block(
        width: 100%,
        inset: 8pt,
        radius: 2.5pt,
        fill: surface-tint,
        stroke: 0.5pt + rule-muted,
      )[
        #align(center)[
          #text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: ink)[(a) Data path inside one DRAM bank]
        ]
        #v(6pt)
        #grid(
          columns: (58pt, 10pt, 1fr),
          gutter: 2pt,
          align: horizon,
          // Row Decoder on left
          diag-box("Row Decoder", sub: "row addr", muted: true, inset: (x: 3pt, y: 15pt)),
          align(center, text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: accent)[→]),
          // 2D Cell Array on right
          block(
            width: 100%,
            inset: 5pt,
            radius: 2pt,
            fill: white,
            stroke: 0.65pt + rule-mid,
          )[
            #align(center, text(font: "DejaVu Sans", size: 6.6pt, weight: "bold", fill: ink-muted)[2D Capacitor Cell Array])
            #v(3pt)
            #rect(width: 100%, height: 5.5pt, radius: 1pt, fill: surface-tint, stroke: 0.4pt + rule-muted)
            #v(2pt)
            #box(
              width: 100%,
              inset: (x: 4pt, y: 3pt),
              radius: 1.5pt,
              fill: accent-soft,
              stroke: 0.75pt + accent-border,
              align(center, text(font: "DejaVu Sans", size: 6.2pt, weight: "bold", fill: accent)[Active Row · 8 KiB across rank]),
            )
            #v(2pt)
            #rect(width: 100%, height: 5.5pt, radius: 1pt, fill: surface-tint, stroke: 0.4pt + rule-muted)
            #v(2pt)
            #rect(width: 100%, height: 5.5pt, radius: 1pt, fill: surface-tint, stroke: 0.4pt + rule-muted)
          ],
        )
        #grid(
          columns: (70pt, 1fr),
          gutter: 2pt,
          [],
          [
            #diag-link(label: "bitlines dump & restore", slow: true)
            #diag-box(
              "Row Buffer (Sense Amps)",
              sub: "latches entire open row",
              highlight: true,
            )
            #diag-link(label: "column offset")
            #diag-box("Column Multiplexer", sub: "selects 64 B cache-line burst")
            #diag-link(label: "64 B burst to DQ pins")
          ],
        )
      ],

      // Right side: Row hit vs Row conflict comparison
      block(
        width: 100%,
        inset: 8pt,
        radius: 2.5pt,
        fill: surface-tint,
        stroke: 0.5pt + rule-muted,
      )[
        #align(center)[
          #text(font: "DejaVu Sans", size: 8pt, weight: "bold", fill: ink)[(b) Open-row hit vs. row conflict]
        ]
        #v(6pt)
        // Fast path box
        #block(
          width: 100%,
          inset: 7pt,
          radius: 2pt,
          fill: white,
          stroke: 0.65pt + ink-muted,
        )[
          #set par(leading: 0.42em, justify: false)
          #text(font: "DejaVu Sans", size: 7.1pt, weight: "bold", fill: ink)[Case 1 · Row-buffer hit (fast)]
          #v(3pt)
          #text(font: "DejaVu Sans", size: 6.3pt, fill: ink-muted)[Target row is already latched in sense amps.]
          #v(4pt)
          #diag-box("READ column · CL ≈ 14 ns", sub: "skip activation → stream 64 B", inset: (x: 4pt, y: 4.5pt))
        ]
        #v(7pt)
        // Slow path box
        #block(
          width: 100%,
          inset: 7pt,
          radius: 2pt,
          fill: accent-soft,
          stroke: 0.75pt + accent-border,
        )[
          #set par(leading: 0.42em, justify: false)
          #text(font: "DejaVu Sans", size: 7.1pt, weight: "bold", fill: accent)[Case 2 · Row conflict (slow)]
          #v(3pt)
          #text(font: "DejaVu Sans", size: 6.3pt, fill: ink-muted)[Another row in this bank is currently open.]
          #v(4.5pt)
          #diag-box("PRECHARGE · tRP ≈ 14 ns", muted: true, inset: (x: 4pt, y: 4pt))
          #v(3pt)
          #diag-box("ACTIVATE · tRCD ≈ 14 ns", muted: true, inset: (x: 4pt, y: 4pt))
          #v(3pt)
          #diag-box("READ column · CL ≈ 14 ns", highlight: true, inset: (x: 4pt, y: 4pt))
          #v(5pt)
          #align(center, text(font: "DejaVu Sans", size: 6.2pt, weight: "bold", fill: accent)[≈ 42 ns array wait for a 2.5 ns burst])
        ]
      ],
    )
  ],
  caption: [Inside a DRAM bank across a rank. Activating a wordline latches an entire 4 or 8 KiB row into the row buffer of sense amplifiers. Column reads within that open row stream 64-byte bursts rapidly, whereas switching rows in the same bank stalls behind precharge and activation.],
) <fig-dram-bank>

Follow a read down the left panel of @fig-dram-bank. In an idle bank, every vertical bitline sits precharged to a voltage halfway between 0 and 1. The memory controller starts by placing the row address on the command bus and issuing an _Activate_ command, written ACT. The row decoder raises one wordline across the rank, dumping all 65,536 bits of that 8 KiB row onto their bitlines simultaneously.#footnote[Hardware datasheets call an open DRAM row a _DRAM page_. Because operating systems also divide virtual memory into 4 KiB and 2 MiB _pages_, covered in Chapter 4, this book sticks to _row_ and _row buffer_ for DRAM hardware.]

At the bottom of the grid, 65,536 sense amplifiers amplify those faint swings in parallel, latch the digital bits, and begin driving charge back up the bitlines to refill the drained cells. Waiting for sense amplification to settle before a column command is allowed is the _row-to-column delay_, written tRCD, typically around 14 nanoseconds. Once latched, those sense amplifiers act as a fast temporary cache called the _row buffer_. The controller then sends the column offset with a _Read_ command, RD. After _column-address-strobe latency_, or CL, roughly another 14 nanoseconds, the column multiplexer streams sixteen back-to-back 4-byte transfers across a 32-bit DDR5 sub-channel, delivering one 64-byte CPU cache line in 2.5 nanoseconds at 6,400 MT/s. Shipping a single byte after nearly thirty nanoseconds of row setup would waste almost the whole trip, so DRAM always moves cache-line bursts.

What happens on the very next memory request depends on whether it lands in that same open row, as contrasted in the right panel of @fig-dram-bank. When the next address falls anywhere inside the already-latched row, you get a _row-buffer hit_. The controller skips ACT entirely and sends another RD straight to the row buffer. Because synchronous DRAM pipelines commands on a shared clock, the controller queues the next column read while the previous 64-byte burst is still moving across the pins, keeping the data bus busy without a single dead cycle.

When the next request targets a different row in that same bank, you suffer a _row conflict_. Raising a second wordline while the first is live would short two rows together on the bitlines. The controller first ensures the open row has stayed active for its minimum restoration window, tRAS, around 30 to 32 nanoseconds, so its cells finish recharging. It then issues a _Precharge_ command, PRE, closing the old wordline and resetting every bitline back to half-voltage over the _row precharge time_, tRP, roughly 14 nanoseconds. Only then can it activate the new row and read the column.#footnote[Module labels summarize these primary timings in clock cycles, such as CL46-45-45-90 on a standard DDR5-5600 stick, listing CL, tRCD, tRP, and tRAS in order. As bus clocks rose across DDR3, DDR4, and DDR5, cycle counts scaled up almost in lockstep, leaving the underlying waits around 13 to 16 ns for CL, tRCD, and tRP, and roughly 32 ns for tRAS.]

Look at the lopsided timing of a row conflict. Transferring 64 bytes across the data pins takes 2.5 nanoseconds, whereas precharging, activating, and reading a different row in the same bank costs roughly 42 nanoseconds inside the DRAM chip. That 42-nanosecond sum covers only the DRAM array itself; once a load first misses the processor's L1, L2, and L3 caches, passes through memory-controller queues, and crosses package pins and board traces in both directions, the CPU core sees the 75-nanosecond stall from Chapter 1. Two lines of arithmetic show what repeated row conflicts do to effective bandwidth on a memory sub-channel.

#envelope-calc(title: "Back of the envelope · What row conflicts do to a 25.6 GB/s sub-channel")[
  One 32-bit DDR5-6400 sub-channel peaks at `4 bytes × 6.4 GT/s = 25.6 GB/s`, moving a 64-byte cache line across the pins in *2.5 ns* when pipelined open-row hits keep the wires full. \
  If every access conflicts inside one bank, spending roughly *42 ns* on precharge, activation, and column setup before each *2.5 ns* transfer, the data pins stay busy for only `2.5 / 44.5 ≈ 5.6%` of the cycle, collapsing throughput from 25.6 GB/s down to *1.4 GB/s*.
]

To hide those internal pauses, mainstream DDR5 chips split their storage into 32 independent banks organized into 8 _bank groups_ of 4 banks each. Every bank owns its own cell grid, row decoder, and slice of the row buffer while sharing the chip's external pins. While Bank 0 spends forty nanoseconds precharging and opening a row, the controller streams bursts from open rows in other banks onto the shared data bus, issuing commands even faster when consecutive requests target separate bank groups with independent internal wiring.#footnote[Because data pins carry both reads and writes over the same bidirectional traces, reversing direction from a write back to a read requires an idle _bus turnaround_ gap, tWTR, so drivers at opposite ends do not collide. Memory controllers hold writes in a write buffer and drain them in batches rather than alternating single reads and writes.]

== Refresh, channels, and modern DDR5 and LPDDR5X

Shrinking DRAM capacitors down to pack 16 or 32 gigabits onto one die squeezed charge margins as well. Older DDR3 and DDR4 chips refreshed every cell within a 64-millisecond window, whereas DDR5 cut the retention window to 32 milliseconds at normal temperatures and 16 milliseconds when dense server modules run hot between 85 °C and 95 °C. To cover every row in time, a DDR5 memory controller issues a refresh command every 3.9 microseconds on average, or every 1.95 microseconds at high temperature, activating and restoring a batch of rows without placing data on the bus. Older standards froze an entire rank during refresh; DDR5 and LPDDR5 reduce the stall with _same-bank refresh_, refreshing one bank index per bank group while the other banks keep serving requests, though a read aimed at the refreshing bank still waits.#footnote[Extreme cell density also exposed a hardware vulnerability called _Rowhammer_. Activating and precharging one row hundreds of thousands of times within a 32 ms window can induce enough electromagnetic disturbance on neighboring wordlines to flip bits in adjacent rows the program never accessed. Modern DRAM chips and controllers track heavily hammered rows and inject protective neighbor refreshes.]

Shrinking cells also kept the internal DRAM array slow. Inside a 2026 DDR5 chip, the capacitor array still cycles at only a few hundred megahertz, barely faster than SDRAM two decades ago, because dynamic power scales as $P prop C V^2 f$. Clocking billions of high-capacitance bitlines and sense amplifiers at several gigahertz would blow past a module's power and thermal limits. Instead, each DDR generation kept the capacitor array ticking slowly, lowered supply voltage down to 1.1 V on DDR5 with voltage regulation moved onto the DIMM, and widened how many bits each pin pulls in parallel from the open row buffer into a small, fast I/O shift register at the pad.

First-generation DDR prefetched 2 bits per pin on each array cycle; DDR2 fetched 4; DDR3 and DDR4 fetched 8; and DDR5 and LPDDR5 use a _16n prefetch_, scooping 16 bits per data pin in parallel. Only the tiny pad serializers run at multi-gigahertz clocks, transferring bits on both clock edges to reach 6,400 to 8,400 or more million transfers per second, written MT/s.#footnote[Retail listings routinely call a 6,400 MT/s stick 6,400 MHz, even though double-data-rate signaling sends two bits per clock cycle, putting the I/O clock at 3,200 MHz and the internal array clock eight times lower still. Bigger numbers look better on boxes, so engineers stick to MT/s.] That widening internal prefetch explains why burst bandwidth climbed more than tenfold over twenty years while single-read latency barely moved.

Pushing 16-beat bursts across board traces past 6,400 MT/s directly shaped how 2026 modules and SoCs wire up their channels. Earlier DIMMs exposed a single 64-bit channel where an 8-beat burst moved 64 bytes. When DDR5 moved to a 16-beat burst, a 64-bit bus would have hauled 128 bytes per command, wasting half the transfer on isolated 64-byte cache misses. DDR5 therefore splits every DIMM into two independent 32-bit sub-channels with separate command buses. Sixteen 4-byte beats on one sub-channel deliver an exact 64-byte cache line while letting a single module service two independent cache misses concurrently.

High-frequency parallel buses also dislike extra connector stubs. Daisy-chaining two DIMMs onto one desktop channel causes signal reflections that force the memory controller to step transfer speeds down substantially compared to running one DIMM per channel.#footnote[Clocked unbuffered modules, called CUDIMMs, add a tiny clock-redriver chip on the stick to keep clock edges clean past 6,400 MT/s. Large servers scale capacity instead with registered RDIMMs that buffer command and address lines on the module while fanning out across eight or twelve channels per socket.] Unified-memory laptops and phones sidestep socket reflections completely by soldering LPDDR5X packages millimeters from the SoC, running 0.5 V data swings up to 8,533 or 9,600 MT/s across multiple narrow 16-bit channels that drop into deep sleep during idle microseconds.

That same push to 16-gigabit and 32-gigabit cell density created one DDR5 spec-sheet term that misleads even experienced engineers: _on-die ECC_. At current densities, manufacturing variation leaves an occasional weak cell on perfectly good dies, so every DDR5 chip computes internal check bits to fix single-bit cell errors before driving its output pins. On-die ECC is a manufacturing yield aid, not end-to-end protection. It cannot catch bits flipped on motherboard traces, and it reports zero error counts to the kernel. Production servers and databases that require protection against silent corruption still need _sideband ECC_ DIMMs, which widen each sub-channel from 32 data wires to 40 so the CPU's memory controller verifies, corrects, and logs errors all the way into processor cache.

== What main-memory physics means for software

If you do not design memory controllers or validate firmware for a living, you can forget tRCD, tRP, tRAS, and 16n prefetch ratios ten minutes from now.#footnote[Enthusiasts sometimes hand-tighten these timing registers in motherboard firmware to shave a few nanoseconds off latency. Trimming safety margins on capacitor recharge windows is also an easy way to invite intermittent single-bit corruption under load, so production machines keep validated JEDEC timings.] Everything in this chapter boils down to four behaviors your code actually feels at runtime:

1. *Main memory always transfers in 64-byte cache-line bursts.* Reading a single 4-byte integer or 1-byte flag from uncached RAM still moves a full 64-byte block across the sub-channel. Packing fields that are used together into the same 64-byte neighborhood lets one burst feed many instructions; scattering one hot field every few hundred bytes wastes over ninety percent of your memory bandwidth.
2. *Sequential access stays inside open row buffers.* Walking consecutively through memory reads straight from sense amplifiers already latched open in a 4 or 8 KiB row buffer, streaming 2.5-nanosecond bursts back to back while the controller opens the next row in an adjacent bank ahead of time.
3. *Independent requests unlock bank parallelism.* A dual-channel DDR5 desktop holds 4 sub-channels and 128 banks per rank; an eight-channel server holds 512 banks per rank, or 1,024 banks with dual-rank DIMMs. Exposing a dozen independent reads lets the controller overlap row activations across banks, whereas chasing a linked list feeds a queue of length one and leaves hundreds of banks idle.
4. *Some latency jitter comes from the hardware itself.* Periodic 3.9-microsecond refresh commands, read-to-write bus turnarounds, and background NVMe or network DMA share the same channels and banks as your threads, explaining why clean streaming loops top out around 75 to 85 percent of peak pin bandwidth and why individual reads see occasional tail spikes.

Even on an open-row hit with zero contention, going off-chip to DRAM still costs tens of nanoseconds, an eternity when a core can finish more than a dozen instructions every nanosecond. Keeping modern cores busy requires holding active instructions and hot working sets inside small banks of fast six-transistor SRAM right on the processor die, managed transparently by hardware. Chapter 3 looks at how CPU caches pull off that trick, and why small choices in data layout decide whether those caches hit ninety-nine percent of the time or thrash continuously.
