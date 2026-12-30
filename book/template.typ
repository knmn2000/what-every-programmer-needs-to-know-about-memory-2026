// Two-column research-paper Typst template modeled on classic systems monographs.
// Body & headings: Libertinus Serif (with steel-blue numbered section headings).
// Diagrams: MetaPost-style sharp-cornered shadowed blocks, gate-level black-line
// circuit schematics, and digital timing waveforms directly on white paper.

#let ink = rgb("#111111")
#let ink-muted = rgb("#444444")
#let heading-blue = rgb("#0b5d9e")
#let rule-black = rgb("#1a1a1a")
#let rule-muted = rgb("#9ca3af")
#let rule-mid = rgb("#6b7280")

// Classic MetaPost block-diagram palette
#let mp-shadow = rgb("#cccccc")
#let mp-cpu = rgb("#e69a82")       // warm salmon for CPU / compute cores
#let mp-cache = rgb("#758ee6")     // royal periwinkle blue for caches / fabrics / buffers
#let mp-ctrl-dark = rgb("#6b6b36") // olive green for central hubs / bridges (white text)
#let mp-ctrl = rgb("#56b856")      // bright medium green for memory controllers
#let mp-ram = rgb("#eef2fb")       // pale tint when RAM is drawn as a block
#let mp-pastel-green = rgb("#c7e6c7")
#let mp-pastel-tan = rgb("#f2cbb8")
#let mp-pastel-blue = rgb("#c5d2f6")
#let mp-pastel-purple = rgb("#dcc8eb")
#let mp-red = rgb("#c41e1e")

#let appendix-mode = state("appendix-mode", false)

#let monograph(
  title: "",
  author: "",
  date: "December 2026",
  version: "Version 1.0",
  abstract: none,
  license-box: none,
  layout-mode: "paper", // "paper" (two-column research paper) or "book" (single-column)
  source-manifests: (),
  body,
) = {
  set document(title: title, author: author)

  let is-paper = layout-mode == "paper"

  set page(
    paper: "us-letter",
    columns: if is-paper { 2 } else { 1 },
    margin: if is-paper {
      (top: 0.88in, bottom: 0.94in, x: 0.72in)
    } else {
      (top: 1.05in, bottom: 1.1in, x: 1.2in)
    },
    header-ascent: 24%,
    footer-descent: 28%,
    header: context {
      let p = counter(page).get().first()
      if p > 1 {
        line(length: 100%, stroke: 0.45pt + rule-black)
      }
    },
    footer: context {
      let p = counter(page).get().first()
      if p > 1 {
        set text(font: "Libertinus Serif", size: 9.3pt, fill: ink)
        line(length: 100%, stroke: 0.45pt + rule-black)
        v(3.5pt)
        if calc.odd(p) {
          grid(
            columns: (1fr, auto, 1fr),
            align: (left, center, right),
            emph[#author],
            [#version],
            [#p],
          )
        } else {
          grid(
            columns: (0.85in, auto, 1fr),
            gutter: 12pt,
            align: (left, left, right),
            [#p],
            [#version],
            emph[#title],
          )
        }
      }
    },
  )

  set columns(gutter: 0.28in)

  set text(
    font: "Libertinus Serif",
    size: if is-paper { 10.2pt } else { 10.5pt },
    fill: ink,
    lang: "en",
  )

  set par(
    leading: if is-paper { 0.56em } else { 0.7em },
    spacing: if is-paper { 0.84em } else { 1.1em },
    first-line-indent: 0pt,
    justify: true,
  )

  set list(
    marker: [•],
    indent: 0.85em,
    body-indent: 0.45em,
    spacing: 0.56em,
  )

  set enum(
    indent: 0.85em,
    body-indent: 0.45em,
    spacing: 0.56em,
  )

  // Plain inline monospace without background pill boxes.
  show raw.where(block: false): set text(
    font: "DejaVu Sans Mono",
    size: 0.83em,
    fill: ink,
  )

  show raw.where(block: true): it => block(
    width: 100%,
    inset: (left: 0.65em, y: 0.35em),
  )[
    #set text(font: "DejaVu Sans Mono", size: 8.1pt, fill: ink)
    #set par(leading: 0.52em, justify: false)
    #it
  ]

  // Continuous footnotes across the paper with thin column rule.
  set footnote.entry(
    separator: line(length: 36%, stroke: 0.45pt + rule-black),
    clearance: 0.72em,
    gap: 0.44em,
    indent: 0.65em,
  )
  show footnote.entry: it => {
    let loc = it.note.location()
    let num = numbering("1", ..counter(footnote).at(loc))
    set text(font: "Libertinus Serif", size: 8.2pt, fill: ink)
    set par(leading: 0.47em, spacing: 0.44em, justify: true)
    [#super[#num]#it.note.body]
  }

  // Compact academic Table of Contents styling.
  show outline.entry.where(level: 1): it => {
    v(0.42em, weak: true)
    set text(font: "Libertinus Serif", size: 8.7pt, weight: "bold", fill: ink)
    it
  }
  show outline.entry.where(level: 2): it => {
    set text(font: "Libertinus Serif", size: 8.1pt, weight: "regular", fill: ink-muted)
    it
  }

  // Continuous numbered sections in steel-blue bold Libertinus Serif (no pagebreaks).
  set heading(numbering: "1.1")

  show heading.where(level: 1): it => {
    counter(figure.where(kind: image)).update(0)
    counter(figure.where(kind: table)).update(0)
    counter(figure.where(kind: raw)).update(0)
    block(above: 1.45em, below: 0.68em, sticky: true)[
      #set par(justify: false, leading: 0.45em)
      #set text(font: "Libertinus Serif", size: 12.2pt, weight: "bold", fill: heading-blue)
      #if it.numbering != none {
        counter(heading).display(it.numbering)
        h(0.75em)
      }
      #it.body
    ]
  }

  show heading.where(level: 2): it => block(above: 1.22em, below: 0.56em, sticky: true)[
    #set par(justify: false, leading: 0.45em)
    #set text(font: "Libertinus Serif", size: 10.6pt, weight: "bold", fill: heading-blue)
    #if it.numbering != none {
      counter(heading).display(it.numbering)
      h(0.65em)
    }
    #it.body
  ]

  show heading.where(level: 3): it => block(above: 1.02em, below: 0.46em, sticky: true)[
    #set par(justify: false, leading: 0.45em)
    #set text(font: "Libertinus Serif", size: 9.8pt, weight: "bold", fill: heading-blue)
    #if it.numbering != none {
      counter(heading).display(it.numbering)
      h(0.55em)
    }
    #it.body
  ]

  // Per-section Figure N.M and Table N.M numbering (and A.M / B.M in appendices).
  set figure(
    numbering: n => {
      let sec = counter(heading).get().first()
      if sec > 0 {
        let prefix = if appendix-mode.get() { numbering("A", sec) } else { str(sec) }
        prefix + "." + str(n)
      } else { str(n) }
    },
  )

  show figure: set block(breakable: false, above: 1.05em, below: 1.05em)

  show figure.caption: it => block(above: 0.55em, below: 0.15em, width: 100%)[
    #set text(font: "Libertinus Serif", size: 9.2pt, weight: "regular", fill: ink)
    #set par(leading: 0.5em, justify: false)
    #align(center)[
      #it.supplement #context it.counter.display(it.numbering): #it.body
    ]
  ]

  // Classic thin-ruled paper tables.
  set table(
    stroke: 0.45pt + rule-black,
    inset: (x: 5pt, y: 3.5pt),
  )

  // Display math spacing suited to narrow paper columns.
  show math.equation.where(block: true): set block(above: 0.68em, below: 0.68em)

  // Page 1 full-width header + Abstract block spanning both columns.
  place(
    top + center,
    scope: "parent",
    float: true,
    clearance: 1.35em,
  )[
    #v(0.16in)
    #align(center)[
      #block(width: 94%)[
        #set par(justify: false, leading: 0.42em)
        #text(font: "Libertinus Serif", size: 17.5pt, weight: "regular", fill: ink)[#title]
      ]
      #v(0.85em)
      #text(font: "Libertinus Serif", size: 11.5pt, fill: ink)[#author]
      #v(0.45em)
      #text(font: "Libertinus Serif", size: 11pt, fill: ink)[#date]
    ]
    #if abstract != none {
      v(1.1em)
      align(center)[
        #text(font: "Libertinus Serif", size: 10pt, weight: "bold", fill: ink)[Abstract]
      ]
      v(0.32em)
      pad(x: 0.68in)[
        #set text(font: "Libertinus Serif", size: 9.1pt, fill: ink)
        #set par(leading: 0.49em, spacing: 0.62em, justify: true)
        #abstract
      ]
    }
    #v(0.32em)
  ]

  // Framed license notice anchored at the bottom of Column 1 on Page 1.
  if license-box != none {
    place(
      bottom + left,
      float: true,
      clearance: 0.7em,
    )[
      #box(
        width: 88%,
        inset: (x: 6.5pt, y: 4.5pt),
        stroke: 0.5pt + rule-black,
      )[
        #set text(font: "Libertinus Serif", size: 8pt, fill: ink)
        #set par(leading: 0.45em, spacing: 0.3em, justify: false)
        #license-box
      ]
    ]
  }

  body

  // Automatic "Sources and Attributions" back-matter section in continuous 2-column flow.
  if source-manifests.len() > 0 {
    heading(level: 1, numbering: none)[Sources and Attributions]
    [
      Prose and figures in this paper are licensed under CC BY-SA 4.0 (`LICENSE-TEXT`); code listings, scripts, and build tools are licensed under MIT (`LICENSE-CODE`). Adapted open-licensed works are credited below.
    ]
    for manifest in source-manifests {
      let adapted = manifest.sources.filter(s => s.mode == "adapt_prose")
      if adapted.len() > 0 {
        heading(level: 3, numbering: none)[
          Section #str(int(manifest.chapter.slice(0, 2))): #manifest.title
        ]
        [
          #set par(justify: false, leading: 0.52em)
          #set text(size: 8.6pt)
          #let items = adapted.map(src => {
            if (
              src.attribution_text.contains(src.license)
              or src.attribution_text.contains("licensed under")
              or src.attribution_text.contains("used under")
              or src.attribution_text.contains("dedicated to the public domain")
            ) {
              src.attribution_text
            } else {
              src.attribution_text + " (" + src.license + ")"
            }
          }).dedup()
          #list(..items.map(item => [#item]))
        ]
      }
    }
  }
}

// ---------------------------------------------------------------------------
// MetaPost / LaTeX research-paper vector diagram primitives
// ---------------------------------------------------------------------------

// Sharp-cornered colored rectangle with subtle gray drop shadow, matching Figures 2.1-2.3 & 2.10-2.13.
#let mp-block(
  w,
  h,
  fill-color,
  label,
  sub: none,
  text-color: ink,
  font-size: 8.2pt,
  shadow: true,
  border: none,
) = box(width: w, height: h)[
  #if shadow {
    place(top + left, dx: 2.3pt, dy: 2.3pt, rect(width: w, height: h, fill: mp-shadow, stroke: none))
  }
  #place(
    top + left,
    rect(
      width: w,
      height: h,
      fill: fill-color,
      stroke: border,
      align(center + horizon)[
        #set par(leading: 0.34em, justify: false)
        #text(font: "Libertinus Serif", size: font-size, weight: "bold", fill: text-color)[#label]
        #if sub != none {
          linebreak()
          text(font: "Libertinus Serif", size: font-size - 1.3pt, weight: "regular", fill: text-color)[#sub]
        }
      ],
    ),
  )
]

// Filled triangular arrowhead placed at (x, y) pointing "up", "down", "left", or "right".
#let mp-head(x, y, dir, size: 4.2pt, col: rule-black) = {
  let half = size * 0.48
  let pts = if dir == "right" {
    ((x, y), (x - size, y - half), (x - size, y + half))
  } else if dir == "left" {
    ((x, y), (x + size, y - half), (x + size, y + half))
  } else if dir == "down" {
    ((x, y), (x - half, y - size), (x + half, y - size))
  } else {
    ((x, y), (x - half, y + size), (x + half, y + size))
  }
  place(top + left, polygon(fill: col, stroke: none, ..pts))
}

// Horizontal single or double-headed black arrow between (x1, y) and (x2, y).
#let mp-harrow(x1, y, x2, both: true, stroke-w: 0.8pt, col: rule-black, head: 4.2pt) = {
  let lo = calc.min(x1, x2)
  let hi = calc.max(x1, x2)
  let pad-l = if both or x2 < x1 { head * 0.7 } else { 0pt }
  let pad-r = if both or x2 > x1 { head * 0.7 } else { 0pt }
  place(top + left, dx: lo + pad-l, dy: y, line(end: (hi - lo - pad-l - pad-r, 0pt), stroke: stroke-w + col))
  if both or x2 > x1 { mp-head(hi, y, "right", size: head, col: col) }
  if both or x2 < x1 { mp-head(lo, y, "left", size: head, col: col) }
}

// Vertical single or double-headed black arrow between (x, y1) and (x, y2).
#let mp-varrow(x, y1, y2, both: true, stroke-w: 0.8pt, col: rule-black, head: 4.2pt) = {
  let lo = calc.min(y1, y2)
  let hi = calc.max(y1, y2)
  let pad-t = if both or y2 < y1 { head * 0.7 } else { 0pt }
  let pad-b = if both or y2 > y1 { head * 0.7 } else { 0pt }
  place(top + left, dx: x, dy: lo + pad-t, line(end: (0pt, hi - lo - pad-t - pad-b), stroke: stroke-w + col))
  if both or y2 > y1 { mp-head(x, hi, "down", size: head, col: col) }
  if both or y2 < y1 { mp-head(x, lo, "up", size: head, col: col) }
}

// Circuit solder dot centered at (x, y).
#let ckt-dot(x, y, r: 1.7pt) = place(
  top + left,
  dx: x - r,
  dy: y - r,
  circle(radius: r, fill: rule-black, stroke: none),
)

// Three-bar circuit ground symbol centered at (x, y).
#let ckt-ground(x, y) = {
  place(top + left, dx: x - 7pt, dy: y, line(end: (14pt, 0pt), stroke: 0.75pt + rule-black))
  place(top + left, dx: x - 4.5pt, dy: y + 2.6pt, line(end: (9pt, 0pt), stroke: 0.75pt + rule-black))
  place(top + left, dx: x - 2pt, dy: y + 5.2pt, line(end: (4pt, 0pt), stroke: 0.75pt + rule-black))
}

// Timing diagram bus hexagon (valid data/address window) at (x, y) with width w, height h.
#let wf-hex(x, y, w, h, label, fill-col: white, text-size: 6.4pt) = {
  let tip = calc.min(4.5pt, w * 0.22)
  let mid = h * 0.5
  place(
    top + left,
    polygon(
      fill: fill-col,
      stroke: 0.65pt + rule-black,
      (x, y + mid),
      (x + tip, y),
      (x + w - tip, y),
      (x + w, y + mid),
      (x + w - tip, y + h),
      (x + tip, y + h),
    ),
  )
  place(
    top + left,
    dx: x,
    dy: y,
    box(
      width: w,
      height: h,
      align(center + horizon)[
        #set par(leading: 0.3em, justify: false)
        #text(font: "Libertinus Serif", size: text-size, fill: ink)[#label]
      ],
    ),
  )
}

// Square-wave clock pulse train starting at (x, y) with `cycles` periods of `period` width and `amp` height.
#let wf-clock(x, y, cycles, period, amp, stroke-w: 0.7pt) = {
  let half = period * 0.5
  for i in range(cycles) {
    let cx = x + i * period
    // rising edge at cx, high for half, falling edge at cx + half, low for half
    place(top + left, dx: cx, dy: y, line(end: (0pt, amp), stroke: stroke-w + rule-black))
    place(top + left, dx: cx, dy: y, line(end: (half, 0pt), stroke: stroke-w + rule-black))
    place(top + left, dx: cx + half, dy: y, line(end: (0pt, amp), stroke: stroke-w + rule-black))
    place(top + left, dx: cx + half, dy: y + amp, line(end: (half, 0pt), stroke: stroke-w + rule-black))
  }
}
