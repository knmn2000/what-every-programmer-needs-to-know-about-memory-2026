#import "../memfig.typ": *

= Main Memory

The same load instruction can read two cache lines from one DRAM module and see a threefold latency difference at the chip pins. In our reference model, an open row delivers first data about 14 ns after a column read starts. When the bank must close a different row and open the target row first, the wait at the pins reaches 42 ns.

That three-to-one gap comes straight from how DRAM cells store charge and how chips organize them into rows and banks.

== SRAM, DRAM, and the destructive read <sec-sram-dram>

Most processors use SRAM for caches and DRAM for main memory (@fig-memory-cells). An SRAM cell is fast and holds its bit as long as power stays on, but it is large. A DRAM cell is tiny, and it leaks.

#figure(
  mf-canvas(240pt, 114pt)[
    // Divider
    #place(top + left, line(start: (120pt, 4pt), end: (120pt, 110pt), stroke: (paint: mf-grid, thickness: 0.5pt, dash: (2pt, 2pt))))

    // ===== Left: 6T SRAM cell (x = 0..116) =====
    #mf-at(0pt, 0pt, box(width: 116pt, align(center, text(size: 7.8pt, weight: "bold")[6T SRAM cell])))
    #mf-at(0pt, 11pt, box(width: 116pt, align(center, text(size: 6.6pt, fill: mf-muted)[Word line (select)])))
    #place(top + left, line(start: (8pt, 21pt), end: (108pt, 21pt), stroke: 0.75pt + mf-stroke))
    #place(top + left, line(start: (14pt, 16pt), end: (14pt, 84pt), stroke: 0.75pt + mf-stroke))
    #place(top + left, line(start: (102pt, 16pt), end: (102pt, 84pt), stroke: 0.75pt + mf-stroke))

    // Left access transistor
    #mf-at(12.6pt, 52.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #mf-at(23.6pt, 19.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #place(top + left, line(start: (25pt, 21pt), end: (25pt, 47pt), stroke: 0.65pt + mf-stroke))
    #place(top + left, line(start: (20pt, 47pt), end: (30pt, 47pt), stroke: 0.9pt + mf-stroke))
    #place(top + left, line(start: (14pt, 54pt), end: (20pt, 54pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (20pt, 50pt), end: (20pt, 54pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (20pt, 50pt), end: (30pt, 50pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (30pt, 50pt), end: (30pt, 54pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (30pt, 54pt), end: (38pt, 54pt), stroke: 0.7pt + mf-stroke))

    // Right access transistor
    #mf-at(100.6pt, 52.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #mf-at(89.6pt, 19.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #place(top + left, line(start: (91pt, 21pt), end: (91pt, 47pt), stroke: 0.65pt + mf-stroke))
    #place(top + left, line(start: (86pt, 47pt), end: (96pt, 47pt), stroke: 0.9pt + mf-stroke))
    #place(top + left, line(start: (78pt, 54pt), end: (86pt, 54pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (86pt, 50pt), end: (86pt, 54pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (86pt, 50pt), end: (96pt, 50pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (96pt, 50pt), end: (96pt, 54pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (96pt, 54pt), end: (102pt, 54pt), stroke: 0.7pt + mf-stroke))

    // Cross-coupled inverter latch (4 transistors)
    #mf-at(36.6pt, 52.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #mf-at(76.6pt, 52.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #place(top + left, line(start: (38pt, 42pt), end: (38pt, 66pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (78pt, 42pt), end: (78pt, 66pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (38pt, 42pt), end: (51pt, 42pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, polygon(fill: mf-bg-neutral, stroke: 0.65pt + mf-stroke, (51pt, 36pt), (51pt, 48pt), (62pt, 42pt)))
    #mf-at(62pt, 40.3pt, circle(radius: 1.7pt, fill: white, stroke: 0.65pt + mf-stroke))
    #place(top + left, line(start: (65.4pt, 42pt), end: (78pt, 42pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (65pt, 66pt), end: (78pt, 66pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, polygon(fill: mf-bg-neutral, stroke: 0.65pt + mf-stroke, (65pt, 60pt), (65pt, 72pt), (54pt, 66pt)))
    #mf-at(50.6pt, 64.3pt, circle(radius: 1.7pt, fill: white, stroke: 0.65pt + mf-stroke))
    #place(top + left, line(start: (38pt, 66pt), end: (50.6pt, 66pt), stroke: 0.7pt + mf-stroke))

    #mf-at(16pt, 76pt, box(width: 84pt, align(center, text(size: 6.5pt)[4T latch + 2T access])))
    #mf-at(18pt, 88pt, box(width: 80pt, align(center, text(size: 6.4pt, fill: mf-muted)[Bit lines (pair)])))
    #mf-at(0pt, 102pt, box(width: 116pt, align(center, text(size: 6.5pt, style: "italic", fill: mf-muted)[Fast, large, no refresh])))

    // ===== Right: 1T1C DRAM cell (x = 124..240) =====
    #mf-at(124pt, 0pt, box(width: 116pt, align(center, text(size: 7.8pt, weight: "bold")[1T1C DRAM cell])))
    #mf-at(124pt, 11pt, box(width: 116pt, align(center, text(size: 6.6pt, fill: mf-muted)[Word line (select)])))
    #place(top + left, line(start: (132pt, 21pt), end: (232pt, 21pt), stroke: 0.75pt + mf-stroke))
    #place(top + left, line(start: (140pt, 16pt), end: (140pt, 84pt), stroke: 0.75pt + mf-stroke))

    // Single access transistor
    #mf-at(138.6pt, 41.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #mf-at(160.6pt, 19.6pt, circle(radius: 1.4pt, fill: mf-stroke, stroke: none))
    #place(top + left, line(start: (162pt, 21pt), end: (162pt, 36pt), stroke: 0.65pt + mf-stroke))
    #place(top + left, line(start: (156pt, 36pt), end: (168pt, 36pt), stroke: 0.9pt + mf-stroke))
    #place(top + left, line(start: (140pt, 43pt), end: (156pt, 43pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (156pt, 39pt), end: (156pt, 43pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (156pt, 39pt), end: (168pt, 39pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (168pt, 39pt), end: (168pt, 43pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (168pt, 43pt), end: (192pt, 43pt), stroke: 0.7pt + mf-stroke))
    #mf-at(146pt, 47pt, box(width: 32pt, align(center, text(size: 6.3pt)[1T access])))

    // ACCENTED storage capacitor (drains on read)
    #place(top + left, line(start: (192pt, 43pt), end: (192pt, 56pt), stroke: 0.85pt + mf-accent))
    #place(top + left, line(start: (182pt, 56pt), end: (202pt, 56pt), stroke: 1.5pt + mf-accent))
    #place(top + left, line(start: (182pt, 61pt), end: (202pt, 61pt), stroke: 1.5pt + mf-accent))
    #place(top + left, line(start: (192pt, 61pt), end: (192pt, 72pt), stroke: 0.85pt + mf-accent))
    #place(top + left, line(start: (186pt, 72pt), end: (198pt, 72pt), stroke: 0.8pt + mf-stroke))
    #place(top + left, line(start: (188.5pt, 74.5pt), end: (195.5pt, 74.5pt), stroke: 0.7pt + mf-stroke))
    #place(top + left, line(start: (190.8pt, 77pt), end: (193.2pt, 77pt), stroke: 0.6pt + mf-stroke))
    #mf-at(204pt, 50pt, box(width: 36pt, align(left)[
      #text(size: 6.4pt, weight: "bold", fill: mf-accent)[Capacitor]
      #linebreak()
      #text(size: 6.1pt, fill: mf-accent)[shares charge]
    ]))

    #mf-at(134pt, 88pt, box(width: 44pt, align(left, text(size: 6.4pt, fill: mf-muted)[Bit line])))
    #mf-at(124pt, 102pt, box(width: 116pt, align(center, text(size: 6.5pt, style: "italic", fill: mf-muted)[Dense, leaks, must restore])))
  ],
  kind: image,
  caption: [A six-transistor SRAM cell holds its state actively while powered, whereas a one-transistor DRAM cell stores charge on a capacitor that leaks over time and shares charge with the bit line when the row opens.],
) <fig-memory-cells>

Follow the two bit lines on the left of @fig-memory-cells. Four of the six transistors in a 6T SRAM cell form two cross-coupled inverters that reinforce each other in one of two stable states. When the word line rises, the other two, called access transistors, connect that latch to the differential pair of bit lines @drepper-2007.

Because the latch actively drives those bit lines, reading is fast and leaves the stored bit intact. The cell keeps its value for as long as power remains applied, at the cost of silicon area and standby leakage current.

A DRAM cell replaces that latch with one access transistor and one tiny capacitor (1T1C). For embedded DRAM built on a logic process, IBM's 45 nm POWER7 design needed roughly one-third the silicon area and one-fifth the standby power of 6T SRAM @ibm-power7-edram. Dedicated commodity DRAM processes trade logic compatibility for deeper trench or stacked capacitors, packing cells far tighter still and making tens or hundreds of gigabytes of RAM affordable.

Leave a DRAM row alone and its cells lose charge through the transistor within tens of milliseconds, so every cell must be periodically read and rewritten, a cycle called _refresh_.

Reading a DRAM cell also destroys the stored state in the capacitor. Because the capacitor is tiny compared with the long bit line running past it, opening the access transistor shares charge with the bit line and shifts its voltage by only a fraction of a volt @chang-dram-2016.

A _sense amplifier_ at the end of the bit line catches that faint shift, amplifies it to a clean logic 0 or 1, and immediately restores the cell to its original level while the row stays open. Moving and settling that analog charge takes tens of nanoseconds, which is why DRAM latency has barely budged even as chip density multiplied.

== Banks, bank groups, and row-buffer timing <sec-banks-bank-groups>

Inside a DRAM chip, cells sit in two-dimensional grids called _banks_. Picture each bank as a filing cabinet that can hold only one drawer open at a time. Raising one word line pulls open a whole row at once, copying all of its bits into the bank's strip of sense amplifiers, called the _row buffer_.#footnote[DRAM data sheets call an open row a _page_. This monograph reserves _page_ for virtual memory (@sec-private-address-space) and calls a DRAM array row a _row_.] Keeping every row open at once would require dedicated sense amplifiers for every word line, wiping out DRAM's density advantage over SRAM.

How long you wait at the DRAM pins therefore depends on which row the previous request left open (@fig-dram-timing). Suppose your next read targets row B.

If row B is already open, you have a _row hit_. The controller issues only a column read, and first data arrives after `tCL`, 14 ns in our model.

If no row is open in the bank, the controller activates row B first so the sense amplifiers read and restore the cells, then issues the column read after `tRCD`. The wait is `tRCD + tCL = 28 ns`.

If row A is open instead, the request for row B causes a _row conflict_. In @fig-dram-timing, look for `PRE` before `ACT`: the controller must precharge the bank to close row A and equalize the bit lines (`tRP`), activate row B (`tRCD`), and finally read the column (`tCL`), waiting `14 + 14 + 14 = 42 ns` before data begins moving.#footnote[Actual DDR5-5600B (46-45-45 at 2,800 MHz, about 16.4 ns per stage and about 48.6 ns for a conflict) and DDR5-6400B (52-52-52 at 3,200 MHz, about 16.25 ns per stage) speed bins run roughly 16% above our clean 14 ns and 42 ns reference-model timings @micron-ddr5-core.]

#figure(
  mf-canvas(504pt, 112pt)[
    // Vertical grid markers
    #for gx in (58pt, 130pt, 178pt, 250pt, 322pt, 394pt, 422pt, 494pt) {
      place(top + left, line(start: (gx, 13pt), end: (gx, 88pt), stroke: (paint: mf-grid, thickness: 0.4pt, dash: (2pt, 2pt))))
    }

    // Section headers
    #mf-at(58pt, 0pt, box(width: 120pt, align(center, text(size: 7.2pt, weight: "bold")[Row hits (BG0 + BG1)])))
    #mf-at(178pt, 0pt, box(width: 216pt, align(center, text(size: 7.2pt, weight: "bold", fill: mf-accent)[Row conflict in same bank (BG0)])))
    #mf-at(388pt, 0pt, box(width: 40pt, align(center, text(size: 7pt, weight: "bold")[Burst])))

    // Lane labels
    #mf-at(2pt, 21pt, text(size: 7.2pt, weight: "bold")[Command])
    #mf-at(2pt, 47pt, text(size: 7.2pt, weight: "bold")[Row buffer])
    #mf-at(2pt, 73pt, text(size: 7.2pt, weight: "bold")[Data bus])

    // Baselines
    #place(top + left, line(start: (54pt, 25pt), end: (498pt, 25pt), stroke: 0.55pt + mf-stroke))
    #place(top + left, line(start: (54pt, 51pt), end: (498pt, 51pt), stroke: 0.55pt + mf-stroke))
    #place(top + left, line(start: (54pt, 77pt), end: (178pt, 77pt), stroke: 0.55pt + mf-stroke))
    #place(top + left, line(start: (394pt, 77pt), end: (498pt, 77pt), stroke: 0.55pt + mf-stroke))

    // Command boxes
    #mf-at(58pt, 17pt, mf-node(28pt, 16pt, [RD0], neutral: true, font-size: 6.6pt))
    #mf-at(90pt, 17pt, mf-node(28pt, 16pt, [RD1], neutral: true, font-size: 6.6pt))
    #mf-at(178pt, 17pt, mf-node(52pt, 16pt, [PRE (close)], accent: true, font-size: 6.5pt))
    #mf-at(250pt, 17pt, mf-node(52pt, 16pt, [ACT (open)], accent: true, font-size: 6.5pt))
    #mf-at(322pt, 17pt, mf-node(34pt, 16pt, [RD2], neutral: true, font-size: 6.6pt))

    // Row buffer state
    #mf-at(58pt, 43pt, mf-node(120pt, 16pt, [Row A open], font-size: 6.8pt))
    #mf-at(178pt, 43pt, rect(width: 144pt, height: 16pt, fill: mf-accent-fill, stroke: 0.6pt + mf-accent, align(center + horizon, text(size: 6.6pt, style: "italic", fill: mf-accent)[precharging & activating Row B])))
    #mf-at(322pt, 43pt, mf-node(172pt, 16pt, [Row B open], font-size: 6.8pt))

    // Data bus
    #mf-at(130pt, 69pt, mf-node(24pt, 16pt, [64 B], neutral: true, font-size: 6.4pt))
    #mf-at(154pt, 69pt, mf-node(24pt, 16pt, [64 B], neutral: true, font-size: 6.4pt))
    #mf-at(178pt, 69pt, rect(width: 216pt, height: 16pt, fill: mf-bg-white, stroke: (paint: mf-accent, thickness: 0.45pt, dash: (2pt, 2pt)), align(center + horizon, text(size: 6.6pt, style: "italic", fill: mf-accent)[data bus idle ≈42 ns if no other bank serves])))
    #mf-at(394pt, 69pt, mf-node(28pt, 16pt, [64 B], neutral: true, font-size: 6.4pt))

    // Bottom duration markers
    #mf-ortho(58pt, 94pt, 130pt, 94pt, arrow: "both")
    #mf-at(58pt, 98pt, box(width: 72pt, align(center, text(size: 6.5pt)[tCL ≈ 14 ns])))
    #mf-ortho(178pt, 94pt, 250pt, 94pt, arrow: "both", accent: true)
    #mf-at(178pt, 98pt, box(width: 72pt, align(center, text(size: 6.5pt, weight: "bold", fill: mf-accent)[tRP ≈ 14 ns])))
    #mf-ortho(250pt, 94pt, 322pt, 94pt, arrow: "both", accent: true)
    #mf-at(250pt, 98pt, box(width: 72pt, align(center, text(size: 6.5pt, weight: "bold", fill: mf-accent)[tRCD ≈ 14 ns])))
    #mf-ortho(322pt, 94pt, 394pt, 94pt, arrow: "both")
    #mf-at(322pt, 98pt, box(width: 72pt, align(center, text(size: 6.5pt)[tCL ≈ 14 ns])))
  ],
  kind: image,
  scope: "parent",
  placement: top,
  caption: [Reference DRAM command timeline showing back-to-back row hits across bank groups followed by a 42 ns row conflict in one bank (burst widths not to scale).],
) <fig-dram-timing>

To hide those activation delays and keep data pins busy, standard DDR5 `x8` modules pack 32 independent banks into every 32-bit sub-channel, arranged as 8 _bank groups_ of 4 banks each (@fig-ddr5-hierarchy). While one bank closes a row and opens another, the rest can serve bursts. Four `x8` chips operate in lockstep so activating one row opens 4 KiB across the sub-channel, and reading 16 transfers at 4 bytes each returns one 64-byte cache line per burst:#footnote[Specifically, 16 Gb DDR5 `x8` devices (four in lockstep per 32-bit sub-channel) and `x4` devices organize 32 banks into 8 bank groups with 1 KiB rows per chip; `x16` chips trade bank parallelism for wider pins and provide 4 bank groups of 4 banks (16 banks total) with 2 KiB rows @micron-ddr5-core.]

$ 16 "transfers" times 4 "bytes" = 64 "bytes" $

#figure(
  mf-canvas(240pt, 134pt)[
    // Top title
    #mf-at(0pt, 0pt, box(width: 240pt, align(center, text(size: 7.4pt, weight: "bold")[One 32-bit DDR5 sub-channel (four x8 chips, 4 KiB open row)])))

    // Row of 8 Bank Groups (BG0..BG3 on row 1, BG4..BG7 on row 2, each with 4 banks)
    #for g in range(8) {
      let col = calc.rem(g, 4)
      let row = int(g / 4)
      let gx = 4pt + col * 59pt
      let gy = 14pt + row * 40pt
      let is-active-g = g == 4
      mf-at(gx, gy, rect(
        width: 55pt,
        height: 34pt,
        inset: 0pt,
        fill: mf-bg-white,
        stroke: (paint: if is-active-g { mf-accent } else { mf-stroke }, thickness: if is-active-g { 0.8pt } else { 0.55pt }),
      )[
        #mf-at(0pt, 1pt, box(width: 55pt, align(center, text(size: 6.4pt, weight: "bold", fill: if is-active-g { mf-accent } else { mf-stroke })[BG#g])))
        #for b in range(4) {
          let bx = 2.5pt + b * 12.8pt
          let is-open = is-active-g and b == 1
          mf-at(bx, 11pt, rect(
            width: 11.2pt,
            height: 20pt,
            inset: 0pt,
            fill: if is-open { mf-accent-fill } else { mf-bg-neutral },
            stroke: (paint: if is-open { mf-accent } else { mf-stroke }, thickness: 0.45pt),
            align(center + horizon)[
              #text(size: 5.5pt, weight: if is-open { "bold" } else { "regular" }, fill: if is-open { mf-accent } else { mf-muted })[B#b]
            ],
          ))
        }
      ])
    }

    // Open-row detail callout & bus below (clean drop from BG4 Bank 1, zero crossings)
    #mf-ortho(25pt, 88pt, 25pt, 98pt, arrow: true, accent: true)
    #mf-at(4pt, 98pt, mf-node(112pt, 22pt, [Active 4 KiB Row Buffer], sub: [BG4 · Bank 1 serves 64 B burst], accent: true, font-size: 7pt))
    #mf-at(124pt, 98pt, mf-node(112pt, 22pt, [32-bit Sub-Channel Bus], sub: [16 beats × 4 B = 64 B line], neutral: true, font-size: 7pt))
    #mf-ortho(116pt, 109pt, 124pt, 109pt, arrow: "both", accent: true)
    #mf-at(0pt, 124pt, box(width: 240pt, align(center, text(size: 6.4pt, fill: mf-muted)[32 banks total (8 groups × 4 banks); each bank holds one open row at a time])))
  ],
  kind: image,
  caption: [A 32-bit DDR5 sub-channel built from four 16 Gb `x8` devices organizes 32 banks into 8 bank groups of 4, with one 4 KiB open row per bank.],
) <fig-ddr5-hierarchy>

Suppose every read you issue on a DDR5-6400 module is a row hit. As long as successive reads target _different_ bank groups, one can start every `tCCD_S = 8` clock cycles, sustaining #box[25.6 GB/s] per sub-channel @micron-ddr5-core.#footnote[At double data rate, DDR5-5600 runs a 2,800 MHz clock (8 clocks = 2.86 ns) and DDR5-6400 runs a 3,200 MHz clock (8 clocks = 2.5 ns); a full DIMM pairs two 32-bit sub-channels for twice the sub-channel bandwidth @micron-ddr5-core.]

Now move the second read into the _same_ bank group, even to a different bank inside it. Both reads still hit open rows, yet the second command can't start until `tCCD_L = max(8 clocks, 5 ns)` after the first, which is 16 clocks on DDR5-6400 and doubles the minimum command spacing from 2.5 ns to 5 ns. Issuing 64 bytes every 5 ns caps a single bank group at #box[12.8 GB/s], cutting the sub-channel in half @micron-ddr5-core.

On DDR5-5600, 14 clocks also take 5 ns, so buying the faster module saves no time between consecutive reads inside one bank group. A single DDR5-5600 bank group hits the same #box[12.8 GB/s] cap against #box[22.4 GB/s] across groups, leaving over 40 percent of the sub-channel idle @micron-ddr5-core.

For an ordinary array scan, the memory controller chooses the bank group from the physical address. It keeps a sequential stream from getting trapped in one group by hashing physical address bits across channels, sub-channels, bank groups, and banks, turning contiguous scans into parallel bursts across dozens of open banks @bakhvalov-2024 @intel-opt.

The rate printed on a DDR5 module is an interleaved read-only burst ceiling that only well-distributed traffic with open rows can reach; real workloads also pay for write-to-read turnarounds, row conflicts, and refresh. Plan from measured sustained bandwidth, treat the printed rate as an upper bound, and focus your code on contiguous access while leaving bank-group selection to the controller's address hash.

A row conflict takes 42 ns at the DRAM pins, yet our reference model charges 75 ns for a load that reaches DRAM. Our model adds 33 ns for L1, L2, and L3 misses, queuing in the memory controller, and the round trip across the package and circuit board. End to end, a DRAM row hit completes in 47 ns and a row conflict completes in 75 ns.

== Refresh, sub-channels, and error correction <sec-refresh-ecc>

One all-bank refresh blocks a rank built from 16 Gb `x8` DDR5 devices for 295 ns. A 40 µs tail-latency spike in an application trace lasts more than 135 times as long, so a single refresh can't account for it.

Because DRAM capacitors leak, DDR5 cells require refresh within 32 ms at normal operating temperatures from 0 to 85°C, halving to 16 ms above 85°C @micron-ddr5-core. Rather than freezing memory for milliseconds at once, the controller issues short refresh commands at regular intervals (@tab-refresh).

On a rank built from 16 Gb `x8` devices at 0 to 85°C, all-bank refresh (`REFab`) fires every 3.9 µs on average and blocks all 32 banks for `tRFC1 = 295 ns`, occupying about 7.6 percent of rank time @micron-ddr5-core. Fine-granularity same-bank refresh (`REFsb`) fires every 487.5 ns yet blocks only one bank per group, 8 of 32 banks, for `tRFCsb = 130 ns`, leaving the other 24 banks free to serve loads.#footnote[On 24 Gb and 32 Gb dies, `tRFC1` rises to 410 ns (10.5 percent of rank time) and `tRFCsb` rises to 190 ns @micron-ddr5-core. Repeatedly activating one row tens of thousands of times between refreshes can also disturb charge in adjacent rows, a failure mode called _Rowhammer_ that modern DDR5 devices mitigate with refresh-management tracking.]

#figure(
  {
    set text(size: 8.4pt)
    set par(justify: false, leading: 0.42em)
    table(
      columns: (auto, auto, auto, auto),
      align: (left, right, right, right),
      stroke: none,
      inset: (x: 3.5pt, y: 3pt),
      table.hline(stroke: 0.6pt + mf-stroke),
      table.header([Mode (16 Gb `x8`)], [Interval], [Blocked], [Banks]),
      table.hline(stroke: 0.4pt + mf-stroke),
      [`REFab`, 0–85°C], [3.9 µs], [295 ns], [32 / 32],
      [`REFab`, >85–95°C], [1.95 µs], [295 ns], [32 / 32],
      [`REFsb`, 0–85°C], [487.5 ns], [130 ns], [8 / 32],
      [`REFsb`, >85–95°C], [243.75 ns], [130 ns], [8 / 32],
      table.hline(stroke: 0.6pt + mf-stroke),
    )
  },
  kind: table,
  caption: [Published DDR5 refresh parameters for a 16 Gb `x8` device @micron-ddr5-core. On 24 Gb and 32 Gb dies, `tRFC1` increases to 410 ns and `tRFCsb` to 190 ns.],
) <tab-refresh>

Controllers can postpone several refreshes and issue them as a group, which lengthens an individual pause without adding refresh work. Each refresh still blocks the rank for well under a microsecond, so treat refresh as a steady bandwidth tax. When your trace shows 20 to 100 µs stalls, check page faults, kernel memory reclaim, and thread scheduling first.

On an older 64-bit channel, doubling the burst length to 16 transfers to sustain high data rates would move 128 bytes per read, fetching twice as much data as a 64-byte cache line. Splitting each DDR5 module into two independent 32-bit sub-channels lets each 16-beat burst deliver exactly one 64-byte line, and it lets one module serve two independent requests at once.

Stored bits also flip occasionally from radiation or weak cells, so DRAM designs add error-correcting codes (ECC) to detect and repair corrupted words. Every DDR5 chip includes _on-die ECC_, keeping 8 internal parity bits for every 128 data bits inside the silicon array @micron-ddr5-core. If every DDR5 chip already repairs bit flips internally, why do servers still buy ECC modules?

On an ordinary read, the chip corrects a single flipped bit before driving the pins, and the CPU and operating system receive no per-read report.#footnote[Separate DDR5 Error Check and Scrub commands can tally thresholded internal errors in mode registers, but ordinary reads stay silent @micron-ddr5-core.] That correction protects the factory's die yield, not your data path, leaving the memory bus, connector, and controller completely uncovered.

End-to-end protection requires _side-band ECC_ modules paired with a controller and platform that check and report errors. Side-band ECC widens each 32-bit sub-channel with extra check wires; the memory controller generates check bits on writes and checks them on reads.#footnote[Server DDR5 platforms widen each 32-bit sub-channel to 36 or 40 bits to carry side-band check bits and expose controller error logs through subsystems such as Linux Error Detection and Correction (EDAC) @amd-ppr.] Depending on platform capability, the controller corrects single-bit errors or wider chip faults, raises a machine-check or platform containment signal on uncorrectable corruption, and logs error counts for the operating system. If silent corruption would cost you money or corrupt durable state, buy side-band ECC modules on a platform that logs their errors.

Even when the controller spreads your bursts across all 32 banks and every read finds its row open, each one still costs about 47 ns end to end, nearly 190 cycles on a 4 GHz core. Keeping a modern processor fed depends on hiding almost all of those trips inside on-chip SRAM caches (@sec-cache-hierarchy). Inside L1, one geometric rule decides whether 576 bytes of hot data stay resident or miss on every pass (@sec-vipt-strides).
