#import "../template.typ": (
  ink, ink-muted, rule-black, rule-mid, rule-muted,
  mp-cpu, mp-cache, mp-ctrl, mp-pastel-green, mp-pastel-tan, mp-pastel-blue, mp-pastel-purple, mp-red,
  mp-block, mp-harrow, mp-varrow, mp-head, ckt-dot, ckt-ground, wf-hex, wf-clock,
)

= Main Memory

Before we examine CPU caches and software data layouts, it helps to look inside physical RAM chips and the protocol that connects them to the memory controller. The following subsections examine storage cells at a logic level and trace how modern DRAM organizes rows, banks, and high-speed buses. These details matter because they explain why access order changes sustained memory throughput by more than an order of magnitude. Readers eager to move directly to software-visible rules can skim the cell-level conclusions after the SRAM and DRAM comparison and jump ahead to the closing summary on what main-memory physics means for software.

== Why Computers Use Both SRAM and DRAM

Many RAM technologies have come and gone over the history of computing, most of which have been obsolete for decades. Modern general-purpose machines rely on two volatile technologies side by side: static RAM (SRAM) inside the processor package and dynamic RAM (DRAM) on the main-memory channels. SRAM is much faster and requires a simpler access interface. Why not build all main memory out of SRAM? The obstacle that forces machines into a multi-tier memory hierarchy is cost per bit, both in silicon die area and in continuous static power. Looking at a single bit of storage in each technology shows where both differences come from.

=== Static RAM

Figure 2.1 shows the structure of a standard six-transistor (6-T) SRAM cell used in on-chip caches. The storage core consists of four transistors, $M_1$ through $M_4$, wired as two cross-coupled CMOS inverters ($M_1, M_2$ on the left leg and $M_3, M_4$ on the right leg, powered between $V_"dd"$ and ground). The output of each inverter drives the gate input of the other, creating two stable electrical states representing logical 0 and logical 1. As long as supply voltage on $V_"dd"$ remains present, the two inverters reinforce one another and hold their state indefinitely.

#figure(
  align(center)[
    #box(width: 204pt, height: 140pt)[
      #set text(font: "Libertinus Serif", size: 8pt, fill: ink)
      // Wordline WL across top
      #place(top + left, dx: 12pt, dy: 14pt, line(end: (180pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 96pt, dy: 2pt, text(weight: "bold")[WL])

      // Vertical Bitlines BL and BL-bar
      #place(top + left, dx: 24pt, dy: 10pt, line(end: (0pt, 118pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: 180pt, dy: 10pt, line(end: (0pt, 118pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: 6pt, dy: 118pt, text(weight: "bold")[BL])
      #place(top + left, dx: 185pt, dy: 117pt, text(weight: "bold")[#overline[BL]])

      // Vdd supply bar in center top (generous clearance below WL)
      #place(top + left, dx: 88pt, dy: 30pt, line(end: (28pt, 0pt), stroke: 0.85pt + rule-black))
      #place(top + left, dx: 102pt, dy: 30pt, line(end: (0pt, 7pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 95pt, dy: 18.5pt, text(size: 7.6pt, weight: "bold")[$V_"dd"$])
      #place(top + left, dx: 72pt, dy: 37pt, line(end: (60pt, 0pt), stroke: 0.75pt + rule-black))
      #ckt-dot(102pt, 37pt, r: 1.4pt)

      // Left inverter leg (x = 72pt, gates facing inward toward center): M2 (PMOS top) & M1 (NMOS bottom)
      #place(top + left, dx: 72pt, dy: 37pt, line(end: (0pt, 8pt), stroke: 0.75pt + rule-black))
      // M2 PMOS
      #place(top + left, dx: 72pt, dy: 45pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 78pt, dy: 45pt, line(end: (0pt, 13pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 72pt, dy: 58pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 81pt, dy: 45pt, line(end: (0pt, 13pt), stroke: 0.85pt + rule-black))
      #place(top + left, dx: 81.3pt, dy: 49.5pt, circle(radius: 2pt, stroke: 0.65pt + rule-black, fill: white))
      #place(top + left, dx: 56pt, dy: 45pt, text(size: 7.4pt)[$M_2$])

      // Left internal node Q (x = 72pt, y = 58..82)
      #place(top + left, dx: 72pt, dy: 58pt, line(end: (0pt, 24pt), stroke: 0.75pt + rule-black))

      // M1 NMOS
      #place(top + left, dx: 72pt, dy: 82pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 78pt, dy: 82pt, line(end: (0pt, 13pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 72pt, dy: 95pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 81pt, dy: 82pt, line(end: (0pt, 13pt), stroke: 0.85pt + rule-black))
      #place(top + left, dx: 56pt, dy: 83pt, text(size: 7.4pt)[$M_1$])
      #place(top + left, dx: 72pt, dy: 95pt, line(end: (0pt, 10pt), stroke: 0.75pt + rule-black))

      // Left inward gate bus (x = 85.3pt)
      #place(top + left, dx: 85.3pt, dy: 51.5pt, line(end: (0pt, 37pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: 81pt, dy: 88.5pt, line(end: (4.3pt, 0pt), stroke: 0.7pt + rule-black))

      // Right inverter leg (x = 132pt, gates facing inward toward center): M4 (PMOS top) & M3 (NMOS bottom)
      #place(top + left, dx: 132pt, dy: 37pt, line(end: (0pt, 8pt), stroke: 0.75pt + rule-black))
      // M4 PMOS
      #place(top + left, dx: 126pt, dy: 45pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 126pt, dy: 45pt, line(end: (0pt, 13pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 126pt, dy: 58pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 123pt, dy: 45pt, line(end: (0pt, 13pt), stroke: 0.85pt + rule-black))
      #place(top + left, dx: 118.7pt, dy: 49.5pt, circle(radius: 2pt, stroke: 0.65pt + rule-black, fill: white))
      #place(top + left, dx: 136pt, dy: 45pt, text(size: 7.4pt)[$M_4$])

      // Right internal node Q-bar (x = 132pt, y = 58..82)
      #place(top + left, dx: 132pt, dy: 58pt, line(end: (0pt, 24pt), stroke: 0.75pt + rule-black))

      // M3 NMOS
      #place(top + left, dx: 126pt, dy: 82pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 126pt, dy: 82pt, line(end: (0pt, 13pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 126pt, dy: 95pt, line(end: (6pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 123pt, dy: 82pt, line(end: (0pt, 13pt), stroke: 0.85pt + rule-black))
      #place(top + left, dx: 136pt, dy: 83pt, text(size: 7.4pt)[$M_3$])
      #place(top + left, dx: 132pt, dy: 95pt, line(end: (0pt, 10pt), stroke: 0.75pt + rule-black))

      // Right inward gate bus (x = 118.7pt)
      #place(top + left, dx: 118.7pt, dy: 51.5pt, line(end: (0pt, 37pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: 118.7pt, dy: 88.5pt, line(end: (4.3pt, 0pt), stroke: 0.7pt + rule-black))

      // Cross-coupling wires inside center cavity (left node Q -> right gates; right node Q-bar -> left gates)
      #ckt-dot(72pt, 65pt)
      #place(top + left, dx: 72pt, dy: 65pt, line(end: (46.7pt, 0pt), stroke: 0.65pt + rule-black))
      #ckt-dot(118.7pt, 65pt, r: 1.4pt)

      #ckt-dot(132pt, 75pt)
      #place(top + left, dx: 85.3pt, dy: 75pt, line(end: (46.7pt, 0pt), stroke: 0.65pt + rule-black))
      #ckt-dot(85.3pt, 75pt, r: 1.4pt)

      // Bottom ground rail & 3-bar ground
      #place(top + left, dx: 72pt, dy: 105pt, line(end: (60pt, 0pt), stroke: 0.75pt + rule-black))
      #ckt-dot(102pt, 105pt, r: 1.4pt)
      #place(top + left, dx: 102pt, dy: 105pt, line(end: (0pt, 9pt), stroke: 0.75pt + rule-black))
      #ckt-ground(102pt, 114pt)

      // Access transistor M5 (outer left: BL x=24 straight to node Q x=72 at y=70, zero gate-bus crossings)
      #ckt-dot(24pt, 70pt)
      #ckt-dot(72pt, 70pt)
      #place(top + left, dx: 24pt, dy: 70pt, line(end: (17pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 41pt, dy: 65pt, line(end: (0pt, 5pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 41pt, dy: 65pt, line(end: (12pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 53pt, dy: 65pt, line(end: (0pt, 5pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 41pt, dy: 62pt, line(end: (12pt, 0pt), stroke: 0.85pt + rule-black))
      #place(top + left, dx: 53pt, dy: 70pt, line(end: (19pt, 0pt), stroke: 0.75pt + rule-black))
      #ckt-dot(47pt, 14pt)
      #place(top + left, dx: 47pt, dy: 14pt, line(end: (0pt, 48pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: 41pt, dy: 73pt, text(size: 7.4pt)[$M_5$])

      // Access transistor M6 (outer right: node Q-bar x=132 straight to BL-bar x=180 at y=70, zero crossings)
      #ckt-dot(132pt, 70pt)
      #ckt-dot(180pt, 70pt)
      #place(top + left, dx: 132pt, dy: 70pt, line(end: (19pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 151pt, dy: 65pt, line(end: (0pt, 5pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 151pt, dy: 65pt, line(end: (12pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 163pt, dy: 65pt, line(end: (0pt, 5pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 151pt, dy: 62pt, line(end: (12pt, 0pt), stroke: 0.85pt + rule-black))
      #place(top + left, dx: 163pt, dy: 70pt, line(end: (17pt, 0pt), stroke: 0.75pt + rule-black))
      #ckt-dot(157pt, 14pt)
      #place(top + left, dx: 157pt, dy: 14pt, line(end: (0pt, 48pt), stroke: 0.7pt + rule-black))
      #place(top + left, dx: 151pt, dy: 73pt, text(size: 7.4pt)[$M_6$])
    ]
  ],
  kind: image,
  caption: [6-T Static RAM Cell],
) <fig-sram-cell>

Two access transistors, $M_5$ and $M_6$, isolate the cell from the vertical bitlines $"BL"$ and $overline("BL")$ while the horizontal wordline $"WL"$ is low. Raising $"WL"$ switches $M_5$ and $M_6$ on, allowing the active transistors inside the cell to drive $"BL"$ and $overline("BL")$ apart immediately for a sub-nanosecond read. To overwrite the bit, stronger outside write drivers force the desired complementary voltages onto $"BL"$ and $overline("BL")$ while $"WL"$ is raised, flipping the latch. For the discussion that follows, four properties of SRAM matter:

- one cell requires six transistors (plus power, ground, and dual bitline wires),
- maintaining the stored bit requires continuous supply power,
- the cell state becomes readable almost immediately as a sharp digital signal once $"WL"$ rises, and
- the latched state is stable, so no periodic refresh cycles are required.

=== Dynamic RAM

Dynamic RAM drops the powered latch in favor of a simpler cell. Figure 2.2 shows the standard one-transistor, one-capacitor (1-T) DRAM cell. Each bit is stored as an electric charge in the microscopic capacitor $C$, guarded by a single access transistor $M$.#footnote[Some DRAM sub-arrays invert logical 1 and 0 on half of their sub-arrays so differential bitlines stay electrically symmetric, a circuit detail hidden behind the sense amplifiers.] Raising the access wordline $"WL"$ switches $M$ on and connects $C$ to the vertical data bitline $"BL"$. Writing a bit drives $"BL"$ high or low while holding $"WL"$ open long enough to charge or drain the capacitor.

#figure(
  align(center)[
    #box(width: 156pt, height: 88pt)[
      #set text(font: "Libertinus Serif", size: 8.2pt, fill: ink)
      // Vertical Bitline BL on left
      #place(top + left, dx: 28pt, dy: 6pt, line(end: (0pt, 74pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: 10pt, dy: 38pt, text(weight: "bold")[BL])

      // Horizontal Wordline WL on top
      #place(top + left, dx: 20pt, dy: 16pt, line(end: (116pt, 0pt), stroke: 0.8pt + rule-black))
      #place(top + left, dx: 69pt, dy: 3pt, text(weight: "bold")[WL])

      // Gate drop from WL to M
      #ckt-dot(76pt, 16pt)
      #place(top + left, dx: 76pt, dy: 16pt, line(end: (0pt, 17pt), stroke: 0.75pt + rule-black))

      // Transistor M connecting BL (28, 42) to Capacitor node (116, 42)
      #ckt-dot(28pt, 42pt)
      #place(top + left, dx: 28pt, dy: 42pt, line(end: (40pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 68pt, dy: 36pt, line(end: (0pt, 6pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 68pt, dy: 36pt, line(end: (16pt, 0pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 84pt, dy: 36pt, line(end: (0pt, 6pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 68pt, dy: 33pt, line(end: (16pt, 0pt), stroke: 0.9pt + rule-black))
      #place(top + left, dx: 72pt, dy: 45pt, text(weight: "bold")[M])
      #place(top + left, dx: 84pt, dy: 42pt, line(end: (32pt, 0pt), stroke: 0.75pt + rule-black))

      // Parallel-plate Capacitor C at x = 116pt
      #place(top + left, dx: 116pt, dy: 42pt, line(end: (0pt, 13pt), stroke: 0.75pt + rule-black))
      #place(top + left, dx: 106pt, dy: 55pt, line(end: (20pt, 0pt), stroke: 1.4pt + rule-black))
      #place(top + left, dx: 106pt, dy: 59.5pt, line(end: (20pt, 0pt), stroke: 1.4pt + rule-black))
      #place(top + left, dx: 130pt, dy: 51pt, text(weight: "bold")[C])
      #place(top + left, dx: 116pt, dy: 59.5pt, line(end: (0pt, 12pt), stroke: 0.75pt + rule-black))
      #ckt-ground(116pt, 71.5pt)
    ]
  ],
  kind: image,
  caption: [1-T Dynamic RAM Cell],
) <fig-dram-cell>

Etching one transistor and one vertical capacitor per bit packs sixteen billion or more cells onto an inexpensive DRAM die, at the price of four physical complications.

First, to fit billions of cells on one die, each capacitor has a capacitance in the femtofarad range and holds only a few tens of thousands of electrons when charged. Electrons leak across the microscopic transistor and insulator within tens of milliseconds. To prevent data loss, the memory controller must periodically pause normal traffic and refresh every row before charge decays.

Second, that tiny stored charge cannot drive downstream logic directly. When $"WL"$ opens $M$, the cell shares its charge with a long vertical bitline wired to thousands of sibling cells. Because the bitline has much larger capacitance than the cell, a charged or discharged capacitor nudges a half-voltage bitline up or down by only a few dozen millivolts. A differential _sense amplifier_ at the end of the bitline must detect that millivolt swing and amplify it to a full logical 0 or 1.

Third, reading a DRAM cell is destructive: dumping charge onto the bitline depletes the capacitor. Every read operation must immediately feed the output of the sense amplifier back up the bitline to recharge the cell before the wordline closes, costing both energy and time.

Fourth, charging and draining a capacitor through a resistive path is not instantaneous. Charge follows exponential $R C$ settling curves:

$ Q_"charge" (t) = Q_0 (1 - e^(-t / (R C))) $
$ Q_"discharge" (t) = Q_0 e^(-t / (R C)) $

where $Q_0$ is full capacitor charge and the time constant $R C$ is path resistance multiplied by cell capacitance. Because the signal reaching the sense amplifier rises and falls gradually rather than as a sharp rectangle, DRAM access protocols enforce conservative timing margins before a read output can be sampled or a write wordline closed.

=== Conclusions

You do not need to memorize the transistor wiring above to follow the rest of this paper. Four conclusions carry forward:

- area and static power explain why main memory is built from DRAM rather than SRAM,
- every DRAM read drains its cell capacitor and must wait on analog sense amplification and restoration,
- DRAM cells leak charge continuously and require periodic refresh pauses, and
- packing billions of cells onto separate DRAM chips requires careful addressing to keep pin counts affordable.

== Rows, Columns, Banks, and Bursts

A program references memory through a virtual address, which the processor translates into a physical address before the memory controller selects the target DRAM chip and cell. Selecting billions of cells individually with flat wiring is unworkable. A single 16 Gbit x8 DRAM chip ($2^34$ bits, or 2 GiB) holds $2^31$ byte locations. Addressing those locations in one flat one-dimensional array would require a 31-to-$2^31$ demultiplexer driving over two billion select lines across the die, plus 31 dedicated address pins routed at matched lengths to every module.

Commodity DRAM solves both scaling problems at once. Internally, cells are split across independent _banks_ of two-dimensional grids: in a 16 Gbit x8 DDR5 chip, 32 banks each hold 65,536 rows by 1,024 byte columns (1 KiB per chip row), replacing billions of select wires with compact 16-bit row and 10-bit column decoders. Externally, the controller multiplexes the address in two phases over shared command/address pins, transmitting the row address first and the column offset second to cut address pin count roughly in half.

Because a single commercial DRAM chip exposes only 4, 8, or 16 data pins (x4, x8, or x16), modules wire several identical chips in parallel to form a _rank_. All chips in a rank receive the same command and address signals in lockstep while each supplies its own slice of every data transfer. Four x8 chips across a 32-bit DDR5 sub-channel open four 1 KiB slices together as one 4 KiB logical row; eight x4 server chips open an 8 KiB logical row.

#figure(
  align(center)[
    #box(width: 214pt, height: 152pt)[
      #set text(font: "Libertinus Serif", size: 7.4pt, fill: ink)
      // Row address arrows r0, r1 entering Row Decoder
      #mp-harrow(14pt, 40pt, 30pt, both: false, head: 3.5pt)
      #mp-harrow(14pt, 56pt, 30pt, both: false, head: 3.5pt)
      #place(top + left, dx: 2pt, dy: 34pt, text(size: 7.4pt)[$r_0$])
      #place(top + left, dx: 2pt, dy: 50pt, text(size: 7.4pt)[$r_k$])

      // Vertical Row Decoder bar (pastel green, matching Fig 2.7 aesthetic)
      #place(
        top + left,
        dx: 30pt,
        dy: 10pt,
        rect(
          width: 22pt,
          height: 86pt,
          fill: mp-pastel-green,
          stroke: 0.6pt + rule-black,
          align(center + horizon, rotate(-90deg, reflow: true, text(weight: "bold", size: 7.6pt)[Row Decoder])),
        ),
      )

      // 3x3 DRAM cell matrix (wordlines at y = 24, 52, 80; bitlines at x = 82, 126, 170)
      #for ry in (24pt, 52pt, 80pt) {
        let is-act = ry == 52pt
        place(
          top + left,
          dx: 52pt,
          dy: ry,
          line(end: (142pt, 0pt), stroke: (if is-act { 1.1pt + mp-red } else { 0.65pt + rule-black })),
        )
      }
      #for cx in (82pt, 126pt, 170pt) {
        place(top + left, dx: cx, dy: 12pt, line(end: (0pt, 88pt), stroke: 0.65pt + rule-black))
      }

      // Draw mini 1T1C cell at each of the 9 intersections
      #for ry in (24pt, 52pt, 80pt) {
        for cx in (82pt, 126pt, 170pt) {
          // Gate drop from wordline (cx+7, ry -> ry+4.3)
          place(top + left, dx: cx + 7pt, dy: ry, line(end: (0pt, 4.3pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 4pt, dy: ry + 4.3pt, line(end: (6pt, 0pt), stroke: 0.7pt + rule-black))
          // Drain/source wire from bitline cx at ry+7 through closed U-shaped MOSFET channel to cap at cx+16
          place(top + left, dx: cx, dy: ry + 7pt, line(end: (4.5pt, 0pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 4.5pt, dy: ry + 5.7pt, line(end: (0pt, 1.3pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 4.5pt, dy: ry + 5.7pt, line(end: (5pt, 0pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 9.5pt, dy: ry + 5.7pt, line(end: (0pt, 1.3pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 9.5pt, dy: ry + 7pt, line(end: (6.5pt, 0pt), stroke: 0.55pt + rule-black))
          // Mini capacitor plates & ground bar at cx+16
          place(top + left, dx: cx + 16pt, dy: ry + 7pt, line(end: (0pt, 3.5pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 12.5pt, dy: ry + 10.5pt, line(end: (7pt, 0pt), stroke: 0.85pt + rule-black))
          place(top + left, dx: cx + 12.5pt, dy: ry + 13pt, line(end: (7pt, 0pt), stroke: 0.85pt + rule-black))
          place(top + left, dx: cx + 16pt, dy: ry + 13pt, line(end: (0pt, 3.5pt), stroke: 0.55pt + rule-black))
          place(top + left, dx: cx + 13.5pt, dy: ry + 16.5pt, line(end: (5pt, 0pt), stroke: 0.55pt + rule-black))
        }
      }

      // Row Buffer (Sense Amplifiers) bar at y = 100pt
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

      // Short bitline drops into Column Multiplexer
      #for cx in (82pt, 126pt, 170pt) {
        place(top + left, dx: cx, dy: 115pt, line(end: (0pt, 5pt), stroke: 0.65pt + rule-black))
      }

      // Column address arrows c0, cm entering Column Mux
      #mp-harrow(38pt, 124pt, 58pt, both: false, head: 3.5pt)
      #mp-harrow(38pt, 131pt, 58pt, both: false, head: 3.5pt)
      #place(top + left, dx: 25pt, dy: 118.5pt, text(size: 7.3pt)[$c_0$])
      #place(top + left, dx: 24pt, dy: 126pt, text(size: 7.3pt)[$c_m$])

      // Column Selection Multiplexer bar (pastel tan/salmon)
      #place(
        top + left,
        dx: 58pt,
        dy: 120pt,
        rect(
          width: 138pt,
          height: 15pt,
          fill: mp-pastel-tan,
          stroke: 0.6pt + rule-black,
          align(center + horizon, text(weight: "bold", size: 7.3pt)[Column Address Selection]),
        ),
      )

      // Output burst arrow at bottom
      #mp-varrow(127pt, 135pt, 148pt, both: true, head: 3.6pt)
      #place(top + left, dx: 134pt, dy: 139pt, text(weight: "bold", size: 7.4pt)[64 B Data Burst])
    ]
  ],
  kind: image,
  caption: [Dynamic RAM Bank Array and Row Buffer],
) <fig-dram-array>

=== Read Protocol, Row Hits, and Precharge

Figure 2.3 shows how one DRAM bank reads and writes data. Before a row opens, all vertical bitlines sit precharged halfway between logical 0 and 1. When a request targets an idle bank, the controller places the row bits on the address bus and issues an Activate command (ACT, corresponding to lowering $overline("RAS")$ on classical SDRAM interfaces). Raising the selected wordline dumps every cell in that 4 or 8 KiB rank row onto its bitline simultaneously.#footnote[Hardware data sheets call an open DRAM row a _DRAM page_. Because virtual-memory page tables divide process address spaces into 4 KiB and 2 MiB _pages_ of their own, this paper uses _row_ and _row buffer_ exclusively for DRAM hardware.]

The sense amplifiers at the bottom of the array amplify all columns in parallel, latch the full row, and drive current back up the bitlines to restore the drained capacitors. Only after the _row-to-column delay_ ($t_"RCD"$, roughly 14 to 16 ns depending on speed bin; we use 14 ns in the example below) may the controller issue a column Read command (RD, classical $overline("CAS")$). Once latched, those sense amplifiers act as a temporary hardware cache called the _row buffer_. After _CAS latency_ ($"CL"$, roughly another 14 ns), the column multiplexer streams sixteen consecutive 4-byte beats across a 32-bit DDR5 sub-channel, filling an entire 64-byte CPU cache line in 2.5 ns at 6,400 MT/s. Transferring a single word after nearly 30 ns of row setup would waste most of the transaction, so DRAM modules always transfer cache-line bursts.

#figure(
  placement: top,
  scope: "parent",
  align(center)[
    #box(width: 472pt, height: 126pt)[
      #set text(font: "Libertinus Serif", size: 7.6pt, fill: ink)
      // Background colored timing phase bands snapped strictly to rising CLK edges (48 + k*28pt)
      // Band 1: CL1 (Cycles 1..3: x = 76..132, light blue)
      #place(top + left, dx: 76pt, dy: 8pt, rect(width: 56pt, height: 98pt, fill: rgb("#e3ebfb"), stroke: none))
      // Band 2a: Burst 1 (Cycle 3..4: x = 132..160, pale blue)
      #place(top + left, dx: 132pt, dy: 8pt, rect(width: 28pt, height: 98pt, fill: rgb("#eef2fb"), stroke: none))
      // Band 2b: Precharge tRP (Cycles 4..7: x = 160..244, pastel green)
      #place(top + left, dx: 160pt, dy: 8pt, rect(width: 84pt, height: 98pt, fill: rgb("#e2f2e2"), stroke: none))
      // Band 3: Activate Row B tRCD (Cycles 7..10: x = 244..328, pastel tan)
      #place(top + left, dx: 244pt, dy: 8pt, rect(width: 84pt, height: 98pt, fill: rgb("#fae7dc"), stroke: none))
      // Band 4a: CL2 (Cycles 10..12: x = 328..384, light blue) & Band 4b: Burst 2 (Cycle 12..13: x = 384..412)
      #place(top + left, dx: 328pt, dy: 8pt, rect(width: 56pt, height: 98pt, fill: rgb("#e3ebfb"), stroke: none))
      #place(top + left, dx: 384pt, dy: 8pt, rect(width: 28pt, height: 98pt, fill: rgb("#eef2fb"), stroke: none))

      // Vertical dashed clock-grid lines every 28pt from x = 48..440
      #for i in range(15) {
        let gx = 48pt + i * 28pt
        place(top + left, dx: gx, dy: 8pt, line(end: (0pt, 98pt), stroke: (paint: rule-muted, thickness: 0.45pt, dash: "dotted")))
      }

      // Row labels on left
      #place(top + left, dx: 4pt, dy: 13pt, text(weight: "bold")[CLK])
      #place(top + left, dx: 4pt, dy: 38pt, text(weight: "bold")[Cmd])
      #place(top + left, dx: 4pt, dy: 63pt, text(weight: "bold")[Address])
      #place(top + left, dx: 4pt, dy: 89pt, text(weight: "bold")[DQ Bus])

      // CLK square wave: 14 cycles * 28pt = 392pt (x = 48..440)
      #wf-clock(48pt, 12pt, 14, 28pt, 12pt)

      // Cmd baseline & command hexagons centered on rising edges 76, 160, 244, 328
      #place(top + left, dx: 48pt, dy: 44pt, line(end: (400pt, 0pt), stroke: 0.65pt + rule-black))
      #wf-hex(63pt, 36pt, 26pt, 15pt, [RD], fill-col: mp-pastel-blue, text-size: 6.8pt)
      #wf-hex(146pt, 36pt, 28pt, 15pt, [PRE], fill-col: mp-pastel-green, text-size: 6.8pt)
      #wf-hex(230pt, 36pt, 28pt, 15pt, [ACT], fill-col: mp-pastel-tan, text-size: 6.8pt)
      #wf-hex(315pt, 36pt, 26pt, 15pt, [RD], fill-col: mp-pastel-blue, text-size: 6.8pt)

      // Address bus trace & hexagons centered on rising edges 76, 244, 328
      #place(top + left, dx: 48pt, dy: 69pt, line(end: (400pt, 0pt), stroke: 0.65pt + rule-black))
      #wf-hex(59pt, 61pt, 34pt, 15pt, [Col $A_1$], fill-col: white, text-size: 6.6pt)
      #wf-hex(227pt, 61pt, 34pt, 15pt, [Row $B$], fill-col: white, text-size: 6.6pt)
      #wf-hex(311pt, 61pt, 34pt, 15pt, [Col $B_1$], fill-col: white, text-size: 6.6pt)

      // DQ Data Bus trace & 64B burst hexagons snapped to Cycles 3..4 (132..160) & Cycles 12..13 (384..412)
      #place(top + left, dx: 48pt, dy: 95pt, line(end: (400pt, 0pt), stroke: 0.65pt + rule-black))
      #wf-hex(132pt, 87pt, 28pt, 15pt, [64 B], fill-col: mp-pastel-blue, text-size: 6.5pt)
      #wf-hex(384pt, 87pt, 28pt, 15pt, [64 B], fill-col: mp-pastel-blue, text-size: 6.5pt)

      // Timing interval arrows along bottom (y = 113pt) snapped to clock edges
      #mp-harrow(76pt, 113pt, 132pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 76pt, dy: 115pt, box(width: 56pt, align(center, text(weight: "bold", fill: mp-red, size: 7.3pt)[CL])))

      #mp-harrow(160pt, 113pt, 244pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 160pt, dy: 115pt, box(width: 84pt, align(center, text(weight: "bold", fill: mp-red, size: 7.3pt)[$t_"RP"$ (Precharge)])))

      #mp-harrow(244pt, 113pt, 328pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 244pt, dy: 115pt, box(width: 84pt, align(center, text(weight: "bold", fill: mp-red, size: 7.3pt)[$t_"RCD"$ (Activate)])))

      #mp-harrow(328pt, 113pt, 384pt, both: true, col: mp-red, head: 3.6pt)
      #place(top + left, dx: 328pt, dy: 115pt, box(width: 56pt, align(center, text(weight: "bold", fill: mp-red, size: 7.3pt)[CL])))
    ]
  ],
  kind: image,
  caption: [DRAM Column Read Followed by a Same-Bank Row Conflict (Schematic Timing, Not to Scale)],
) <fig-dram-timing>

What happens on the next access depends on whether it hits that open row. When consecutive requests target addresses inside the already-latched row, the controller skips activation and pipelines back-to-back RD commands directly against the row buffer, keeping the data bus 100 percent occupied without dead cycles.

Figure 2.4 illustrates the penalty when the next request instead targets a different row in the same bank, causing a _row conflict_. Raising a second wordline while the first is active would short two rows together on the shared bitlines. After ensuring the open row has remained active for at least $t_"RAS"$ ($approx 32 "ns"$) so its drained cells finish restoring, the controller issues a Precharge command (PRE), disconnecting the old row and resetting the bitlines to half-voltage over $t_"RP"$ ($approx 14 "ns"$). Only then can it issue ACT for Row $B$ ($t_"RCD" approx 14 "ns"$) and RD for Column $B_1$ ($"CL" approx 14 "ns"$).

Notice the idle gap on the DQ bus in Figure 2.4. While a 32-bit DDR5-6400 sub-channel peaks at $4 "B" times 6.4 "GT/s" = 25.6 "GB/s"$ and clocks out a 64-byte burst in 2.5 ns, a same-bank row conflict spends roughly 42 ns in precharge, activation, and column delay before those 2.5 ns of data appear:

$ (2.5 "ns") / (42 "ns" + 2.5 "ns") times 25.6 "GB/s" approx 1.44 "GB/s" $

More than 94 percent of the sub-channel's theoretical bandwidth is lost to protocol downtime. That 42 ns sum covers only the work inside the DRAM array; once a load checks L1, L2, and L3 processor caches, passes through controller queues, and crosses package pins and board traces in both directions, the CPU core observes the full 75 ns main-memory stall that costs hundreds of instruction slots on a superscalar pipeline.

#figure(
  {
    set text(size: 8.4pt)
    table(
      columns: (auto, auto, auto, 1fr),
      inset: (x: 4.5pt, y: 3.2pt),
      align: (left, right, right, left),
      table.header(
        [*Symbol*], [*Cycles*], [*Time*], [*Parameter (DDR5-5600 JEDEC)*],
      ),
      [CL], [46], [16.4 ns], [CAS Read Latency],
      [$t_"RCD"$], [45], [16.1 ns], [Row Activate to Column Delay],
      [$t_"RP"$], [45], [16.1 ns], [Row Precharge Time],
      [$t_"RAS"$], [90], [32.1 ns], [Row Active Restoration Time],
      [CR], [1N / 2N], [n/a], [Command Rate],
    )
  },
  caption: [Primary DDR5-5600 Timing Tuple (2,800 MHz Clock)],
) <tab-ddr5-timings>

DRAM modules summarize these primary constants as a hyphenated tuple such as 46-45-45-90, shown in Table 2.1. Although clock-cycle counts climbed from single digits on early DDR modules to forty or fifty cycles on DDR5, the underlying bus frequency rose by the same factor, leaving the physical nanosecond waits nearly constant across generations. Adventurous readers sometimes tighten these programmable registers in motherboard firmware profiles to trim a few nanoseconds from memory latency. Pushing below validated capacitor restoration margins under thermal load is an easy way to induce silent single-bit corruption, so production machines leave firmware training at tested JEDEC values. Anyone overriding trained timings on a workstation should run an extended memory test under thermal load before trusting the machine with code or data.

=== Banks and Bank Groups

To avoid leaving the data bus idle during row conflicts, mainstream DDR5 chips divide storage into 32 independent banks organized into 8 _bank groups_ of 4 banks each. Every bank maintains its own cell matrix, row decoder, and slice of the row buffer while sharing the chip's external pins. While Bank 0 precharges and activates a fresh row, the controller interleaves 64-byte bursts from open rows in other banks onto the data wires, issuing commands with shorter internal spacing when consecutive requests target separate bank groups.#footnote[Because data pins carry both reads and writes over bidirectional traces, switching from writing back to reading requires a mandatory dead interval called a _bus turnaround_ ($t_"WTR"$). Memory controllers queue writes and drain them in batches to avoid paying turnaround delays on alternating requests.]

== Refresh, Channels, and Modern DDR5 and LPDDR5X

Periodic refresh adds its own stalls on top of row conflicts. Earlier DDR3 and DDR4 specifications required every cell to be refreshed within 64 ms. Smaller cell capacitances in DDR5 halved the normal retention window to 32 ms, and down to 16 ms above 85 °C. To cover all rows in time, a DDR5 controller issues a refresh command every 3.9 µs on average (1.95 µs at high temperature), performing a dummy activation and restoration on a batch of rows without driving the data bus. Where older standards stalled an entire rank during refresh, DDR5 and LPDDR5 support _same-bank refresh_, stalling one bank index per bank group while the remaining banks stay open for traffic, though a read hitting the refreshing bank still waits.#footnote[High cell density also created a physical disturbance bug known as _Rowhammer_: activating and precharging one aggressor row hundreds of thousands of times within a 32 ms window leaks electromagnetic charge across neighboring wordlines and can flip bits in adjacent rows the program never touched. Modern DRAM chips and controllers track hot rows and inject targeted neighbor refreshes.]

Inside a 2026 DDR5 chip, the capacitor array still cycles at only a few hundred megahertz, barely faster than SDRAM two decades ago. Dynamic power explains why:

$ P_"dynamic" prop C times V^2 times f $

Raising frequency $f$ across sixteen billion high-capacitance bitlines and sense amplifiers, together with the higher voltage needed for fast analog stability, would exceed module power and thermal limits. Instead, successive DDR generations left the capacitor array at a low clock $f$, lowered core voltage to 1.1 V on DDR5 (with voltage regulation moved onto the DIMM), and widened how many bits each data pin fetches in parallel from the open row buffer into a high-speed I/O shift register at the pad, as shown in Figure 2.5.

#figure(
  align(center)[
    #box(width: 214pt, height: 74pt)[
      #set text(font: "Libertinus Serif", size: 7.6pt, fill: ink)
      // DRAM Cell Array block
      #place(top + left, dx: 4pt, dy: 16pt, mp-block(54pt, 42pt, mp-cache, [DRAM\ Cell Array], font-size: 7.6pt))
      #place(top + left, dx: 27pt, dy: 2pt, text(style: "italic", size: 8.2pt)[f])

      // 16 parallel prefetch arrows from Cell Array into I/O Buffer
      #place(top + left, dx: 58pt, dy: 2pt, box(width: 36pt, align(center, text(style: "italic", size: 7.5pt)[16b @ f])))
      #for k in range(6) {
        let py = 21pt + k * 6.2pt
        mp-harrow(58pt, py, 94pt, both: false, head: 3.3pt, stroke-w: 0.65pt)
      }

      // 16n I/O Buffer block
      #place(top + left, dx: 94pt, dy: 16pt, mp-block(44pt, 42pt, mp-cache, [16n I/O\ Buffer], font-size: 7.6pt))

      // High-speed DDR output arrow + square-wave data pulses at 16f (8f bus clock, double-pumped)
      #mp-harrow(138pt, 37pt, 151pt, both: false, head: 3.6pt)
      #place(top + left, dx: 141pt, dy: 2pt, box(width: 73pt, align(center, text(style: "italic", size: 7.5pt)[8f clk · 16f DDR])))
      #wf-clock(152pt, 31pt, 6, 9.2pt, 12pt, stroke-w: 0.65pt)
    ]
  ],
  kind: image,
  caption: [DDR5 16n I/O Prefetch Operation],
) <fig-ddr5-prefetch>

First-generation DDR prefetched 2 bits per pin (2n), DDR2 fetched 4 (4n), DDR3 and DDR4 fetched 8 (8n), and DDR5 and LPDDR5 fetch 16 bits per pin (16n), clocking data out on both rising and falling edges of an $8 f$ bus clock to reach 6,400 to 8,533+ MT/s, summarized in Table 2.2.#footnote[Vendors routinely advertise a 6,400 MT/s stick as "6,400 MHz", even though a double-data-rate bus transfers two bits per clock cycle (3,200 MHz I/O clock, and a 400 MHz internal array clock). Inflated numbers look better on retail boxes; this paper uses MT/s.] Widening that I/O prefetch multiplied burst bandwidth more than tenfold over twenty years while single-read array latency barely moved.

#figure(
  {
    set text(size: 8.1pt)
    table(
      columns: (auto, auto, auto, auto, auto),
      inset: (x: 3.6pt, y: 3.2pt),
      align: (left, right, right, center, right),
      table.header(
        [*Memory Type*], [*$V_"dd"$*], [*Prefetch*], [*Channels*], [*Peak Rate*],
      ),
      [DDR3-1600], [1.5 V], [8n], [$1 times 64$ b], [12.8 GB/s],
      [DDR4-3200], [1.2 V], [8n], [$1 times 64$ b], [25.6 GB/s],
      [DDR5-6400], [1.1 V], [16n], [$2 times 32$ b], [51.2 GB/s],
      [DDR5-8000], [1.1 V], [16n], [$2 times 32$ b], [64.0 GB/s],
      [LPDDR5X-8533], [1.05 V], [16n], [$4 times 16$ b], [68.3 GB/s],
    )
  },
  caption: [Prefetch, Channel Geometry, and 64-Bit Peak Bandwidth],
) <tab-ddr-gens>

That 16-beat burst also changed DIMM channel geometry. On a legacy 64-bit channel, a 16-beat burst would transfer 128 bytes, which is twice a 64-byte CPU cache line and wastes half the transfer on isolated misses. DDR5 therefore splits every DIMM into two independent 32-bit sub-channels with separate command buses, so one 16-beat burst still delivers an exact 64-byte cache line while doubling request concurrency per module. Because parallel traces above 6,400 MT/s suffer signal reflections at extra connector stubs, daisy-chaining two DIMMs on one desktop channel forces a steep clock drop compared to running one DIMM per channel.#footnote[Clocked unbuffered modules (CUDIMMs) add an on-module clock driver to sustain rates above 6,400 MT/s, while servers use registered RDIMMs and fan out across eight to twelve channels per socket.] Unified-memory SoCs avoid socket stubs entirely by soldering LPDDR5X packages millimeters from the processor die, running 0.5 V I/O swings across multiple narrow 16-bit channels with fast idle clock gating.

One DDR5 specification term requires caution: _on-die ECC_. At 16 and 32 Gbit chip densities, manufacturing variation leaves occasional weak cells per die, so every DDR5 chip computes internal parity bits to repair single-bit array errors before driving its pins. On-die ECC improves manufacturing yield; it does not protect data crossing motherboard traces and reports zero error telemetry to the operating system. Servers requiring end-to-end protection against silent corruption still use _sideband ECC_ DIMMs, widening each sub-channel from 32 bits to 40 bits so the CPU's memory controller checks, corrects, and logs errors all the way into cache.

== What Main-Memory Physics Means for Software

Programmers who do not write memory-controller firmware can safely forget $t_"RCD"$, $t_"RP"$, and $t_"RAS"$ once this section ends. Four physical behaviors carry directly into everyday software performance:

1. Main memory transfers data in 64-byte cache-line bursts. Reading a single 4-byte integer from uncached RAM still moves a full 64-byte block across the sub-channel, so packing co-accessed fields into the same 64-byte cache line multiplies useful bandwidth while sparse object layouts waste most of every transfer.
2. Sequential access stays inside open 4 or 8 KiB row buffers, streaming 2.5 ns column bursts back to back while the controller activates upcoming rows in neighboring banks ahead of demand.
3. Exposing independent loads lets the controller overlap work across banks and sub-channels. A dual-channel DDR5 desktop provides 4 sub-channels and 128 banks per rank; an eight-channel server provides 512 banks per rank, or 1,024 with dual-rank DIMMs. Independent array accesses overlap across banks, whereas chasing a linked list serializes requests at queue depth one.
4. Periodic 3.9 µs refresh commands, read-to-write bus turnarounds, and device DMA streams share the same channels and banks as application threads, explaining why clean streaming loops top out around 65 to 85 percent of theoretical pin bandwidth and why individual reads show occasional tail-latency spikes.

Even on an open-row hit with zero bus contention, crossing package pins to off-chip DRAM still takes tens of nanoseconds, spanning hundreds of instruction slots on a modern core. Keeping execution units busy requires holding active instructions and working data inside small arrays of fast 6-T SRAM directly on the processor die. We turn next to how CPU caches organize that on-die SRAM into associative sets of 64-byte lines, and how a program's spatial and temporal locality determines whether a load finishes in one nanosecond or seventy-five.
