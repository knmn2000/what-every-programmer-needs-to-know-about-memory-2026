---
name: neat-diagram
description: Draw or restyle a figure, plot, bit field or code listing in the v2.0 monograph style with book/memfig.typ. Trigger when adding a figure to a chapter, converting a v1.0 mp-block diagram, plotting a CSV from artifacts/, or fixing a figure that fails tools/check_figure.py.
---

# Neat Diagram

Every figure in the book looks drawn by one hand: thin dark lines on white, with one color that points at the thing that matters.

## Visual rules

| Element | Rule |
|---|---|
| Strokes | `0.6pt`, near-black (`black!85`, `mf-stroke`) |
| Fills | White, or the neutral `black!4` tint (`mf-bg-neutral`) |
| Accent | One per figure, brick red or slate blue, only on the active data path or the bottleneck |
| Shadows, gradients, pastel fills | None |
| Corners | Square |
| Text | Libertinus Serif at 8pt in figures. Never scale a drawing to fit |
| Boxes | At most 7 to 9 in a schematic |
| Height | At most 0.28 of the page text height. `--allow-tall-plot` permits 0.40 for full-width plots and tables |
| Width | 240pt for one column, 504pt for both |

If you cannot say in one sentence what the accent marks, remove it. A figure with everything highlighted highlights nothing.

## Choose the form

- **Address, cache line, page-table entry or struct layout:** `mf-bytefield`.
- **Topology or data path:** `mf-node` and `mf-ortho` on `mf-canvas`.
- **Measurement:** `mf-plot`, with data from `artifacts/<host>/*.summary.csv`.
- **Code or assembly:** `mf-code`.
- **Four or more items compared on the same attributes:** a thin-ruled table.
- **A single number or a two-step sequence:** a sentence. Draw nothing.

Read the header comments in `book/memfig.typ` for current signatures. If a primitive is missing, propose it for the library. Do not draw a one-off in the chapter.

## Schematics

- Snap coordinates to a grid. Pick a unit such as 10pt and use multiples of it.
- Route every connector at right angles. `mode: "hv"` runs horizontally first (TikZ `-|`), and `mode: "vh"` runs vertically first (TikZ `|-`).
- End each connector on a box edge. No line crosses a box or a label.
- Read left to right for data flow and top to bottom for hierarchy.
- Label boxes with nouns and arrows with verbs or quantities.
- Use the book's running values. An address figure shows `0x7F1234606A9C` or `0x123456A9C`.

```typst
#import "../memfig.typ": *

#figure(
  mf-canvas(240pt, 60pt)[
    #mf-at(0pt, 10pt, mf-node(70pt, 24pt,
      [Core 0], sub: [L1 48 KiB]))
    #mf-at(150pt, 10pt, mf-node(70pt, 24pt,
      [L3 slice], accent: true))
    #mf-ortho(70pt, 22pt, 150pt, 22pt,
      accent: true)
  ],
  kind: image,
  caption: [A load that misses in L1 goes to the L3 slice.],
) <fig-l3-path>
```

## Bit and byte fields

List bit fields from the high bit down, or byte ranges from offset 0 up. `mf-bytefield` rejects gaps and overlaps. Every field shows its name, its bit range and, for the running address, its value. Accent only the field the paragraph discusses, such as the set index.

## Plots

- Label curves directly on the plot. Do not use a legend.
- Mark L1, L2, L3 and TLB capacities with dashed vertical lines through `knees`. Take the values from the host's topology record.
- Use a log axis for sizes and say so in the axis label. Start linear axes at zero.
- Show spread when the interquartile range is wider than the marker, or give it in the caption.
- Name the host and core type in the label or caption. Do not put Host A and Host B on one axis if that invites a contest between products.
- Distinguish curves by label, dash and marker. The accent goes to the curve that carries the argument.
- State units with the book's convention: `KiB`, `MiB` and `GiB` for capacity, `MB/s` and `GB/s` for rates.
- Plot measured medians. A model curve is dashed and labelled as a model.

A plot whose data has not been collected stays out of the manuscript.

## Listings

- `mf-code` draws `0.4pt` rules above and below, and refuses to compile lines over 46 characters.
- Show the lines under discussion. Full programs live in `benchmarks/`.
- For assembly, keep the hot loop and cut the rest at whole lines, marked with a comment.
- For a before-and-after pair, change one thing between the two.

## Captions

A caption is one sentence that states what the figure shows, ending in a period. It names the conclusion if there is one: "Padding each row by four lines removes the spikes." Prose refers to the figure before it appears.

## Gate

```bash
python3 tools/check_figure.py <chapter-or-snippet.typ>
python3 tools/check_figure.py --allow-tall-plot <file.typ>   # full-width plots, tables
```

The gate compiles each figure alone, fails on any warning, bans `scale(`, `\resizebox`, `scale=`, shadows and off-palette colors, checks the size, and renders a 300 DPI PNG into `book/build/figures/`.

A pass from the script is half the check. Open each PNG and look for:

1. Labels that overlap a line or another label
2. Clipped arrowheads, or arrows that stop short of a box
3. Text smaller than the caption text
4. Uneven gaps between similar boxes
5. An accent on more than one idea
6. A figure that is unreadable in grayscale

Fix the drawing and run the gate again.

## Converting v1.0 figures

Replace `mp-block`, `mp-cpu`, `mp-ram` and `mp-pastel-*` with `mf-*` primitives. Redraw from the idea and drop boxes the caption never mentions. Do not trace the old layout. Chapter files stay frozen until the gate that covers them is approved, so prepare conversions as standalone `.typ` snippets and run the gate on those.

## LaTeX

The book builds with Typst. If the project moves to LaTeX, the same rules apply through `bytefield`, TikZ with `on grid` and `|-` or `-|` routing, and `pgfplots`. `check_figure.py` runs only its static checks on `.tex` files.

## Done when

The gate passes, each PNG has been opened and inspected, and the prose explains what the accent marks.
