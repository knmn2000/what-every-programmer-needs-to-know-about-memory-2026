---
name: textbook-chapter-author
description: Author a continuous, human-voiced Typst monograph section or chapter from a bounded Baton Packet, audit against avoid-ai-writing, and advance book/state/reader-baton.md. Trigger when drafting book/chapters/<slug>.typ, splitting a 10k+ word mega-section across sequential sub-baton arcs, or updating the narrative baton.
---

# Textbook Chapter Author

Write whole, continuous sections (`2,500–5,000` words per pass) from a bounded O(1) context packet so a monograph of any length reads like one seasoned systems author, verified clean against `.agents/skills/avoid-ai-writing/`.

## Procedure

### 1. Read `avoid-ai-writing` rules and compile the bounded Baton Packet

Read `.agents/skills/avoid-ai-writing/SKILL.md` and `.agents/skills/avoid-ai-writing/references/patterns.md`, then verify harvested sources and build the target section's deterministic context packet:

```bash
python3 tools/validate_sources.py --chapter <section-slug>
python3 tools/compile_chapter_baton.py <section-slug> --out book/build/packets/<section-slug>-baton.md
```

Read `book/build/packets/<section-slug>-baton.md` (~4k–10k tokens) and `book/template.typ` (for MetaPost, circuit, waveform, and table primitives). Keep other finished sections out of context so attention stays focused on the active seam, the Voice Exemplar, and the section's harvested sources.

**Completion criterion:** `avoid-ai-writing` pattern rules, `book/template.typ`, and the compiled Baton Packet (`sources_ready=True`) are read in full.

### 2. Draft `book/chapters/<section-slug>.typ` in authentic research-paper style

Write the section in one continuous pass (or sequential ~3,500–4,500-word arcs for mega-sections exceeding `5,500` target words, passing a brief intra-section sub-baton and trailing ~500 words across each seam):

- **Honor the seam without acknowledgment loops**: In continuous two-column flow, each new section appears immediately below the previous one. Open directly on the new technical question without recapping what just finished, unpack the *Active simplifications* in `reader-baton.md`, and refer to *"this paper"* (never *"this book"* or *"Chapter N"*).
- **Connect ideas by concept, never by bare section numbers**: Explain *how ideas and mechanisms build on or combine with each other* rather than routing readers through bare numbers (`"as noted in Section 1.2"`, `"Sections 2 through 5 and Section 7"`, or `"Section 5 covers X. Section 6 covers Y."`). Only include a quiet parenthetical section pointer like `(Section 8)` after naming the actual concept when an impatient reader might literally flip straight to an explicit skip-ahead target.
- **Climb the 0-to-100 ramp inside each major topic**:
  1. *Plain-English motivation + display equation*: Motivate mechanisms plainly and show back-of-the-envelope arithmetic with centered Typst display equations (`$ ... $`) and thin-ruled LaTeX tables (`table(...)`) rather than web-UI callout cards. Verify every power-of-two, unit, and latency/throughput sum across sections.
  2. *Classic technical vector diagrams directly on white paper*: Float figures directly on the white column (or `placement: top, scope: "parent"` for wide timing waveforms) without outer rounded card wrappers. Use `mp-block` sharp-cornered shadowed blocks for system topologies and I/O pipelines, black-line gate/mux schematics (`ckt-dot`, `ckt-ground`) for circuits and arrays, and `wf-clock` / `wf-hex` traces with pastel phase bands for timing protocols, paired with concise `Figure N.M:` serif captions.
  3. *Flowing prose + proper `===` subsections*: Write multi-step explanations in continuous prose paragraphs, use numbered `===` subsections for distinct subtopics, and use plain unbolded `•` bullets or plain `1.` items only for brief inventories and concluding takeaways.
  4. *Reassuring checkpoints*: After dense hardware or formal subsections, include a brief `Conclusions` checkpoint (`"Do not worry if the details in this section feel dense at first..."`) summarizing the three or four points practitioners actually need to retain.
- **Enforce `avoid-ai-writing` hygiene while writing**:
  - Strip `*bold*` emphasis from body prose and list items (zero `- *Label.*` or `- *Label:*` list-label habits; use `_italics_` sparingly on first definition of a term).
  - Avoid Tier 1A/1B vocabulary (`unpack`, `delve`, `tapestry`, `robust`, `seamless`, `leverage`, `utilize`, `serves as`), Tier 2 clusters, transition flags (`notably` / `most notably`, `moreover`, `furthermore`, `when it comes to`), hollow intensifiers (`actually`, `remarkably`, `vastly`, `wildly`), aphorism punchlines, and prose em dashes (`—`).
  - Use straight ASCII quotes, plain serif text for domain acronyms and numbers (reserving backticks strictly for code tokens and identifiers), `$approx 32 "ns"$` instead of Typst NBSP `~32`, and `#footnote[...]` for caveats and wry asides.

Wire `#include "chapters/<section-slug>.typ"` and `yaml("sources/<section-slug>.yaml")` into `book/main.typ`.

**Completion criterion:** `book/chapters/<section-slug>.typ` is authored in full within its target word budget and wired into `book/main.typ`.

### 3. Pass `avoid-ai-writing` detector, Typst prose rules, and PDF compilation

Run `tools/check_prose.py` (which executes `avoid-ai-writing/scripts/detect.js --context technical --source-mode rendered-markdown` plus Typst research-paper checks) and compile the PDF:

```bash
python3 tools/check_prose.py book/chapters/<section-slug>.typ
~/.local/bin/typst compile book/main.typ book/build/<book-slug>.pdf
```

Fix every reported `avoid-ai-writing` issue, bold/list-label tell, math/figure issue, or Typst warning.

**Completion criterion:** Both `python3 tools/check_prose.py` and `typst compile` exit 0 with zero issues.

### 4. Advance `book/state/reader-baton.md`

Update `book/state/reader-baton.md` in plain prose (<1,800 words): fold newly taught mechanisms and numbers into **Earned reader mental model**, set **Active simplifications to unpack next** for Section `N+1`, update **Open forward promises**, and preserve voice/visual guardrails.

**Completion criterion:** `book/state/reader-baton.md` reflects the post-Section-`N` reader state in under 1,800 words, ready for `textbook-voice-judge`.
