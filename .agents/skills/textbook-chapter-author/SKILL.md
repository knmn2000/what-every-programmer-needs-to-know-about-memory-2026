---
name: textbook-chapter-author
description: Author a continuous, human-voiced Typst chapter from a bounded Baton Packet and advance book/state/reader-baton.md. Trigger when drafting book/chapters/<chapter>.typ, splitting a 10k+ word mega-chapter across sequential sub-baton arcs, or updating the narrative baton after drafting.
---

# Textbook Chapter Author

Write whole, breathing chapters (`2,500–5,000` words per pass) from a bounded O(1) context packet so a book of any length reads like one seasoned practitioner teaching at a whiteboard.

## Procedure

### 1. Compile and read the bounded Chapter Baton Packet

Verify harvested sources and build the chapter's deterministic context packet:

```bash
python3 tools/validate_sources.py --chapter <chapter-slug>
python3 tools/compile_chapter_baton.py <chapter-slug> --out book/build/packets/<chapter-slug>-baton.md
```

Read `book/build/packets/<chapter-slug>-baton.md` (~4k–10k tokens) and `book/template.typ` (for available Typst helpers). Avoid loading other finished chapters into context so attention stays focused on the active seam, the Voice Exemplar, and the chapter's harvested sources.

**Completion criterion:** Baton packet compiles with `sources_ready=True` and its Voice Exemplar, trailing Chapter `N-1` seam, `reader-baton.md`, and harvested sources are read in full.

### 2. Draft `book/chapters/<chapter-slug>.typ` in continuous human voice

Write the chapter in one continuous pass (or sequential ~3,500–4,500-word arcs for mega-chapters exceeding `5,500` target words, passing a brief intra-chapter sub-baton and trailing ~500 words across each seam):

- **Honor the seam**: Pick up directly from Chapter `N-1`'s closing bridge and unpack the *Active simplifications* listed in `reader-baton.md` without re-asking or re-explaining mental models already marked earned.
- **Climb the 0-to-100 ramp inside each major topic**:
  1. *Plain-English puzzle + 2-line envelope math*: Open major mechanisms with concrete intuition and an `#envelope-calc(title: "...")[...]` calculation before introducing domain jargon. Verify every power-of-two, unit, and latency/throughput ratio so napkin math reconciles cleanly with earlier chapters.
  2. *Compact native Typst vector schematic*: Draw clean diagrams with Typst primitives (`block`, `grid`, `box`, `place`, `line`, `rect`, `circle`, `diag-box`, `diag-link`) using `DejaVu Sans` labels and the template's monochrome + 1-accent palette. Give sibling columns matching heights and centered connectors.
  3. *Flowing prose mechanics*: Write multi-step explanations as continuous prose paragraphs. Reserve bold-lead-in numbered lists (`1. *Rule.* ...`, ~45–55 words per item) for concise end-of-chapter takeaways.
  4. *Reassuring practitioner takeaway*: After dense mechanics, tell the reader plainly which details they can forget and which behaviors matter in daily practice, bridging naturally into Chapter `N+1`.
- **Keep prose warm and `$unslop`-clean**:
  - Write with calm, candid whiteboard authority and occasional dry wit; tuck caveats, vendor quirks, and historical or security side notes into `#footnote[...]` rather than parenthetical clutter or em dashes.
  - Use straight ASCII quotes, `_italics_` on first definition of a domain term, plain serif prose for domain acronyms and numbers, and inline backticks strictly for actual code tokens, commands, and file/API identifiers.
  - Vary sentence length naturally—never chop prose into robotic 15-word Simplified Technical English fragments or split explanations into reference-doc silos.

Wire `#include "chapters/<chapter-slug>.typ"` and `yaml("sources/<chapter-slug>.yaml")` into `book/main.typ`.

**Completion criterion:** `book/chapters/<chapter-slug>.typ` is authored in full within its target word budget and included in `book/main.typ`.

### 3. Pass automated prose and Typst compilation checks

Run the prose linter and compile the book PDF:

```bash
python3 tools/check_prose.py book/chapters/<chapter-slug>.typ
~/.local/bin/typst compile book/main.typ book/build/book-check.pdf
```

(Replace `book-check.pdf` with the book's canonical PDF output path, e.g., `book/build/<book-slug>.pdf`, and fall back to `typst` on `PATH` if `~/.local/bin/typst` is absent.) Fix every reported `$unslop` token, em dash, curly quote, LaTeX math brace, figure wrapper, bold-bullet wall, or Typst warning.

**Completion criterion:** Both `python3 tools/check_prose.py` and `typst compile` exit 0 with zero issues.

### 4. Advance `book/state/reader-baton.md`

Update `book/state/reader-baton.md` in plain prose, keeping total baton length compact (<1,800 words):

- Fold the chapter's newly taught mechanisms and key numbers into **Earned reader mental model**.
- Replace unpacked simplifications with the new **Active simplifications to unpack next** for Chapter `N+1`.
- Update **Open forward promises** (removing fulfilled promises and recording any new forward references).
- Preserve **Voice & rhythm notes**.

**Completion criterion:** `book/state/reader-baton.md` reflects the post-Chapter-`N` reader state in plain prose under 1,800 words, ready for `textbook-voice-judge`.
