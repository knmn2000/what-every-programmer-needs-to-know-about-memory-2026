// memfig: the v2.0 figure system. Black line work, one muted accent, no shadows, no pastel fills.
//
// The accent marks the active data path or the bottleneck and nothing else. Every primitive takes
// `accent: false | true | "slate"`; use one accent per figure (`tools/check_figure.py` enforces it).
// Coordinates are lengths measured from the top-left corner of the enclosing `mf-canvas`.
//
//   #import "../memfig.typ": *
//   #figure(
//     mf-canvas(240pt, 60pt)[
//       #mf-at(0pt, 10pt, mf-node(70pt, 24pt, [Core 0], sub: [L1 48 KiB]))
//       #mf-at(150pt, 10pt, mf-node(70pt, 24pt, [L3 slice], accent: true))
//       #mf-ortho(70pt, 22pt, 150pt, 22pt, accent: true)
//     ],
//     kind: image,
//     caption: [...],
//   ) <fig-name>

// ---------------------------------------------------------------------------
// Palette
// ---------------------------------------------------------------------------

#let mf-stroke = rgb("#262626")
#let mf-stroke-w = 0.6pt
#let mf-bg-white = white
#let mf-bg-neutral = rgb("#f5f5f5")
#let mf-bg-code = rgb("#fafafa")
#let mf-grid = rgb("#d4d4d4")
#let mf-muted = rgb("#525252")
#let mf-accent = rgb("#9b2c2c")
#let mf-accent-fill = rgb("#fdf2f2")
#let mf-accent-slate = rgb("#2c5282")
#let mf-accent-slate-fill = rgb("#eff4fa")

#let mf-font = "Libertinus Serif"
#let mf-mono = "DejaVu Sans Mono"

#let _mf-ink(accent) = {
  assert(accent in (false, true, "slate"), message: "accent must be false, true, or \"slate\"")
  if accent == "slate" { mf-accent-slate } else if accent { mf-accent } else { mf-stroke }
}

#let _mf-fill(accent, neutral) = {
  if accent == "slate" { mf-accent-slate-fill } else if accent { mf-accent-fill } else if neutral {
    mf-bg-neutral
  } else { mf-bg-white }
}

// ---------------------------------------------------------------------------
// Canvas and placement
// ---------------------------------------------------------------------------

// Fixed-size drawing area. Column figures fit in 240pt; full-width figures fit in 504pt.
#let mf-canvas(w, h, body) = context {
  let inner = box(width: w, height: h)[
    #set text(font: mf-font, size: 8pt, fill: mf-stroke)
    #set par(leading: 0.34em, spacing: 0.34em, justify: false)
    #body
  ]
  if target() == "html" { html.frame(inner) } else { inner }
}

#let mf-at(x, y, body) = place(top + left, dx: x, dy: y, body)

// ---------------------------------------------------------------------------
// Block and connector
// ---------------------------------------------------------------------------

#let mf-node(w, h, label, sub: none, neutral: false, accent: false, font-size: 8pt) = box(
  width: w,
  height: h,
  rect(
    width: w,
    height: h,
    inset: 0pt,
    fill: _mf-fill(accent, neutral),
    stroke: mf-stroke-w + _mf-ink(accent),
    align(center + horizon)[
      #set par(leading: 0.34em, spacing: 0.34em, justify: false)
      #text(font: mf-font, size: font-size, weight: "bold", fill: _mf-ink(accent), label)
      #if sub != none {
        linebreak()
        text(font: mf-font, size: font-size - 1pt, fill: if accent == false { mf-muted } else { _mf-ink(accent) }, sub)
      }
    ],
  ),
)

// Solid triangle with its tip at (x, y); (ux, uy) is the unit direction it points in.
#let _mf-head(x, y, ux, uy, ink, size: 4.4pt) = {
  let half = size * 0.42
  let (bx, by) = (x - ux * size, y - uy * size)
  place(
    top + left,
    polygon(fill: ink, stroke: none, (x, y), (bx - uy * half, by + ux * half), (bx + uy * half, by - ux * half)),
  )
}

// Right-angle connector from (x1, y1) to (x2, y2).
// mode "hv" runs horizontally first (TikZ -|); "vh" runs vertically first (TikZ |-).
// arrow: true (head at the end), "both", or false.
#let mf-ortho(x1, y1, x2, y2, mode: "hv", arrow: true, accent: false) = {
  assert(mode in ("hv", "vh"), message: "mf-ortho mode must be \"hv\" or \"vh\"")
  let ink = _mf-ink(accent)
  let corner = if mode == "hv" { (x2, y1) } else { (x1, y2) }
  let pts = ((x1, y1), corner, (x2, y2)).dedup()
  if pts.len() < 2 { return }

  let unit(a, b) = {
    let (dx, dy) = (b.at(0) - a.at(0), b.at(1) - a.at(1))
    if dx != 0pt { (if dx > 0pt { 1 } else { -1 }, 0) } else { (0, if dy > 0pt { 1 } else { -1 }) }
  }
  // Stop the line inside the head so its square end never shows past the tip.
  let trim(tip, (ux, uy)) = (tip.at(0) - ux * 3pt, tip.at(1) - uy * 3pt)

  let end-dir = unit(pts.at(-2), pts.at(-1))
  let start-dir = unit(pts.at(1), pts.at(0))
  let line-pts = pts
  if arrow != false { line-pts.at(-1) = trim(pts.at(-1), end-dir) }
  if arrow == "both" { line-pts.at(0) = trim(pts.at(0), start-dir) }

  place(
    top + left,
    curve(
      stroke: (paint: ink, thickness: if accent == false { mf-stroke-w } else { 0.9pt }, join: "miter"),
      curve.move(line-pts.first()),
      ..line-pts.slice(1).map(p => curve.line(p)),
    ),
  )
  if arrow != false { _mf-head(..pts.at(-1), ..end-dir, ink) }
  if arrow == "both" { _mf-head(..pts.at(0), ..start-dir, ink) }
}

// ---------------------------------------------------------------------------
// Bit and byte fields
// ---------------------------------------------------------------------------

// fields: array of (name: [..], hi: int, lo: int, value: [..], accent: .., neutral: ..).
// List bit fields from the high bit down, or byte ranges from offset 0 up. Neighbors must touch, so a
// miscounted field fails to compile. Widths follow the bit counts, except that a field too narrow for
// its label is widened to `min-width` and the rest share what remains.
#let mf-bytefield(fields, total-width: 240pt, row-height: 22pt, unit: "bit", min-width: 30pt) = {
  let size(f) = f.hi - f.lo + 1
  let descending = fields.len() < 2 or fields.first().lo > fields.last().lo
  for f in fields { assert(f.hi >= f.lo, message: "field has hi < lo: " + repr(f.name)) }
  for (a, b) in fields.zip(fields.slice(1)) {
    let touching = if descending { a.lo == b.hi + 1 } else { b.lo == a.hi + 1 }
    assert(touching, message: "gap or overlap between fields " + repr(a.name) + " and " + repr(b.name))
  }
  assert(min-width * fields.len() <= total-width, message: "too many fields for total-width")

  let narrow = ()
  let scale-for(narrow) = {
    let wide = fields.enumerate().filter(((i, _)) => i not in narrow)
    let free = total-width - min-width * narrow.len()
    if wide.len() == 0 { 0pt } else { free / wide.map(((_, f)) => size(f)).sum() }
  }
  while true {
    let per = scale-for(narrow)
    let more = fields.enumerate().filter(((i, f)) => i not in narrow and size(f) * per < min-width).map(p => p.at(0))
    if more.len() == 0 { break }
    narrow += more
  }
  let per = scale-for(narrow)
  let all-narrow = narrow.len() == fields.len()
  let width-of(i, f) = if all-narrow { total-width / fields.len() } else if i in narrow { min-width } else {
    size(f) * per
  }

  let index-h = 9pt
  let count-h = 9.5pt
  mf-canvas(total-width, index-h + row-height + count-h)[
    #let x = 0pt
    #for (i, f) in fields.enumerate() {
      let w = width-of(i, f)
      let accent = f.at("accent", default: false)
      let value = f.at("value", default: none)
      let (left-i, right-i) = if descending { (f.hi, f.lo) } else { (f.lo, f.hi) }

      let idx(body) = text(size: 6.4pt, fill: mf-muted, body)
      if f.hi == f.lo {
        mf-at(x, 0pt, box(width: w, height: index-h, align(center + horizon, idx[#f.hi])))
      } else {
        mf-at(x, 0pt, box(width: w, height: index-h, inset: (x: 1.5pt), align(left + horizon, idx[#left-i])))
        mf-at(x, 0pt, box(width: w, height: index-h, inset: (x: 1.5pt), align(right + horizon, idx[#right-i])))
      }
      mf-at(x, index-h, rect(
        width: w,
        height: row-height,
        inset: 0pt,
        fill: _mf-fill(accent, f.at("neutral", default: false)),
        stroke: mf-stroke-w + mf-stroke,
        align(center + horizon)[
          #text(size: 7.6pt, weight: "bold", fill: _mf-ink(accent), f.name)
          #if value != none {
            linebreak()
            text(font: mf-mono, size: 6.2pt, fill: _mf-ink(accent), value)
          }
        ],
      ))
      let plural = if size(f) == 1 { "" } else { "s" }
      mf-at(x, index-h + row-height, box(width: w, height: count-h, align(center + horizon, idx[
        #size(f) #(unit + plural)
      ])))
      x += w
    }
  ]
}

// ---------------------------------------------------------------------------
// Plots
// ---------------------------------------------------------------------------

#let _mf-num(v) = {
  let r = calc.round(v, digits: 6)
  if r == calc.round(r) and calc.abs(r) >= 1000 {
    // Group thousands with commas, as the text does.
    let s = str(calc.abs(int(r)))
    let out = ""
    for (i, c) in s.clusters().enumerate() {
      if i > 0 and calc.rem(s.len() - i, 3) == 0 { out += "," }
      out += c
    }
    if r < 0 { "-" + out } else { out }
  } else if r == calc.round(r) { str(int(r)) } else { str(r) }
}

// Round tick values. Linear axes step by 1, 2, or 5 times a power of ten; log axes use decades and
// add 2x and 5x marks when fewer than three decades are in range.
#let _mf-ticks(lo, hi, log) = {
  if log {
    let (a, b) = (calc.floor(calc.log(lo)), calc.ceil(calc.log(hi)))
    let decades = range(a, b + 1).map(e => calc.pow(10.0, e))
    let keep = decades.filter(v => v >= lo * 0.999 and v <= hi * 1.001)
    if keep.len() < 3 {
      decades.map(d => (d, 2 * d, 5 * d)).flatten().filter(v => v >= lo * 0.999 and v <= hi * 1.001)
    } else { keep }
  } else {
    let raw = (hi - lo) / 5
    let mag = calc.pow(10.0, calc.floor(calc.log(raw)))
    let step = (1, 2, 5, 10).map(m => m * mag).find(s => s >= raw * 0.999)
    range(calc.ceil(lo / step - 0.001), calc.floor(hi / step + 0.001) + 1).map(i => i * step)
  }
}

// Line plot with curve labels in place of a legend.
//
// series: array of (label: [..], points: ((x, y), ..), and optionally
//   accent: false | true | "slate", dash: none | "dashed" | "dotted", marks: true,
//   label-at: point index (default: last), label-pos: "above" | "below" | "right" | "left").
// knees: array of (x: value, label: [..]) drawn as dashed verticals.
// x-ticks, y-ticks: auto, or an array of values or (value, label) pairs.
// x-range, y-range: auto, or (low, high). Linear axes start at zero unless a range says otherwise.
// width and height are the outer size, axis labels included.
#let mf-plot(
  series,
  x-label: none,
  y-label: none,
  knees: (),
  width: 240pt,
  height: 125pt,
  x-log: false,
  y-log: false,
  x-ticks: auto,
  y-ticks: auto,
  x-range: auto,
  y-range: auto,
) = {
  let fwd(v, log) = if log { calc.log(v) } else { v }
  let span(given, values, log) = {
    if given != auto { return given }
    let (lo, hi) = (calc.min(..values), calc.max(..values))
    if log {
      assert(lo > 0, message: "mf-plot: a log axis needs positive values")
      let pad = calc.pow(hi / lo, 0.05)
      (lo / pad, hi * pad)
    } else { (calc.min(0, lo), hi + (hi - calc.min(0, lo)) * 0.06) }
  }
  let points = series.map(s => s.points).join()
  let xr = span(x-range, points.map(p => p.at(0)) + knees.map(k => k.x), x-log)
  let yr = span(y-range, points.map(p => p.at(1)), y-log)
  for (x, y) in points {
    assert(
      x >= xr.at(0) and x <= xr.at(1) and y >= yr.at(0) and y <= yr.at(1),
      message: "mf-plot: point (" + str(x) + ", " + str(y) + ") lies outside the axis range",
    )
  }

  let norm-ticks(given, r, log) = (if given == auto { _mf-ticks(..r, log) } else { given }).map(t => if (
    type(t) == array
  ) { t } else { (t, [#_mf-num(t)]) })
  let xt = norm-ticks(x-ticks, xr, x-log)
  let yt = norm-ticks(y-ticks, yr, y-log)

  let tick-text(body) = text(font: mf-font, size: 6.8pt, fill: mf-muted, body)
  let plot-body = context {
    let y-tick-w = calc.max(0pt, ..yt.map(t => measure(tick-text(t.at(1))).width))
    let x0 = y-tick-w + 5pt + if y-label != none { 10pt } else { 0pt }
    let bottom = 11pt + if x-label != none { 10pt } else { 0pt }
    let top-pad = if knees.len() > 0 { 10pt } else { 4pt }
    let x1-pad = 6pt
    let (pw, ph) = (width - x0 - x1-pad, height - top-pad - bottom)
    let px(v) = x0 + pw * ((fwd(v, x-log) - fwd(xr.at(0), x-log)) / (fwd(xr.at(1), x-log) - fwd(xr.at(0), x-log)))
    let py(v) = (
      top-pad + ph * (1 - (fwd(v, y-log) - fwd(yr.at(0), y-log)) / (fwd(yr.at(1), y-log) - fwd(yr.at(0), y-log)))
    )
    let seg(x1, y1, x2, y2, stroke) = place(top + left, line(start: (x1, y1), end: (x2, y2), stroke: stroke))

    mf-canvas(width, height)[
      #for (v, label) in yt {
        seg(x0, py(v), x0 + pw, py(v), 0.35pt + mf-grid)
        mf-at(x0 - y-tick-w - 3pt, py(v) - 4pt, box(width: y-tick-w, height: 8pt, align(
          right + horizon,
          tick-text(label),
        )))
      }
      #for (v, label) in xt {
        seg(px(v), top-pad + ph, px(v), top-pad + ph + 2.4pt, 0.5pt + mf-stroke)
        mf-at(px(v) - 25pt, top-pad + ph + 3pt, box(width: 50pt, height: 8pt, align(
          center + horizon,
          tick-text(label),
        )))
      }
      #for k in knees {
        seg(px(k.x), top-pad, px(k.x), top-pad + ph, (paint: mf-muted, thickness: 0.5pt, dash: (3pt, 2pt)))
        mf-at(px(k.x) - 40pt, 0pt, box(width: 80pt, height: top-pad - 1pt, align(
          center + horizon,
          text(size: 6.8pt, style: "italic", fill: mf-muted, k.label),
        )))
      }
      #place(top + left, curve(
        stroke: (paint: mf-stroke, thickness: mf-stroke-w, join: "miter"),
        curve.move((x0, top-pad)),
        curve.line((x0, top-pad + ph)),
        curve.line((x0 + pw, top-pad + ph)),
      ))
      #if x-label != none {
        mf-at(x0, height - 9pt, box(width: pw, height: 9pt, align(center + horizon, text(size: 7.6pt, x-label))))
      }
      #if y-label != none {
        mf-at(0pt, top-pad, box(width: 9pt, height: ph, align(center + horizon, rotate(
          -90deg,
          reflow: true,
          text(size: 7.6pt, y-label),
        ))))
      }

      // Labels go down first so their white halo can cover a grid line or knee but never a curve.
      #for s in series {
        let body = box(fill: white, outset: (x: 1pt, y: 0.4pt), text(
          size: 7.4pt,
          fill: _mf-ink(s.at("accent", default: false)),
          s.label,
        ))
        let m = measure(body)
        let (vx, vy) = s.points.at(s.at("label-at", default: -1))
        let pos = s.at("label-pos", default: "above")
        let (dx, dy) = if pos == "above" { (-m.width / 2, -m.height - 4pt) } else if pos == "below" {
          (-m.width / 2, 4pt)
        } else if pos == "right" { (5pt, -m.height / 2) } else { (-m.width - 5pt, -m.height / 2) }
        // Keep the label inside the plot area.
        let bx = calc.max(x0 + 2pt, calc.min(px(vx) + dx, x0 + pw - m.width))
        let by = calc.max(top-pad, calc.min(py(vy) + dy, top-pad + ph - m.height - 1pt))
        mf-at(bx, by, body)
      }
      #for s in series {
        let accent = s.at("accent", default: false)
        let ink = _mf-ink(accent)
        let pts = s.points.map(((x, y)) => (px(x), py(y)))
        place(top + left, curve(
          stroke: (
            paint: ink,
            thickness: if accent == false { 0.8pt } else { 1.1pt },
            dash: s.at("dash", default: none),
            join: "round",
          ),
          curve.move(pts.first()),
          ..pts.slice(1).map(p => curve.line(p)),
        ))
        if s.at("marks", default: true) {
          for (x, y) in pts { mf-at(x - 1.3pt, y - 1.3pt, circle(radius: 1.3pt, fill: ink, stroke: none)) }
        }
      }
    ]
  }
  context if target() == "html" { html.frame(plot-body) } else { plot-body }
}

// ---------------------------------------------------------------------------
// Code listings
// ---------------------------------------------------------------------------

#let mf-code-cols = 46

// Takes one fenced raw block. A line over 46 characters fails to compile instead of wrapping.
#let mf-code(body) = context {
  if target() == "html" {
    show raw.where(block: true): it => {
      for l in it.lines {
        let n = l.text.clusters().len()
        assert(
          n <= mf-code-cols,
          message: "code line " + str(l.number) + " has " + str(n) + " characters (limit " + str(mf-code-cols) + ")",
        )
      }
      it
    }
    set raw(theme: none)
    html.elem("div", attrs: (class: "mem-code"))[#body]
  } else {
    show raw.where(block: true): it => {
      for l in it.lines {
        let n = l.text.clusters().len()
        assert(
          n <= mf-code-cols,
          message: "code line " + str(l.number) + " has " + str(n) + " characters (limit " + str(mf-code-cols) + ")",
        )
      }
      // Lay the lines out here so an enclosing `show raw` rule cannot restyle them.
      set text(font: mf-mono, size: 7.9pt, fill: mf-stroke)
      set par(leading: 0.5em, justify: false)
      it.lines.map(l => l.body).join(linebreak())
    }
    // Token colors would break the single-accent rule.
    set raw(theme: none)
    block(
      width: 100%,
      fill: mf-bg-code,
      stroke: (top: 0.4pt + mf-stroke, bottom: 0.4pt + mf-stroke),
      inset: (x: 6pt, y: 5pt),
      align(left, body),
    )
  }
}
