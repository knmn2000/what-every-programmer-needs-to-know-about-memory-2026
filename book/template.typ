// Warm, publication-grade Typst template for
// "What Every Programmer Needs to Know About Memory in 2026"

#let ink = rgb("#1c1b19")
#let ink-muted = rgb("#57534e")
#let rule-muted = rgb("#d6d3d1")
#let rule-mid = rgb("#a8a29e")
#let surface-tint = rgb("#f7f6f3")
#let accent = rgb("#9a3412")
#let accent-soft = rgb("#fdf3ed")
#let accent-border = rgb("#c2410c")

#let monograph(
  title: "",
  subtitle: none,
  author: "",
  year: "2026",
  edition: "First Edition",
  source-manifests: (),
  body,
) = {
  set document(title: title, author: author)

  set page(
    paper: "us-letter",
    margin: (
      top: 1.08in,
      bottom: 1.12in,
      x: 1.25in,
    ),
    header: context {
      if counter(page).get().first() > 2 {
        set text(font: "DejaVu Sans", size: 7.8pt, fill: ink-muted)
        grid(
          columns: (1fr, auto),
          align: (left, right),
          [#title],
          [Karan Mannan],
        )
        v(-0.45em)
        line(length: 100%, stroke: 0.4pt + rule-muted)
      }
    },
    footer: context {
      let p = counter(page).get().first()
      if p > 1 {
        set text(font: "DejaVu Sans", size: 8pt, fill: ink-muted)
        align(center)[#p]
      }
    },
  )

  set text(
    font: "Libertinus Serif",
    size: 10.5pt,
    fill: ink,
    lang: "en",
  )

  set par(
    leading: 0.72em,
    spacing: 1.15em,
    justify: true,
  )

  // Plain inline monospace without grey pill boxes.
  show raw.where(block: false): set text(
    font: "DejaVu Sans Mono",
    size: 0.85em,
    fill: ink,
  )

  // Clean, understated block code and back-of-the-envelope blocks.
  show raw.where(block: true): it => block(
    width: 100%,
    inset: (left: 0.9em, y: 0.55em),
    stroke: (left: 1.5pt + rule-mid),
    breakable: false,
  )[
    #set text(font: "DejaVu Sans Mono", size: 8.6pt, fill: ink)
    #set par(leading: 0.62em, justify: false)
    #it
  ]

  // Clean footnotes tucked gracefully at the bottom of the page.
  set footnote.entry(
    separator: line(length: 30%, stroke: 0.5pt + rule-mid),
    clearance: 0.9em,
    gap: 0.55em,
    indent: 0pt,
  )
  show footnote.entry: it => {
    let loc = it.note.location()
    let num = numbering("1", ..counter(footnote).at(loc))
    set text(font: "Libertinus Serif", size: 8.9pt, fill: rgb("#33312e"))
    set par(leading: 0.58em, spacing: 0.55em, justify: true)
    grid(
      columns: (1.35em, 1fr),
      gutter: 0.25em,
      align(right)[#text(font: "DejaVu Sans", size: 7.5pt, weight: "bold", fill: accent)[#num]],
      it.note.body,
    )
  }

  // Heading numbering & DejaVu Sans hierarchy.
  set heading(numbering: "1.1")

  show heading.where(level: 1): it => {
    pagebreak(weak: true)
    counter(footnote).update(0)
    v(0.35in)
    if it.numbering != none {
      let nums = counter(heading).at(it.location())
      text(
        font: "DejaVu Sans",
        size: 9pt,
        weight: "bold",
        tracking: 0.06em,
        fill: accent,
      )[CHAPTER #nums.first()]
      v(0.35em)
    }
    block(below: 0.55em)[
      #set par(justify: false, leading: 0.45em)
      #text(font: "DejaVu Sans", size: 19pt, weight: "bold", fill: ink)[#it.body]
    ]
    line(length: 100%, stroke: 0.75pt + rule-muted)
    v(0.95em)
  }

  show heading.where(level: 2): it => block(above: 1.85em, below: 0.75em)[
    #set par(justify: false, leading: 0.5em)
    #set text(font: "DejaVu Sans", size: 12pt, weight: "bold", fill: ink)
    #if it.numbering != none {
      text(fill: accent)[#counter(heading).display(it.numbering)]
      h(0.55em)
    }
    #it.body
  ]

  show heading.where(level: 3): it => block(above: 1.4em, below: 0.55em)[
    #set par(justify: false)
    #set text(font: "DejaVu Sans", size: 10.2pt, weight: "bold", fill: ink)
    #if it.numbering != none {
      text(fill: ink-muted)[#counter(heading).display(it.numbering)]
      h(0.5em)
    }
    #it.body
  ]

  // Figure captions in crisp DejaVu Sans.
  show figure.caption: it => block(above: 0.65em, width: 94%)[
    #set text(font: "DejaVu Sans", size: 8.3pt, fill: ink-muted)
    #set par(leading: 0.58em, justify: false)
    #strong(text(fill: ink)[#it.supplement #context it.counter.display(it.numbering).]) #it.body
  ]

  // Title page.
  page(header: none, footer: none)[
    #v(1.15in)
    #text(
      font: "DejaVu Sans",
      size: 8.8pt,
      weight: "bold",
      tracking: 0.08em,
      fill: accent,
    )[COMPUTER SYSTEMS MONOGRAPH · #year]
    #v(0.65em)
    #block(width: 95%)[
      #set par(justify: false, leading: 0.42em)
      #text(font: "DejaVu Sans", size: 24pt, weight: "bold", fill: ink)[#title]
    ]
    #if subtitle != none {
      v(0.5em)
      block(width: 90%)[
        #set par(justify: false, leading: 0.55em)
        #text(font: "Libertinus Serif", size: 13pt, style: "italic", fill: ink-muted)[#subtitle]
      ]
    }
    #v(0.9em)
    #line(length: 2.2in, stroke: 1.2pt + accent)
    #v(0.9em)
    #text(font: "DejaVu Sans", size: 12pt, weight: "bold", fill: ink)[#author]
    #v(0.2em)
    #text(font: "Libertinus Serif", size: 10pt, fill: ink-muted)[#edition]

    #v(1fr)
    #block(
      width: 100%,
      inset: (left: 0.9em, y: 0.65em),
      stroke: (left: 1.5pt + accent),
      fill: surface-tint,
    )[
      #set text(font: "Libertinus Serif", size: 9pt, fill: ink-muted)
      #set par(leading: 0.6em, spacing: 0.55em, justify: false)
      #strong(text(fill: ink)[Open license notice.]) Prose and figures in this monograph are licensed under #strong[Creative Commons Attribution-ShareAlike 4.0 International (`CC BY-SA 4.0`)] (see `LICENSE-TEXT`). Code listings, scripts, and build tooling are licensed under the #strong[MIT License (`MIT`)] (see `LICENSE-CODE`). You are free to read, share, and adapt this work with attribution to #author and to the open-licensed authors credited in _Sources and attributions_.
    ]
    #v(0.2in)
  ]

  // Table of contents.
  page(header: none)[
    #v(0.25in)
    #text(font: "DejaVu Sans", size: 15pt, weight: "bold", fill: ink)[Contents]
    #v(0.3em)
    #line(length: 100%, stroke: 0.6pt + rule-muted)
    #v(0.7em)
    #show outline.entry.where(level: 1): it => {
      v(0.45em, weak: true)
      strong(text(font: "DejaVu Sans", size: 9.8pt, fill: ink)[#it])
    }
    #show outline.entry.where(level: 2): it => {
      text(font: "Libertinus Serif", size: 9.8pt, fill: ink-muted)[#it]
    }
    #outline(title: none, indent: 1.2em, depth: 2)
  ]

  body

  // Automatic "Sources and attributions" back-matter compiled from YAML manifests.
  if source-manifests.len() > 0 {
    heading(level: 1, numbering: none)[Sources and attributions]
    [
      This monograph is published under `CC BY-SA 4.0` (prose and figures) and `MIT` (code and scripts). To ground its explanations in natural human technical writing while respecting copyright boundaries, each chapter draws from verified open-licensed works recorded in `book/sources/*.yaml`. Adapted open-licensed works (`adapt_prose`) are credited below under their respective licenses.
    ]
    for manifest in source-manifests {
      let adapted = manifest.sources.filter(s => s.mode == "adapt_prose")
      if adapted.len() > 0 {
        block(above: 1.2em, below: 0.5em)[
          #text(font: "DejaVu Sans", size: 10.2pt, weight: "bold", fill: ink)[
            Chapter #str(int(manifest.chapter.slice(0, 2))) · #manifest.title
          ]
        ]
        for src in adapted {
          block(
            width: 100%,
            inset: (left: 0.85em, y: 0.3em),
            stroke: (left: 1pt + rule-mid),
            below: 0.65em,
          )[
            #set text(size: 9.4pt)
            #set par(leading: 0.6em, justify: false)
            #src.attribution_text #h(0.3em)
            #text(font: "DejaVu Sans", size: 7.8pt, fill: accent)[`[`#src.license`]`]
          ]
        }
      }
    }
  }
}

// Compact helper for 2-line back-of-the-envelope calculations.
#let envelope-calc(title: none, body) = block(
  width: 100%,
  inset: (x: 1em, y: 0.75em),
  fill: surface-tint,
  stroke: (left: 2pt + accent),
  breakable: false,
)[
  #if title != none {
    block(below: 0.4em)[
      #text(font: "DejaVu Sans", size: 8.3pt, weight: "bold", fill: accent)[#title]
    ]
  }
  #set text(font: "Libertinus Serif", size: 9.8pt, fill: ink)
  #set par(leading: 0.65em, spacing: 0.5em, justify: false)
  #body
]

// Building blocks for compact monochrome + 1-accent DejaVu Sans schematics.
#let diag-box(
  label,
  sub: none,
  highlight: false,
  muted: false,
  width: 100%,
  inset: (x: 6pt, y: 5pt),
) = box(
  width: width,
  inset: inset,
  radius: 2.5pt,
  fill: if highlight { accent-soft } else if muted { surface-tint } else { white },
  stroke: 0.7pt + (if highlight { accent-border } else if muted { rule-muted } else { rgb("#57534e") }),
)[
  #set align(center + horizon)
  #set par(leading: 0.42em, justify: false)
  #text(
    font: "DejaVu Sans",
    size: 7.6pt,
    weight: "bold",
    fill: if highlight { accent } else { ink },
  )[#label]
  #if sub != none {
    linebreak()
    text(font: "DejaVu Sans", size: 6.7pt, fill: ink-muted)[#sub]
  }
]

#let diag-link(label: none, slow: false) = {
  let col = if slow { accent } else { ink-muted }
  v(2pt)
  grid(
    columns: (1fr, auto, 1fr),
    align: (right + horizon, center + horizon, left + horizon),
    [],
    line(
      start: (0pt, 0pt),
      end: (0pt, 11pt),
      stroke: (paint: col, thickness: if slow { 1.4pt } else { 0.8pt }),
    ),
    if label != none {
      pad(left: 4pt)[
        #set par(leading: 0.32em, justify: false)
        #text(
          font: "DejaVu Sans",
          size: 6.3pt,
          weight: if slow { "bold" } else { "regular" },
          fill: col,
        )[#label]
      ]
    } else { [] },
  )
  v(2pt)
}
